import React, { useEffect, useState } from "react";
import {
  CalendarDays,
  ChartColumn,
  NotebookPen,
  Tags,
  LogOut,
  Wallet,
  Repeat2,
  Trophy,
  LockKeyhole,
} from "lucide-react";
import { api, money, today } from "./shared.js";
import "./admin.css";

const tabs = [
  ["Lịch hẹn", CalendarDays],
  ["Đặt tại quầy", NotebookPen],
  ["Báo cáo", ChartColumn],
  ["Bảng giá", Tags],
];
const states = {
  booked: "Đã đặt",
  deposit_paid: "Đã cọc",
  completed: "Hoàn tất",
  cancelled: "Đã hủy",
};
const time = (timestamp) =>
  new Date(timestamp).toLocaleString("vi-VN", {
    timeZone: "Asia/Ho_Chi_Minh",
    dateStyle: "short",
    timeStyle: "short",
  });
function Login({ onLogin }) {
  const [error, setError] = useState(""),
    [busy, setBusy] = useState(false);
  async function login(event) {
    event.preventDefault();
    setBusy(true);
    try {
      onLogin(
        await api(
          "/session",
          Object.fromEntries(new FormData(event.currentTarget)),
        ),
      );
    } catch (e) {
      setError(e.message);
    } finally {
      setBusy(false);
    }
  }
  return (
    <form className="acBox acLogin" onSubmit={login}>
      <LockKeyhole size={26} />
      <h1>Đăng nhập quản trị</h1>
      <label>
        Email
        <input autoComplete="username" type="email" name="email" required />
      </label>
      <label>
        Mật khẩu
        <input
          type="password"
          autoComplete="current-password"
          name="password"
          required
        />
      </label>
      {error && <p role="alert">{error}</p>}
      <button disabled={busy}>{busy ? "Đang đăng nhập…" : "Đăng nhập"}</button>
    </form>
  );
}

export default function Admin({ Booking }) {
  const [profile, setProfile] = useState(),
    [catalog, setCatalog] = useState(),
    [error, setError] = useState(""),
    [tab, setTab] = useState(0),
    [branch, setBranch] = useState("");
  useEffect(() => {
    api("/session")
      .then(setProfile)
      .catch(() => setProfile(null));
  }, []);
  useEffect(() => {
    if (!profile) return;
    let active = true;
    setBranch(String(profile.branch_id || ""));
    api("/admin/catalog")
      .then((data) => {
        if (active) setCatalog(data);
      })
      .catch((e) => {
        if (active) setError(e.message);
      });
    return () => {
      active = false;
    };
  }, [profile]);
  async function logout() {
    try {
      await api("/logout", {});
      location.reload();
    } catch (e) {
      setError(e.message);
    }
  }
  if (profile === undefined) return <p>Đang kiểm tra phiên…</p>;
  if (!profile) return <Login onLogin={setProfile} />;
  const hq = profile.role === "hq_admin";
  return (
    <div className="acAdmin">
      <div className="acLine">
        <div>
          <strong>{profile.full_name}</strong> ·{" "}
          {hq ? "Quản trị toàn chuỗi" : "Quản lý chi nhánh"}
        </div>
        <button className="secondary" onClick={logout}>
          <LogOut size={16} /> Đăng xuất
        </button>
      </div>
      {error && <p role="alert">{error}</p>}
      {catalog && (
        <>
          <div className="acNav">
            {tabs.map(
              ([title, Icon], i) =>
                (hq || i !== 3) && (
                  <button
                    key={title}
                    aria-pressed={tab === i}
                    onClick={() => setTab(i)}
                  >
                    <Icon size={17} />
                    {title}
                  </button>
                ),
            )}
          </div>
          {(tab === 0 || tab === 2) && (
            <div className="acLine">
              <h1>{tabs[tab][0]}</h1>
              <select
                aria-label="Chi nhánh"
                value={branch}
                disabled={!hq}
                onChange={(e) => setBranch(e.target.value)}
              >
                {hq && <option value="">Toàn chuỗi</option>}
                {catalog.branches
                  .filter((b) => hq || b.id == branch)
                  .map((b) => (
                    <option key={b.id} value={b.id}>
                      {b.name}
                    </option>
                  ))}
              </select>
            </div>
          )}
          {tab === 0 && (
            <Schedule key={branch} branch={branch} catalog={catalog} />
          )}
          {tab === 1 && <Booking admin />}
          {tab === 2 && <Reports branch={branch} />}
          {tab === 3 && hq && (
            <>
              <h1>Bảng giá dịch vụ</h1>
              <p>Giá mới chỉ áp dụng cho lịch đặt sau khi cập nhật.</p>
              {catalog.services.map((s) => (
                <Price
                  key={s.id}
                  service={s}
                  update={(price) =>
                    setCatalog((prev) => ({
                      ...prev,
                      services: prev.services.map((item) =>
                        item.id === s.id
                          ? { ...item, current_price: price }
                          : item,
                      ),
                    }))
                  }
                />
              ))}
            </>
          )}
        </>
      )}
    </div>
  );
}

