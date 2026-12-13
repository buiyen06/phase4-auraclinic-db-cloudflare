import { Hono } from "hono";
import { getCookie, setCookie, deleteCookie } from "hono/cookie";
import { HTTPException } from "hono/http-exception";
const app = new Hono();
const fail = (status, message) => {
  throw new HTTPException(status, { message });
};
const invalid = () => fail(400, "Vui lòng kiểm tra lại thông tin đã nhập.");
const id = (x) =>
  /^[1-9]\d*$/.test(String(x)) && Number.isSafeInteger(+x) ? +x : invalid();
const date = (x) => (/^\d{4}-\d\d-\d\d$/.test(x) ? x : invalid());
app.onError((e, c) =>
  e instanceof HTTPException
    ? c.json({ error: e.message }, e.status)
    : c.json({ error: "Không thể kết nối hệ thống. Vui lòng thử lại." }, 502),
);
app.use("*", async (c, next) => {
  c.header("Cache-Control", "private,no-store");
  const url = new URL(c.req.url);
  const admin = url.pathname.startsWith("/api/admin/");
  const login = url.pathname === "/api/session" && c.req.method === "POST";
  const token =
    admin || (!login && url.pathname === "/api/session")
      ? getCookie(c, "session")
      : null;
  if ((admin || (url.pathname === "/api/session" && !login)) && !token)
    fail(401, "Vui lòng đăng nhập.");
  if (c.req.method === "POST") {
    if (c.req.header("origin") && c.req.header("origin") !== url.origin)
      fail(403, "Yêu cầu không hợp lệ.");
    if (
      !c.req.header("content-type")?.startsWith("application/json") ||
      Number(c.req.header("content-length")) > 16384
    )
      invalid();
    const data = await c.req.json().catch(invalid);
    if (!data || typeof data !== "object" || Array.isArray(data)) invalid();
    c.set("data", data);
  }
  c.set("token", token);
  await next();
});
async function db(
  c,
  path,
  body,
  method = body ? "POST" : "GET",
  jwt = c.get("token"),
) {
  const key = c.env.SUPABASE_ANON_KEY;
  const headers = { apikey: key, "Content-Type": "application/json" };
  if (jwt || key.startsWith("ey"))
    headers.Authorization = "Bearer " + (jwt || key);
  if (method === "PATCH") headers.Prefer = "return=representation";
  const response = await fetch(c.env.SUPABASE_URL + "/" + path, {
    headers,
    method,
    body: JSON.stringify(body),
  });
  const data = await response.json();
  if (!response.ok) {
    if (data.code === "23P01")
      fail(
        409,
        "Rất tiếc, khung giờ này vừa có người đặt. Vui lòng chọn giờ khác.",
      );
    if (path.startsWith("auth/") || response.status === 401)
      fail(401, "Thông tin đăng nhập không đúng hoặc phiên đã hết hạn.");
    if (data.code === "42501" || response.status === 403)
      fail(403, "Bạn không có quyền thực hiện thao tác này.");
    if (response.status === 429)
      fail(429, "Có quá nhiều yêu cầu. Vui lòng thử lại sau.");
    if (response.status >= 500)
      fail(502, "Hệ thống đang bận. Vui lòng thử lại.");
    invalid();
  }
  return data;
}
const rpc = (c, name, args = c.get("data")) =>
  db(c, "rest/v1/rpc/" + name, args);
