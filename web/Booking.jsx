import React, { useEffect, useState } from "react";
import {
  ArrowLeft,
  ArrowRight,
  CalendarCheck,
  Check,
  CircleCheck,
  Clock3,
  MapPin,
  Plus,
  ReceiptText,
  Search,
} from "lucide-react";
import { api, money, today } from "./shared.js";
import "./booking.css";

const pad = (n) => String(n).padStart(2, "0");
const minutes = (value) =>
  Number(value.slice(0, 2)) * 60 + Number(value.slice(3, 5));
const showTime = (value) => pad(Math.floor(value / 60)) + ":" + pad(value % 60);
const showDate = (day) => day.split("-").reverse().join("/");
const midnight = (day) => Date.parse(day + "T00:00:00+07:00");
const dateAfter = (days) =>
  new Date(midnight(today()) + (days * 24 + 7) * 3600000)
    .toISOString()
    .slice(0, 10);
const fold = (s) =>
  s.toLowerCase().normalize("NFD").replace(/\p{M}/gu, "").replace(/đ/g, "d");

function available(branch, person, day, busy, duration) {
  const openings = [];
  if (!branch || !person || !day || !busy || !duration) return openings;
  const weekday = new Date(day + "T00:00:00Z").getUTCDay() || 7;
  if (!person.working_days.includes(weekday)) return openings;
  const start = Math.max(
    minutes(branch.open_time),
    minutes(person.work_start_time),
  );
  const end = Math.min(
    minutes(branch.close_time),
    minutes(person.work_end_time),
  );
  for (let m = start; m + duration <= end; m += 15) {
    const time = midnight(day) + m * 60000;
    if (
      time > Date.now() &&
      !busy.some(
        (x) =>
          Date.parse(x.start_time) < time + duration * 60000 &&
          Date.parse(x.end_time) > time,
      )
    )
      openings.push(showTime(m));
  }
  return openings;
}

function Landscape() {
  return (
    <svg className="ac-landscape" viewBox="0 0 390 160" aria-hidden="true">
      <circle cx="230" cy="75" r="52" fill="#ffda9d" />
      <path fill="#a3cebb" d="M0 160Q75 56 152 98T279 93Q338 30 390 28V160Z" />
      <path fill="#65a294" d="M70 160Q143 76 218 121T390 72V160Z" />
      <path fill="#34786f" d="M180 160Q208 116 282 116T390 84V160Z" />
      <g stroke="#255d53" strokeWidth="2" fill="#255d53">
        <path fill="none" d="M343 160Q335 105 293 46M334 129Q339 100 365 69" />
        <path d="M305 64Q301 30 265 22Q277 56 305 64M322 94Q289 91 268 62Q310 65 322 94M319 87Q305 61 325 34Q336 68 319 87M338 113Q340 68 377 54Q368 87 338 113M337 124Q359 96 389 104Q370 128 337 124M337 143Q295 146 281 107Q317 111 337 143" />
      </g>
    </svg>
  );
}

