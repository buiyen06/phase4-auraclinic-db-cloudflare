export const today = () =>
  new Date(Date.now() + 7 * 3600000).toISOString().slice(0, 10);
export const money = (n) => Number(n).toLocaleString("vi-VN") + " ₫";
export async function api(path, body) {
  const response = await fetch(
    "/api" + path,
    body === undefined
      ? {}
      : {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify(body),
        },
  ).catch(() => null);
  const data = await response?.json().catch(() => null);
  if (!response?.ok || !data) {
    const err = new Error(
      data?.error || "Không thể kết nối. Vui lòng thử lại.",
    );
    err.status = response?.status;
    throw err;
  }
  return data;
}