function Price({ service, update }) {
  const [busy, setBusy] = useState(false),
    [message, setMessage] = useState("");
  async function save(e) {
    e.preventDefault();
    const price = Number(new FormData(e.currentTarget).get("price"));
    if (
      price === Number(service.current_price) ||
      !confirm("Đổi giá " + service.name + " thành " + money(price) + "?")
    )
      return;
    setBusy(true);
    try {
      await api("/admin/price", { id: service.id, current_price: price });
      update(price);
      setMessage("Đã cập nhật.");
    } catch (err) {
      setMessage(err.message);
    } finally {
      setBusy(false);
    }
  }
  return (
    <form className="acBox acLine acPrice" onSubmit={save}>
      <div>
        <strong>{service.name}</strong>
        <p>
          {money(service.current_price)} · {service.current_duration_minutes}{" "}
          phút
        </p>
        <span role="status">{message}</span>
      </div>
      <label>
        Giá mới (đồng)
        <input
          type="number"
          name="price"
          min="1"
          required
          defaultValue={service.current_price}
          onChange={() => setMessage("")}
        />
      </label>
      <button disabled={busy}>Cập nhật</button>
    </form>
  );
}

function Schedule({ branch, catalog }) {
  const [filter, setFilter] = useState({ date: today(), code: "", offset: 0 }),
    [rows, setRows] = useState(null),
    [error, setError] = useState(""),
    [notice, setNotice] = useState("");
  useEffect(() => {
    let active = true;
    setRows(null);
    setError("");
    const params = new URLSearchParams({ offset: filter.offset });
    if (branch) params.set("branch", branch);
    if (filter.code) params.set("code", filter.code);
    else if (filter.date) params.set("date", filter.date);
    api("/admin/appointments?" + params)
      .then((x) => {
        if (active) setRows(x);
      })
      .catch((e) => {
        if (active) setError(e.message);
      });
    return () => {
      active = false;
    };
  }, [branch, filter]);
  function search(e) {
    e.preventDefault();
    const data = new FormData(e.currentTarget);
    setNotice("");
    setFilter({
      date: data.get("date"),
      code: data.get("code").trim(),
      offset: 0,
    });
  }
  return (
    <>
      <form className="acBox acFilters" onSubmit={search}>
        <label>
          Ngày hẹn
          <input type="date" name="date" defaultValue={filter.date} />
        </label>
        <label>
          Mã lịch hẹn
          <input name="code" placeholder="Tìm mã ở mọi ngày" />
        </label>
        <button>Tìm lịch</button>
      </form>
      {notice && <p role="status">{notice}</p>}
      {error ? (
        <p role="alert">{error}</p>
      ) : !rows ? (
        <p>Đang tải lịch…</p>
      ) : !rows.length ? (
        <p>Không tìm thấy lịch hẹn.</p>
      ) : (
        rows.map((row) => (
          <Appointment
            key={row.id}
            row={row}
            catalog={catalog}
            refresh={(msg) => {
              setNotice(row.booking_code + " · " + msg);
              setFilter({ ...filter });
            }}
          />
        ))
      )}
      <div className="acLine">
        {filter.offset > 0 && (
          <button
            className="secondary"
            onClick={() => setFilter({ ...filter, offset: filter.offset - 30 })}
          >
            Trang trước
          </button>
        )}
        {rows?.length === 30 && (
          <button
            className="secondary"
            onClick={() => setFilter({ ...filter, offset: filter.offset + 30 })}
          >
            Trang sau
          </button>
        )}
      </div>
    </>
  );
}