export default function Booking({ admin = false }) {
  const prefix = admin ? "/admin" : "";
  const [catalog, setCatalog] = useState(null);
  const [retry, setRetry] = useState(0);
  const [step, setStep] = useState(0);
  const [branch, setBranch] = useState(null);
  const [chosen, setChosen] = useState([]);
  const [search, setSearch] = useState("");
  const [person, setPerson] = useState(null);
  const [day, setDay] = useState(() => dateAfter(1));
  const [time, setTime] = useState("");
  const [busy, setBusy] = useState(null);
  const [guest, setGuest] = useState({ name: "", phone: "", notes: "" });
  const [error, setError] = useState("");
  const [saving, setSaving] = useState(false);
  const [receipt, setReceipt] = useState(null);
  useEffect(() => {
    let active = true;
    api(prefix + "/catalog")
      .then((data) => {
        if (active) {
          setCatalog(data);
          setBranch(data.branches[0]);
        }
      })
      .catch((e) => {
        if (active) setError(e.message);
      });
    return () => {
      active = false;
    };
  }, [prefix, retry]);
  useEffect(() => {
    if (step !== 1 || !person || !day) return;
    let active = true;
    api(prefix + "/slots?id=" + person.id + "&date=" + day)
      .then((rows) => {
        if (active) setBusy(rows);
      })
      .catch((e) => {
        if (active) setError(e.message);
      });
    return () => {
      active = false;
    };
  }, [prefix, person, day, step]);
  if (!catalog)
    return error ? (
      <p role="alert">
        {error}{" "}
        <button
          onClick={() => {
            setError("");
            setRetry(retry + 1);
          }}
        >
          Thử lại
        </button>
      </p>
    ) : (
      <p role="status">Đang tải danh mục…</p>
    );
  if (!branch) return <p>Chưa có chi nhánh nhận lịch.</p>;
  const services = catalog.services.filter((s) =>
    fold(s.name).includes(fold(search.trim())),
  );
  const staff = catalog.practitioners.filter((p) => p.branch_id === branch.id);
  const duration = chosen.reduce(
    (sum, s) => sum + Number(s.current_duration_minutes),
    0,
  );
  const total = chosen.reduce((sum, s) => sum + Number(s.current_price), 0);
  const slots = available(branch, person, day, busy, duration);
  function resetTime() {
    setTime("");
    setBusy(null);
    setError("");
  }
  function move(next) {
    if (next === 1) {
      resetTime();
      if (!person) setPerson(staff[0]);
    }
    setError("");
    setStep(next);
    window.scrollTo(0, 0);
  }
  async function submit(event) {
    event.preventDefault();
    if (saving) return;
    if (step < 2) {
      move(step + 1);
      return;
    }
    if (!guest.name.trim()) return setError("Vui lòng nhập họ và tên.");
    const phone = guest.phone.replace(/[\s.()\-]/g, "").replace(/^\+?84/, "0");
    if (!/^0[35789]\d{8}$/.test(phone))
      return setError("Vui lòng nhập số di động Việt Nam hợp lệ.");
    setSaving(true);
    setError("");
    try {
      const result = await api(prefix + "/book", {
        p_branch_id: branch.id,
        p_practitioner_id: person.id,
        p_service_ids: chosen.map((s) => s.id),
        p_start_time: day + "T" + time + ":00+07:00",
        p_customer_name: guest.name.trim(),
        p_customer_phone: phone,
        p_notes: guest.notes.trim() || null,
      });
      setReceipt(result);
      window.scrollTo(0, 0);
    } catch (e) {
      if (e.status === 409 || /trùng|đã có|vừa được|khung giờ/i.test(e.message))
        move(1);
      setError(e.message);
    } finally {
      setSaving(false);
    }
  }
  if (receipt)
    return (
      <div className="ac-book ac-success">
        <CircleCheck size={44} />
        <h1>Đã đặt lịch thành công</h1>
        <p>Lưu mã lịch hẹn để xuất trình khi đến phòng khám.</p>
        <strong>{receipt.booking_code}</strong>
        <p>
          {time} · {showDate(day)} · {receipt.total_duration_minutes} phút
        </p>
        <p>
          {branch.name} · {person.full_name}
        </p>
        <p>{branch.address}</p>
        <p>{chosen.map((s) => s.name).join(", ")}</p>
        <h3>{money(receipt.total_amount)}</h3>
        <button
          onClick={() => {
            setGuest({ name: "", phone: "", notes: "" });
            setChosen([]);
            setReceipt(null);
            setSearch("");
            setPerson(null);
            resetTime();
            move(0);
            setCatalog(null);
            setRetry(retry + 1);
          }}
        >
          Đặt lịch khác
        </button>
      </div>
    );
  return (
    <form className="ac-book" onSubmit={submit}>
      {!admin && (
        <div className="ac-intro">
          <Landscape />
          <h1>Đặt lịch hẹn</h1>
          <p>Chọn dịch vụ và thời gian phù hợp với bạn.</p>
        </div>
      )}
      <ol className="ac-steps">
        {["Dịch vụ", "Thời gian", "Xác nhận"].map((title, i) => (
          <li
            key={title}
            aria-current={i === step ? "step" : undefined}
            className={i <= step ? "ac-on" : ""}
          >
            <span>{i < step ? <Check size={16} /> : i + 1}</span>
            {title}
          </li>
        ))}
      </ol>
      <div className="ac-layout">
        <div className="ac-options">
          {step === 0 && (
            <>
              <div className="ac-box">
                <label>
                  Chi nhánh
                  <select
                    value={branch.id}
                    onChange={(e) => {
                      setBranch(
                        catalog.branches.find((b) => b.id === +e.target.value),
                      );
                      setPerson(null);
                      resetTime();
                    }}
                  >
                    {catalog.branches.map((b) => (
                      <option key={b.id} value={b.id}>
                        {b.name}
                      </option>
                    ))}
                  </select>
                </label>
                <small>
                  <MapPin size={16} />
                  {branch.address}
                </small>
              </div>
              <div className="ac-box">
                <h2>Chọn dịch vụ</h2>
                <p>Có thể chọn nhiều dịch vụ trong một lần hẹn.</p>
                <div className="ac-find">
                  <Search size={18} />
                  <input
                    type="search"
                    aria-label="Tìm dịch vụ"
                    placeholder="Tìm dịch vụ"
                    value={search}
                    onChange={(e) => setSearch(e.target.value)}
                    onKeyDown={(e) => {
                      if (e.key === "Enter") e.preventDefault();
                    }}
                  />
                </div>
                {!services.length && <p>Không tìm thấy dịch vụ.</p>}
                {services.map((s) => {
                  const selected = chosen.includes(s);
                  return (
                    <button
                      key={s.id}
                      type="button"
                      className="ac-service"
                      aria-pressed={selected}
                      onClick={() => {
                        setChosen(
                          selected
                            ? chosen.filter((x) => x !== s)
                            : [...chosen, s],
                        );
                        resetTime();
                      }}
                    >
                      <span>
                        {s.name}
                        <small>
                          <Clock3 size={15} />
                          {s.current_duration_minutes} phút
                        </small>
                      </span>
                      <b>{money(s.current_price)}</b>
                      {selected ? <Check /> : <Plus />}
                    </button>
                  );
                })}
              </div>
            </>
          )}
          {step === 1 && (
            <div className="ac-box">
              <label>
                Chuyên viên
                <select
                  value={person?.id ?? ""}
                  onChange={(e) => {
                    setPerson(staff.find((p) => p.id === +e.target.value));
                    resetTime();
                  }}
                >
                  {staff.map((p) => (
                    <option key={p.id} value={p.id}>
                      {p.full_name}
                    </option>
                  ))}
                </select>
              </label>
              {person ? (
                <small>{person.specialty}</small>
              ) : (
                <p>Chưa có chuyên viên làm việc tại chi nhánh này.</p>
              )}
              <label>
                Ngày hẹn
                <input
                  type="date"
                  required
                  min={today()}
                  max={dateAfter(364)}
                  value={day}
                  onChange={(e) => {
                    setDay(e.target.value);
                    resetTime();
                  }}
                />
              </label>
              <h2>Khung giờ trống</h2>
              <p>Giờ Việt Nam · {duration} phút cho toàn bộ dịch vụ</p>
              {person &&
                day &&
                (!busy ? (
                  !error && <p role="status">Đang tải khung giờ…</p>
                ) : !slots.length ? (
                  <p>
                    Không còn khung giờ phù hợp. Vui lòng chọn ngày hoặc chuyên
                    viên khác.
                  </p>
                ) : (
                  <div className="ac-times">
                    {slots.map((t) => (
                      <button
                        type="button"
                        key={t}
                        aria-pressed={time === t}
                        onClick={() => {
                          setTime(t);
                          setError("");
                        }}
                      >
                        {t}
                      </button>
                    ))}
                  </div>
                ))}
            </div>
          )}
          {step === 2 && (
            <div className="ac-box">
              <h2>Thông tin khách hàng</h2>
              <label>
                Họ và tên
                <input
                  name="name"
                  autoComplete="name"
                  required
                  maxLength={200}
                  value={guest.name}
                  onChange={(e) => setGuest({ ...guest, name: e.target.value })}
                />
              </label>
              <label>
                Số điện thoại
                <input
                  name="phone"
                  autoComplete="tel"
                  type="tel"
                  required
                  maxLength={24}
                  value={guest.phone}
                  onChange={(e) =>
                    setGuest({ ...guest, phone: e.target.value })
                  }
                />
              </label>
              <label>
                Ghi chú (không bắt buộc)
                <textarea
                  rows={3}
                  maxLength={1000}
                  value={guest.notes}
                  onChange={(e) =>
                    setGuest({ ...guest, notes: e.target.value })
                  }
                />
              </label>
            </div>
          )}
        </div>
        <aside className="ac-box ac-receipt">
          <h2>
            <ReceiptText size={21} /> Lịch hẹn của bạn
          </h2>
          <p>{branch.name}</p>
          {step > 0 && person && (
            <p>
              {person.full_name}
              {day && (
                <>
                  <br />
                  {showDate(day)}{" "}
                  {time &&
                    " · " + time + " – " + showTime(minutes(time) + duration)}
                </>
              )}
            </p>
          )}
          {!chosen.length && <p>Chưa chọn dịch vụ</p>}
          {chosen.map((s) => (
            <div className="ac-line" key={s.id}>
              <span>{s.name}</span>
              <b>{money(s.current_price)}</b>
            </div>
          ))}
          <div className="ac-actions">
            {error && <p role="alert">{error}</p>}
            <div className="ac-line">
              <span>
                {chosen.length} dịch vụ · {duration} phút
              </span>
              <strong>{money(total)}</strong>
            </div>
            <div className="ac-nav">
              {step > 0 && (
                <button
                  className="secondary"
                  type="button"
                  aria-label="Quay lại"
                  disabled={saving}
                  onClick={() => move(step - 1)}
                >
                  <ArrowLeft />
                </button>
              )}
              <button
                type="submit"
                disabled={saving || !chosen.length || (step === 1 && !time)}
              >
                {step < 2 ? (
                  <>
                    Tiếp tục <ArrowRight size={18} />
                  </>
                ) : saving ? (
                  "Đang đặt lịch…"
                ) : (
                  <>
                    Xác nhận đặt lịch <CalendarCheck size={18} />
                  </>
                )}
              </button>
            </div>
          </div>
        </aside>
      </div>
    </form>
  );
}