async function profile(c, token) {
  const sub = JSON.parse(
    atob(token.split(".")[1].replaceAll("-", "+").replaceAll("_", "/")),
  ).sub;
  if (!/^[a-f0-9-]{36}$/.test(sub)) invalid();
  const [p] = await db(
    c,
    "rest/v1/staff_profiles?select=id,role,full_name,branch_id&is_active=eq.true&id=eq." +
      sub,
    undefined,
    "GET",
    token,
  );
  if (!p) fail(403, "Tài khoản chưa được phân quyền.");
  return p;
}
app.post("/api/session", async (c) => {
  const { email, password } = c.get("data");
  const { access_token, expires_in } = await db(
    c,
    "auth/v1/token?grant_type=password",
    { email, password },
  );
  const p = await profile(c, access_token);
  setCookie(c, "session", access_token, {
    httpOnly: true,
    secure: c.req.url.startsWith("https:"),
    sameSite: "Strict",
    path: "/api",
    maxAge: expires_in,
  });
  return c.json(p);
});
app.get("/api/session", async (c) => c.json(await profile(c, c.get("token"))));
app.post("/api/logout", (c) => {
  deleteCookie(c, "session", { path: "/api" });
  return c.json({ ok: true });
});
for (const prefix of ["/api", "/api/admin"]) {
  app.get(prefix + "/catalog", async (c) => {
    const list = (table, fields) =>
      db(
        c,
        "rest/v1/" + table + "?is_active=eq.true&order=id&select=id," + fields,
      );
    const [branches, services, practitioners] = await Promise.all([
      list("branches", "code,name,address,phone,open_time,close_time"),
      list(
        "services",
        "name,code,description,current_price,current_duration_minutes&deleted_at=is.null",
      ),
      list(
        "practitioners",
        "full_name,specialty,branch_id,working_days,work_start_time,work_end_time",
      ),
    ]);
    return c.json({ branches, services, practitioners });
  });
  app.get(prefix + "/slots", async (c) =>
    c.json(
      await rpc(c, "get_practitioner_busy_slots", {
        p_practitioner_id: id(c.req.query("id")),
        p_date: date(c.req.query("date")),
      }),
    ),
  );
  app.post(prefix + "/book", async (c) =>
    c.json((await rpc(c, "create_public_booking"))[0]),
  );
}
app.get("/api/admin/appointments", async (c) => {
  const { date: d, branch, code, offset } = c.req.query();
  const params = new URLSearchParams({
    select:
      "id,booking_code,branch_id,practitioner_id,start_time,end_time,total_duration_minutes,total_amount,status,notes,customers(full_name,phone_normalized),appointment_items(*),payment_transactions(*)",
    limit: "30",
    order: "start_time.desc,id.desc",
  });
  if (branch) params.set("branch_id", "eq." + id(branch));
  if (offset && offset !== "0") params.set("offset", id(offset));
  if (code) params.set("booking_code", "eq." + code);
  if (d) {
    params.append("start_time", "gte." + date(d) + "T00:00:00+07:00");
    params.append("start_time", "lt." + d + "T24:00:00+07:00");
  }
  return c.json(await db(c, "rest/v1/appointments?" + params));
});
app.post("/api/admin/payment", async (c) => {
  await rpc(c, "record_payment_and_transition");
  return c.json({ ok: true });
});
app.post("/api/admin/cancel", async (c) => {
  await rpc(c, "cancel_appointment");
  return c.json({ ok: true });
});
app.post("/api/admin/price", async (c) => {
  const { id: key, current_price } = c.get("data");
  const [row] = await db(
    c,
    "rest/v1/services?id=eq." + id(key) + "&select=id,current_price",
    { current_price: id(current_price) },
    "PATCH",
  );
  if (!row) fail(403, "Không thể cập nhật giá.");
  return c.json(row);
});
app.post("/api/admin/reports", async (c) => {
  const { p_from_date, p_to_date, p_branch_id } = c.get("data");
  const args = {
    p_from_date: date(p_from_date),
    p_to_date: date(p_to_date),
    p_branch_id: p_branch_id == null ? null : id(p_branch_id),
  };
  const [[revenue], [repeat], top] = await Promise.all(
    [
      "rpc_net_revenue",
      "rpc_repeat_customer_rate",
      "rpc_top_practitioners",
    ].map((name) => rpc(c, name, args)),
  );
  return c.json({ revenue, repeat, top });
});
export default app;