function Appointment({ row, catalog, refresh }) {
  const [action, setAction] = useState(""),
    [busy, setBusy] = useState(false),
    [error, setError] = useState("");
  const paid = row.payment_transactions.reduce(
    (sum, t) =>
      sum + Number(t.amount) * (t.transaction_type === "refund" ? -1 : 1),
    0,
  );
  const remaining = row.total_amount - paid;
  const cancel = action === "cancel",
    deposit = action === "deposit";
  const labels = {
    deposit: "Thu cọc",
    final_payment: "Hoàn tất thanh toán",
    cancel: paid ? "Hủy và hoàn cọc" : "Hủy lịch",
  };
  const branch = catalog.branches.find((b) => b.id === row.branch_id);
  const staff = catalog.practitioners.find((p) => p.id === row.practitioner_id);
  async function submit(e) {
    e.preventDefault();
    const data = new FormData(e.currentTarget);
    const sum = Number(data.get("amount"));
    const params = {
      p_appointment_id: row.id,
      p_payment_method: data.get("method") || "cash",
    };
    if (cancel)
      Object.assign(params, {
        p_reason: data.get("reason").trim(),
        p_refund_amount: sum,
      });
    else Object.assign(params, { p_transaction_type: action, p_amount: sum });
    setBusy(true);
    try {
      await api(cancel ? "/admin/cancel" : "/admin/payment", params);
      refresh(
        cancel
          ? "Đã hủy lịch, hoàn " + money(sum)
          : "Đã ghi nhận " + money(sum),
      );
    } catch (err) {
      setError(err.message);
    } finally {
      setBusy(false);
    }
  }
  return (
    <article className="acBox acVisit">
      <div className="acLine">
        <strong>
          {time(row.start_time)} · {row.booking_code}
        </strong>
        <span className={"acStatus " + row.status}>{states[row.status]}</span>
      </div>
      <p>
        {branch?.name} ·{" "}
        {staff?.full_name || "Chuyên viên #" + row.practitioner_id}
      </p>
      <p>
        <strong>{row.customers?.full_name || "Hồ sơ được bảo mật"}</strong>{" "}
        {row.customers?.phone_normalized}
      </p>
      {row.appointment_items.map((item, i) => (
        <div className="acLine" key={i}>
          <span>
            {item.service_name_snapshot} · {item.duration_minutes_snapshot} phút
          </span>
          <span>{money(item.unit_price_snapshot)}</span>
        </div>
      ))}
      <div className="acLine acBill">
        <strong>Tổng {money(row.total_amount)}</strong>
        <span>Thực thu {money(paid)}</span>
      </div>
      {["booked", "deposit_paid"].includes(row.status) &&
        (!action ? (
          <div className="acActions">
            {[
              row.status === "booked" ? "deposit" : "final_payment",
              "cancel",
            ].map((key) => (
              <button
                key={key}
                className={key === "cancel" ? "secondary" : ""}
                onClick={() => {
                  setAction(key);
                  setError("");
                }}
              >
                {labels[key]}
              </button>
            ))}
          </div>
        ) : (
          <form className="acFilters" onSubmit={submit}>
            {cancel && (
              <label>
                Lý do hủy
                <input name="reason" required pattern=".*[^ ].*" />
              </label>
            )}
            {(!cancel || paid > 0) && (
              <>
                <label>
                  {cancel ? "Tiền hoàn" : deposit ? "Tiền cọc" : "Còn lại"}{" "}
                  (đồng)
                  <input
                    required
                    type="number"
                    name="amount"
                    min={cancel ? 0 : 1}
                    max={cancel ? paid : deposit ? remaining - 1 : remaining}
                    readOnly={!deposit && !cancel}
                    defaultValue={cancel ? paid : deposit ? "" : remaining}
                  />
                </label>
                <label>
                  Hình thức
                  <select name="method">
                    <option value="cash">Tiền mặt</option>
                    <option value="bank_transfer">Chuyển khoản</option>
                  </select>
                </label>
              </>
            )}
            <button disabled={busy}>
              {busy
                ? "Đang xử lý…"
                : "Xác nhận " + labels[action].toLowerCase()}
            </button>
            <button
              disabled={busy}
              className="secondary"
              type="button"
              onClick={() => setAction("")}
            >
              Quay lại
            </button>
            {error && <p role="alert">{error}</p>}
          </form>
        ))}
    </article>
  );
}

function Reports({ branch }) {
  const year = today().slice(0, 4);
  const [period, setPeriod] = useState({
      p_from_date: year + "-01-01",
      p_to_date: year + "-12-31",
    }),
    [result, setResult] = useState(),
    [error, setError] = useState("");
  useEffect(() => {
    let active = true;
    setResult(null);
    setError("");
    api("/admin/reports", { ...period, p_branch_id: Number(branch) || null })
      .then((r) => {
        if (active) setResult(r);
      })
      .catch((e) => {
        if (active) setError(e.message);
      });
    return () => {
      active = false;
    };
  }, [branch, period]);
  const { revenue, repeat, top } = result || {};
  return (
    <>
      <form
        className="acBox acFilters"
        onSubmit={(e) => {
          e.preventDefault();
          setPeriod(Object.fromEntries(new FormData(e.currentTarget)));
        }}
      >
        <label>
          Từ ngày
          <input
            type="date"
            name="p_from_date"
            defaultValue={period.p_from_date}
            required
          />
        </label>
        <label>
          Đến ngày
          <input
            type="date"
            name="p_to_date"
            defaultValue={period.p_to_date}
            required
          />
        </label>
        <button>Xem báo cáo</button>
      </form>
      <p>Ngày tính theo giờ Việt Nam (UTC+7).</p>
      {error ? (
        <p role="alert">{error}</p>
      ) : !result ? (
        <p>Đang tổng hợp…</p>
      ) : (
        <>
          <div className="acStats">
            <section className="acBox">
              <Wallet />
              <h2>Doanh thu thực thu</h2>
              <strong>{money(revenue.net_revenue)}</strong>
              <p>
                Đã thu {money(revenue.total_collected)} · Đã hoàn{" "}
                {money(revenue.total_refund)}
              </p>
            </section>
            <section className="acBox">
              <Repeat2 />
              <h2>Khách quay lại</h2>
              <strong>
                {Number(repeat.repeat_rate_percent).toLocaleString("vi-VN")}%
              </strong>
              <p>
                {repeat.repeat_customers} trên {repeat.total_customers} khách
              </p>
            </section>
          </div>
          <section className="acBox">
            <Trophy />
            <h2>Hiệu suất chuyên viên</h2>
            {!top.length && <p>Chưa có lịch hoàn tất trong kỳ.</p>}
            {top.map((t) => (
              <div className="acLine acRank" key={t.practitioner_id}>
                <div>
                  <strong>
                    {t.rank_position}. {t.practitioner_name}
                  </strong>
                  <p>{t.branch_name}</p>
                </div>
                <span>{t.completed_count} lịch hoàn tất</span>
                <strong>{money(t.completed_revenue)}</strong>
              </div>
            ))}
          </section>
        </>
      )}
    </>
  );
}
