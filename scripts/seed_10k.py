"""
AuraClinic Phase 4A — 10,000-Row Realistic Data Seeding Pipeline
File: scripts/seed_10k.py

Design guarantees:
- Seeds directly into real Supabase PostgreSQL via DATABASE_URL.
- Does NOT disable any triggers, RLS, Exclusion Constraints, or Foreign Keys.
- Uses a fixed random seed (SEED = 20260401) for deterministic reproducibility.
- Protects against duplicate seeding: inspects current row counts first and aborts
  safely if 10,000+ appointments already exist (never TRUNCATEs or DELETEs existing data).
- Follows real timeline order in two phases so catalog price changes & Soft Delete
  are naturally preserved in appointment_items snapshots and service_price_history.
"""

from __future__ import annotations

import random
import sys
from dataclasses import dataclass
from datetime import date, datetime, time, timedelta, timezone
from pathlib import Path
from typing import Any

from isolated import verified_url
import psycopg

SEED = 20260401
VN_TZ = timezone(timedelta(hours=7))

TARGET_CUSTOMERS = 3000
TARGET_APPOINTMENTS = 10000
BATCH_SIZE = 500

# Simulated Vietnamese name components (non-PII synthetic pool)
LAST_NAMES = [
    "Nguyễn", "Trần", "Lê", "Phạm", "Hoàng", "Huỳnh", "Phan",
    "Vũ", "Võ", "Đặng", "Bùi", "Đỗ", "Hồ", "Ngô", "Dương", "Lý",
]
MIDDLE_NAMES = [
    "Văn", "Thị", "Minh", "Ngọc", "Hoàng", "Thanh", "Thu", "Quốc",
    "Gia", "Anh", "Khánh", "Phương", "Đức", "Hải", "Bảo", "Thảo",
]
FIRST_NAMES = [
    "An", "Anh", "Bình", "Châu", "Chi", "Dũng", "Dương", "Giang",
    "Hà", "Hải", "Hân", "Hiếu", "Hoa", "Hùng", "Hương", "Huy",
    "Khang", "Khánh", "Khoa", "Lâm", "Lan", "Linh", "Long", "Mai",
    "Minh", "My", "Nam", "Nga", "Ngân", "Ngọc", "Nhung", "Nhi",
    "Phong", "Phúc", "Phương", "Quân", "Quang", "Quỳnh", "Sơn", "Tâm",
    "Tân", "Thảo", "Thịnh", "Thu", "Thủy", "Tiến", "Trang", "Trí",
    "Trung", "Tú", "Tuấn", "Tùng", "Uyên", "Vân", "Việt", "Vy",
]

BRANCHES_DATA = [
    (
        "Q1_HCM",
        "Quận 1 — TP.HCM",
        "128 Nguyễn Huệ, Phường Bến Nghé, Quận 1, TP. Hồ Chí Minh",
        "02838221001",
        "Asia/Ho_Chi_Minh",
        time(8, 0),
        time(21, 0),
    ),
    (
        "CG_HN",
        "Cầu Giấy — Hà Nội",
        "68 Trần Thái Tông, Phường Dịch Vọng, Quận Cầu Giấy, Hà Nội",
        "02437662002",
        "Asia/Ho_Chi_Minh",
        time(8, 0),
        time(21, 0),
    ),
    (
        "HC_DN",
        "Hải Châu — Đà Nẵng",
        "45 Bạch Đằng, Phường Hải Châu 1, Quận Hải Châu, Đà Nẵng",
        "02363883003",
        "Asia/Ho_Chi_Minh",
        time(8, 0),
        time(21, 0),
    ),
]

# 15 practitioners distributed across the 3 branches (6 in Q1, 5 in CG, 4 in HC).
# One practitioner in Q1_HCM (Phạm Quốc Bảo) resigns mid-year after phase 1 appointments.
PRACTITIONERS_DATA = [
    ("Q1_HCM", "BS. Trần Minh Khang", "Trị liệu cơ xương khớp", time(8, 30), time(20, 30), [1, 2, 3, 4, 5, 6, 7]),
    ("Q1_HCM", "CV. Nguyễn Ngọc Thảo", "Chăm sóc phục hồi chuyên sâu", time(8, 30), time(20, 30), [1, 2, 3, 4, 5, 6, 7]),
    ("Q1_HCM", "CV. Lê Hoàng Nam", "Vật lý trị liệu thể thao", time(8, 30), time(20, 30), [1, 2, 3, 4, 5, 6, 7]),
    ("Q1_HCM", "BS. Võ Thanh Hà", "Châm cứu & Dưỡng sinh", time(8, 30), time(20, 30), [1, 2, 3, 4, 5, 6, 7]),
    ("Q1_HCM", "CV. Đặng Thu Phương", "Thư giãn & Giải tỏa áp lực", time(8, 30), time(20, 30), [1, 2, 3, 4, 5, 6, 7]),
    ("Q1_HCM", "CV. Phạm Quốc Bảo", "Trị liệu cột sống", time(8, 30), time(20, 30), [1, 2, 3, 4, 5, 6, 7]),
    ("CG_HN", "BS. Hoàng Đức Anh", "Trị liệu cơ xương khớp", time(8, 30), time(20, 30), [1, 2, 3, 4, 5, 6, 7]),
    ("CG_HN", "CV. Bùi Khánh Linh", "Chăm sóc da & Phục hồi", time(8, 30), time(20, 30), [1, 2, 3, 4, 5, 6, 7]),
    ("CG_HN", "CV. Ngô Gia Huy", "Vật lý trị liệu cổ vai gáy", time(8, 30), time(20, 30), [1, 2, 3, 4, 5, 6, 7]),
    ("CG_HN", "BS. Đỗ Thu Trang", "Y học cổ truyền trị liệu", time(8, 30), time(20, 30), [1, 2, 3, 4, 5, 6, 7]),
    ("CG_HN", "CV. Vũ Hải Yến", "Chăm sóc tuần hoàn & Thư giãn", time(8, 30), time(20, 30), [1, 2, 3, 4, 5, 6, 7]),
    ("HC_DN", "BS. Huỳnh Tấn Phát", "Trị liệu cơ xương khớp", time(8, 30), time(20, 30), [1, 2, 3, 4, 5, 6, 7]),
    ("HC_DN", "CV. Phan Bảo Ngọc", "Chăm sóc phục hồi chuyên sâu", time(8, 30), time(20, 30), [1, 2, 3, 4, 5, 6, 7]),
    ("HC_DN", "CV. Dương Minh Quân", "Vật lý trị liệu thể thao", time(8, 30), time(20, 30), [1, 2, 3, 4, 5, 6, 7]),
    ("HC_DN", "CV. Lý Thảo Vy", "Thư giãn tinh dầu thảo mộc", time(8, 30), time(20, 30), [1, 2, 3, 4, 5, 6, 7]),
]

# 18 services with initial phase-1 pricing & duration
SERVICES_DATA = [
    ("SVC-01", "Trị liệu cổ vai gáy chuyên sâu", "Giải tỏa căng cơ vùng cổ vai gáy", 450000, 60),
    ("SVC-02", "Châm cứu dưỡng sinh toàn thân", "Cân bằng khí huyết và giảm đau nhức", 520000, 60),
    ("SVC-03", "Kéo giãn cột sống thắt lưng", "Phục hồi vận động cho dân văn phòng", 600000, 60),
    ("SVC-04", "Vật lý trị liệu khớp gối", "Tái tạo vận động sau chấn thương", 550000, 60),
    ("SVC-05", "Bấm huyệt thư giãn đầu & mặt", "Giảm đau đầu và cải thiện giấc ngủ", 320000, 30),
    ("SVC-06", "Xông hơi thảo mộc giải độc", "Thải độc qua da bằng thảo dược thiên nhiên", 280000, 30),
    ("SVC-07", "Trị liệu đá nóng Himalaya", "Làm ấm sâu mô cơ và lưu thông tuần hoàn", 680000, 90),
    ("SVC-08", "Phục hồi cơ thể thao chuyên biệt", "Dành cho người tập luyện cường độ cao", 750000, 90),
    ("SVC-09", "Chăm sóc da mặt cấp ẩm phục hồi", "Dưỡng ẩm tầng sâu và làm dịu da", 490000, 60),
    ("SVC-10", "Nâng cơ mặt không xâm lấn", "Thư giãn cơ mặt và tăng đàn hồi", 850000, 90),
    ("SVC-11", "Gội đầu dưỡng sinh thảo dược", "Thư giãn da đầu kết hợp bấm huyệt cổ", 250000, 45),
    ("SVC-12", "Ngâm chân thảo dược & bấm huyệt", "Thư giãn bàn chân và kích thích huyệt đạo", 300000, 45),
    ("SVC-13", "Trị liệu suy giãn tĩnh mạch nhẹ", "Hỗ trợ lưu thông máu vùng chi dưới", 580000, 60),
    ("SVC-14", "Siêu âm trị liệu phục hồi mô mềm", "Ứng dụng sóng siêu âm giảm viêm cơ", 420000, 30),
    ("SVC-15", "Điện xung giảm đau cột sống", "Kích thích thần kinh cơ giảm đau nhanh", 390000, 30),
    ("SVC-16", "Tư vấn dinh dưỡng & tư thế học", "Đánh giá thể trạng và thiết kế lộ trình", 350000, 45),
    # Two services scheduled to be discontinued (Soft Deleted) after phase 1
    ("SVC-17", "Đắp parafin ấm bàn tay (Ngừng kinh doanh)", "Liệu trình cũ trước nâng cấp", 260000, 30),
    ("SVC-18", "Trị liệu giác hơi truyền thống (Ngừng kinh doanh)", "Dịch vụ cũ thay thế bằng công nghệ mới", 310000, 45),
]

# Catalog adjustments executed between phase 1 (H1 2026) and phase 2 (H2 2026)
PRICE_ADJUSTMENTS = [
    ("SVC-01", 600000, 90, "Điều chỉnh gói mở rộng 90 phút và cập nhật giá H2 2026"),
    ("SVC-03", 720000, 60, "Cập nhật đơn giá vật tư y tế H2 2026"),
    ("SVC-07", 790000, 90, "Điều chỉnh giá dịch vụ đá nóng cao cấp H2 2026"),
]
DISCONTINUED_CODES = ["SVC-17", "SVC-18"]


@dataclass
class PlannedAppt:
    branch_id: int
    practitioner_id: int
    customer_id: int
    start_time: datetime
    end_time: datetime
    total_duration: int
    total_amount: int
    target_status: str
    created_at: datetime
    deposit_at: datetime | None
    final_at: datetime | None
    cancel_at: datetime | None
    deposit_amount: int
    final_amount: int
    refund_amount: int
    payment_method: str
    cancel_reason: str | None
    items: list[tuple[int, int, str, int, int]]  # (service_id, seq, name, price, dur)


def generate_customers(rng: random.Random, count: int) -> list[tuple[str, str, str]]:
    """Generate deterministic, valid synthetic 10-digit Vietnamese mobile numbers."""
    prefixes = ["032", "033", "038", "056", "058", "070", "077", "081", "083", "088", "090", "091", "093", "098"]
    used_phones: set[str] = set()
    customers: list[tuple[str, str, str]] = []

    for i in range(count):
        # Deterministic unique 7-digit synthetic tail starting at 1000000
        prefix = prefixes[i % len(prefixes)]
        suffix = f"{1000000 + i:07d}"
        phone = f"{prefix}{suffix}"
        while phone in used_phones:
            suffix = f"{rng.randint(1000000, 9999999)}"
            phone = f"{prefix}{suffix}"
        used_phones.add(phone)

        full_name = f"{rng.choice(LAST_NAMES)} {rng.choice(MIDDLE_NAMES)} {rng.choice(FIRST_NAMES)}"
        email = f"khach.{i + 1:04d}@auraclinic-sim.invalid"
        customers.append((phone, full_name, email))
    return customers


def build_customer_assignment(
    rng: random.Random, customer_ids: list[int], branch_ids: list[int], total_appts: int
) -> list[tuple[int, int]]:
    """
    Create realistic repeat-visit and cross-branch customer distribution for 10,000 appointments.
    Returns a list of (customer_id, branch_id) of length total_appts.
    """
    q1_id, cg_id, hc_id = branch_ids
    weighted_branches = [q1_id, q1_id, q1_id, q1_id, cg_id, cg_id, cg_id, hc_id, hc_id]

    # Assign each customer a home branch and loyalty tier
    # Ensure ~300 VIP/repeat customers book across multiple branches
    home_branch: dict[int, int] = {}
    multi_branch_customers: set[int] = set()
    for idx, cid in enumerate(customer_ids):
        home_branch[cid] = weighted_branches[idx % len(weighted_branches)]
        if idx < 320:
            multi_branch_customers.add(cid)

    assignments: list[tuple[int, int]] = []
    # Guarantee every customer gets at least 1 appointment, then distribute remaining 7,000
    for cid in customer_ids:
        assignments.append((cid, home_branch[cid]))

    # Weighted pool: 45% repeat (idx 320..1699), 15% VIP (idx 0..449), 40% occasional
    vip_pool = customer_ids[:450]
    repeat_pool = customer_ids[450:1800]
    occasional_pool = customer_ids[1800:]

    remaining = total_appts - len(assignments)
    for _ in range(remaining):
        r = rng.random()
        if r < 0.42:
            cid = rng.choice(vip_pool)
        elif r < 0.88:
            cid = rng.choice(repeat_pool)
        else:
            cid = rng.choice(occasional_pool)

        if cid in multi_branch_customers and rng.random() < 0.45:
            other_branches = [b for b in branch_ids if b != home_branch[cid]]
            bid = rng.choice(other_branches)
        else:
            bid = home_branch[cid]
        assignments.append((cid, bid))

    rng.shuffle(assignments)
    return assignments


def plan_appointments_for_phase(
    rng: random.Random,
    assignments: list[tuple[int, int]],
    start_day: date,
    end_day: date,
    practitioners_by_branch: dict[int, list[int]],
    services_snapshot_pool: list[tuple[int, str, int, int]],
    target_statuses_weights: list[tuple[str, float]],
    practitioner_cursors: dict[tuple[int, date], int],
    phase_label: str,
) -> list[PlannedAppt]:
    """
    Schedule non-overlapping appointments strictly inside practitioner working hours (08:30-20:30 VN).
    """
    days_count = (end_day - start_day).days + 1
    all_days = [start_day + timedelta(days=offset) for offset in range(days_count)]
    payment_methods = ["cash", "bank_transfer", "card", "ewallet"]
    cancel_reasons = [
        "Khách bận công tác đột xuất",
        "Khách đổi lịch sang tuần sau",
        "Khách đặt nhầm khung giờ",
        "Lý do sức khỏe cá nhân",
    ]

    status_names = [s for s, _ in target_statuses_weights]
    status_probs = [w for _, w in target_statuses_weights]

    planned: list[PlannedAppt] = []

    for idx, (customer_id, branch_id) in enumerate(assignments):
        prac_list = practitioners_by_branch[branch_id]
        # Pick 1 to 3 services per appointment (~35% multi-service)
        r_svc = rng.random()
        num_items = 1 if r_svc < 0.65 else (2 if r_svc < 0.90 else 3)
        chosen_svcs = rng.sample(services_snapshot_pool, k=num_items)

        total_duration = sum(s[3] for s in chosen_svcs)
        total_amount = sum(s[2] for s in chosen_svcs)
        items = [
            (s[0], seq_idx + 1, s[1], s[2], s[3])
            for seq_idx, s in enumerate(chosen_svcs)
        ]

        # Find a day + practitioner slot without overlap inside 08:30..20:30 (510..1230 mins)
        placed = False
        for attempt in range(40):
            prac_id = prac_list[(idx + attempt) % len(prac_list)]
            day = all_days[(idx * 7 + attempt * 13 + rng.randint(0, days_count - 1)) % days_count]
            cursor_key = (prac_id, day)
            current_min = practitioner_cursors.get(cursor_key, 8 * 60 + 30)  # 08:30

            # Leave 0 or 15 min buffer between slots; align clean 15-min starts
            if current_min + total_duration <= 20 * 60 + 30:
                start_hour, start_minute = divmod(current_min, 60)
                start_dt = datetime(day.year, day.month, day.day, start_hour, start_minute, tzinfo=VN_TZ)
                end_dt = start_dt + timedelta(minutes=total_duration)
                # Advance cursor by duration + 15 min buffer
                practitioner_cursors[cursor_key] = current_min + total_duration + 15
                placed = True
                break

        if not placed:
            raise RuntimeError(
                f"Unable to place appointment {idx} in {phase_label} for branch {branch_id}: increase date span."
            )

        target_status = rng.choices(status_names, weights=status_probs, k=1)[0]
        created_at = start_dt - timedelta(days=rng.randint(1, 5), hours=rng.randint(0, 6))
        # Ensure occasional late-night boundary transactions around 23:45-23:59 VN
        if idx % 40 == 0:
            prev_day = day - timedelta(days=1)
            created_at = datetime(prev_day.year, prev_day.month, prev_day.day, 23, rng.randint(40, 59), tzinfo=VN_TZ)

        method = rng.choice(payment_methods)
        deposit_amount = 0
        final_amount = 0
        refund_amount = 0
        deposit_at: datetime | None = None
        final_at: datetime | None = None
        cancel_at: datetime | None = None
        cancel_reason: str | None = None

        if target_status == "completed":
            if rng.random() < 0.65:
                # Two-step: deposit (~30-50% rounded to 10k) + final_payment
                deposit_amount = max(50000, ((int(total_amount * rng.uniform(0.3, 0.5)) // 10000) * 10000))
                if deposit_amount >= total_amount:
                    deposit_amount = total_amount // 2
                final_amount = total_amount - deposit_amount
                deposit_at = created_at + timedelta(minutes=rng.randint(5, 180))
                if deposit_at >= end_dt:
                    deposit_at = start_dt - timedelta(minutes=30)
                final_at = end_dt + timedelta(minutes=rng.randint(2, 20))
            else:
                # Fixed deposit option preserves the deterministic RNG stream.
                deposit_amount = total_amount // 2
                deposit_at = created_at + timedelta(minutes=15)
                final_amount = total_amount - deposit_amount
                final_at = end_dt + timedelta(minutes=rng.randint(2, 20))
        elif target_status == "deposit_paid":
            deposit_amount = max(50000, ((int(total_amount * rng.uniform(0.3, 0.5)) // 10000) * 10000))
            if deposit_amount >= total_amount:
                deposit_amount = total_amount - 10000
            deposit_at = created_at + timedelta(minutes=rng.randint(10, 240))
        elif target_status == "cancelled":
            cancel_reason = rng.choice(cancel_reasons)
            cancel_at = start_dt - timedelta(hours=rng.randint(2, 24))
            if cancel_at <= created_at:
                cancel_at = created_at + timedelta(minutes=30)
            r_cancel = rng.random()
            if r_cancel < 0.35:
                # Cancelled after deposit with full refund
                deposit_amount = max(50000, ((int(total_amount * 0.4) // 10000) * 10000))
                if deposit_amount >= total_amount:
                    deposit_amount = total_amount // 2
                refund_amount = deposit_amount
                deposit_at = created_at + timedelta(minutes=15)
            elif r_cancel < 0.60:
                # Cancelled after deposit with partial refund (50% of deposit)
                deposit_amount = max(60000, ((int(total_amount * 0.4) // 10000) * 10000))
                if deposit_amount >= total_amount:
                    deposit_amount = total_amount // 2
                refund_amount = (deposit_amount // 20000) * 10000
                deposit_at = created_at + timedelta(minutes=15)
            # Remaining 40%: cancelled directly from booked without deposit

        planned.append(
            PlannedAppt(
                branch_id=branch_id,
                practitioner_id=prac_id,
                customer_id=customer_id,
                start_time=start_dt,
                end_time=end_dt,
                total_duration=total_duration,
                total_amount=total_amount,
                target_status=target_status,
                created_at=created_at,
                deposit_at=deposit_at,
                final_at=final_at,
                cancel_at=cancel_at,
                deposit_amount=deposit_amount,
                final_amount=final_amount,
                refund_amount=refund_amount,
                payment_method=method,
                cancel_reason=cancel_reason,
                items=items,
            )
        )

    return planned


def insert_appointment_batch(cur: psycopg.Cursor[Any], batch: list[PlannedAppt]) -> None:
    """
    Insert one batch of appointments, items, payment ledger entries, and state transitions
    inside a single PostgreSQL transaction with all triggers and constraints active.
    """
    appt_rows = [
        (
            a.branch_id,
            a.practitioner_id,
            a.customer_id,
            a.start_time,
            a.end_time,
            a.total_duration,
            a.total_amount,
            "booked",
            "Seeded appointment",
            a.created_at,
        )
        for a in batch
    ]

    cur.executemany(
        """
        INSERT INTO public.appointments (
            branch_id, practitioner_id, customer_id,
            start_time, end_time, total_duration_minutes, total_amount,
            status, notes, created_at
        ) VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
        RETURNING id
        """,
        appt_rows,
        returning=True,
    )

    appt_ids: list[int] = []
    while True:
        row = cur.fetchone()
        if row is not None:
            appt_ids.append(row[0])
        if not cur.nextset():
            break

    if len(appt_ids) != len(batch):
        raise RuntimeError(f"Expected {len(batch)} inserted appointment IDs, got {len(appt_ids)}")

    # Insert appointment_items
    item_rows = []
    for appt_id, a in zip(appt_ids, batch):
        for service_id, seq, s_name, s_price, s_dur in a.items:
            item_rows.append((appt_id, service_id, seq, s_name, s_price, s_dur, a.created_at))

    cur.executemany(
        """
        INSERT INTO public.appointment_items (
            appointment_id, service_id, sequence_order,
            service_name_snapshot, unit_price_snapshot, duration_minutes_snapshot, created_at
        ) VALUES (%s, %s, %s, %s, %s, %s, %s)
        """,
        item_rows,
    )

    # Step 1 payments: deposits
    deposit_rows = []
    to_deposit_paid_ids: list[tuple[int]] = []
    for appt_id, a in zip(appt_ids, batch):
        if a.deposit_amount > 0:
            deposit_rows.append(
                (
                    appt_id,
                    a.branch_id,
                    "deposit",
                    a.deposit_amount,
                    a.payment_method,
                    a.deposit_at,
                    f"SEED-DEP-{appt_id}",
                )
            )
            to_deposit_paid_ids.append((appt_id,))

    if deposit_rows:
        cur.executemany(
            """
            INSERT INTO public.payment_transactions (
                appointment_id, branch_id, transaction_type, amount,
                payment_method, transacted_at, reference_code
            ) VALUES (%s, %s, %s, %s, %s, %s, %s)
            """,
            deposit_rows,
        )
        cur.executemany(
            "UPDATE public.appointments SET status = 'deposit_paid' WHERE id = %s",
            to_deposit_paid_ids,
        )

    # Step 2 payments: final_payment and refund separated into distinct statements
    # so BEFORE INSERT triggers never miss prior rows in the same multi-row statement.
    final_tx_rows = []
    refund_tx_rows = []
    complete_updates: list[tuple[datetime, int]] = []
    cancel_updates: list[tuple[datetime, str, int]] = []

    for appt_id, a in zip(appt_ids, batch):
        if a.final_amount > 0:
            final_tx_rows.append(
                (
                    appt_id,
                    a.branch_id,
                    "final_payment",
                    a.final_amount,
                    a.payment_method,
                    a.final_at,
                    f"SEED-FIN-{appt_id}",
                )
            )
        if a.refund_amount > 0:
            refund_tx_rows.append(
                (
                    appt_id,
                    a.branch_id,
                    "refund",
                    a.refund_amount,
                    a.payment_method,
                    a.cancel_at,
                    f"SEED-REF-{appt_id}",
                )
            )
        if a.target_status == "completed":
            complete_updates.append((a.final_at or a.end_time, appt_id))
        elif a.target_status == "cancelled":
            cancel_updates.append((a.cancel_at or a.start_time, a.cancel_reason or "Cancelled", appt_id))

    if final_tx_rows:
        cur.executemany(
            """
            INSERT INTO public.payment_transactions (
                appointment_id, branch_id, transaction_type, amount,
                payment_method, transacted_at, reference_code
            ) VALUES (%s, %s, %s, %s, %s, %s, %s)
            """,
            final_tx_rows,
        )

    if refund_tx_rows:
        cur.executemany(
            """
            INSERT INTO public.payment_transactions (
                appointment_id, branch_id, transaction_type, amount,
                payment_method, transacted_at, reference_code
            ) VALUES (%s, %s, %s, %s, %s, %s, %s)
            """,
            refund_tx_rows,
        )

    if complete_updates:
        cur.executemany(
            "UPDATE public.appointments SET status = 'completed', completed_at = %s WHERE id = %s",
            complete_updates,
        )

    if cancel_updates:
        cur.executemany(
            "UPDATE public.appointments SET status = 'cancelled', cancelled_at = %s, cancelled_reason = %s WHERE id = %s",
            cancel_updates,
        )


def main() -> int:
    rng = random.Random(SEED)
    db_url = verified_url()

    with psycopg.connect(db_url, autocommit=False) as conn:
        with conn.cursor() as cur:
            # Serialize seed jobs and commit the entire dataset atomically.
            cur.execute("SELECT pg_advisory_xact_lock(20260401)")
            cur.execute("SELECT COUNT(*) FROM public.appointments;")
            existing_appts = cur.fetchone()[0]
            if existing_appts >= TARGET_APPOINTMENTS:
                print(
                    f"[SKIP] Database already has {existing_appts} appointments "
                    f"(target={TARGET_APPOINTMENTS}). No duplicate rows inserted."
                )
                return 0
            if existing_appts > 0:
                print(
                    f"[ABORT] Found partial dataset ({existing_appts} appointments). "
                    "Refusing to truncate or duplicate. Inspect database manually."
                )
                return 1

            cur.execute("""SELECT EXISTS (SELECT FROM public.branches)
                           OR EXISTS (SELECT FROM public.customers)
                           OR EXISTS (SELECT FROM public.services)""")
            if cur.fetchone()[0]:
                raise RuntimeError("Existing catalog or customers. Refusing to mix datasets.")

            # 1. Seed 3 branches
            cur.executemany(
                """
                INSERT INTO public.branches (code, name, address, phone, timezone, open_time, close_time)
                VALUES (%s, %s, %s, %s, %s, %s, %s)
                ON CONFLICT (code) DO NOTHING
                """,
                BRANCHES_DATA,
            )
            cur.execute("SELECT code, id FROM public.branches ORDER BY id;")
            branch_map = {code: bid for code, bid in cur.fetchall()}
            branch_ids = [branch_map["Q1_HCM"], branch_map["CG_HN"], branch_map["HC_DN"]]

            # 2. Seed 15 practitioners
            cur.execute("SELECT COUNT(*) FROM public.practitioners;")
            if cur.fetchone()[0] == 0:
                prac_rows = [
                    (branch_map[b_code], name, spec, w_start, w_end, w_days)
                    for b_code, name, spec, w_start, w_end, w_days in PRACTITIONERS_DATA
                ]
                cur.executemany(
                    """
                    INSERT INTO public.practitioners (
                        branch_id, full_name, specialty, work_start_time, work_end_time, working_days
                    ) VALUES (%s, %s, %s, %s, %s, %s)
                    """,
                    prac_rows,
                )

            cur.execute("SELECT id, branch_id, full_name FROM public.practitioners ORDER BY id;")
            all_pracs = cur.fetchall()
            resigned_prac_id = next(pid for pid, _, name in all_pracs if "Phạm Quốc Bảo" in name)
            pracs_by_branch_phase1: dict[int, list[int]] = {bid: [] for bid in branch_ids}
            pracs_by_branch_phase2: dict[int, list[int]] = {bid: [] for bid in branch_ids}
            for pid, bid, _ in all_pracs:
                pracs_by_branch_phase1[bid].append(pid)
                if pid != resigned_prac_id:
                    pracs_by_branch_phase2[bid].append(pid)

            # 3. Seed 18 services (with initial historical pricing)
            cur.executemany(
                """
                INSERT INTO public.services (
                    code, name, description, current_price, current_duration_minutes, created_at
                ) VALUES (%s, %s, %s, %s, %s, %s)
                ON CONFLICT (code) DO NOTHING
                """,
                [
                    (code, name, desc, price, dur, datetime(2025, 12, 15, 9, 0, tzinfo=VN_TZ))
                    for code, name, desc, price, dur in SERVICES_DATA
                ],
            )
            cur.execute(
                "SELECT id, code, name, current_price, current_duration_minutes FROM public.services ORDER BY id;"
            )
            services_phase1_rows = cur.fetchall()
            services_pool_phase1 = [(sid, name, price, dur) for sid, _, name, price, dur in services_phase1_rows]

            # 4. Seed 3,000 customers
            cur.execute("SELECT COUNT(*) FROM public.customers;")
            existing_customers = cur.fetchone()[0]
            if existing_customers == 0:
                cust_rows = generate_customers(rng, TARGET_CUSTOMERS)
                cur.executemany(
                    "INSERT INTO public.customers (phone_normalized, full_name, email) VALUES (%s, %s, %s)",
                    cust_rows,
                )
            elif existing_customers != TARGET_CUSTOMERS:
                raise RuntimeError(f"Expected 0 or {TARGET_CUSTOMERS} customers, found {existing_customers}")

            cur.execute("SELECT id FROM public.customers ORDER BY id;")
            customer_ids = [r[0] for r in cur.fetchall()]
            print(f"Seeded reference data: {len(branch_ids)} branches, {len(all_pracs)} practitioners, "
                  f"{len(services_phase1_rows)} services, {len(customer_ids)} customers.")

        # 5. Plan 10,000 appointments split into H1 2026 (5,000) & H2 2026 (5,000)
        all_assignments = build_customer_assignment(rng, customer_ids, branch_ids, TARGET_APPOINTMENTS)
        phase1_assignments = all_assignments[:5000]
        phase2_assignments = all_assignments[5000:]

        cursors: dict[tuple[int, date], int] = {}
        phase1_planned = plan_appointments_for_phase(
            rng=rng,
            assignments=phase1_assignments,
            start_day=date(2026, 1, 2),
            end_day=date(2026, 6, 30),
            practitioners_by_branch=pracs_by_branch_phase1,
            services_snapshot_pool=services_pool_phase1,
            target_statuses_weights=[
                ("completed", 0.85),
                ("cancelled", 0.15),
            ],
            practitioner_cursors=cursors,
            phase_label="Phase 1 (H1 2026)",
        )

        # Insert Phase 1 in batches of BATCH_SIZE
        for offset in range(0, len(phase1_planned), BATCH_SIZE):
            batch = phase1_planned[offset : offset + BATCH_SIZE]
            with conn.cursor() as cur:
                insert_appointment_batch(cur, batch)
            print(f"Prepared Phase 1 batch: {offset + len(batch)}/{len(phase1_planned)}")

        # 6. Mid-year business events: price increases, service Soft Delete, and 1 practitioner resigning
        with conn.cursor() as cur:
            for code, new_price, new_dur, _ in PRICE_ADJUSTMENTS:
                cur.execute(
                    """
                    UPDATE public.services
                    SET current_price = %s,
                        current_duration_minutes = %s
                    WHERE code = %s
                    """,
                    (new_price, new_dur, code),
                )
            for code in DISCONTINUED_CODES:
                cur.execute(
                    """
                    UPDATE public.services
                    SET is_active = FALSE,
                        discontinued_at = %s
                    WHERE code = %s
                    """,
                    (datetime(2026, 7, 1, 0, 0, tzinfo=VN_TZ), code),
                )
            cur.execute(
                "UPDATE public.practitioners SET is_active = FALSE WHERE id = %s",
                (resigned_prac_id,),
            )
            cur.execute(
                """
                SELECT id, name, current_price, current_duration_minutes
                FROM public.services
                WHERE is_active = TRUE AND deleted_at IS NULL
                ORDER BY id;
                """
            )
            services_pool_phase2 = cur.fetchall()
        print("Applied H2 catalog price adjustments, 2 Soft Deleted services, and 1 resigned practitioner.")

        # 7. Plan & Insert Phase 2 (H2 2026: July 1 - Dec 6, 2026) using updated prices & active catalog
        phase2_planned = plan_appointments_for_phase(
            rng=rng,
            assignments=phase2_assignments,
            start_day=date(2026, 7, 1),
            end_day=date(2026, 12, 6),
            practitioners_by_branch=pracs_by_branch_phase2,
            services_snapshot_pool=services_pool_phase2,
            target_statuses_weights=[
                ("completed", 0.59),
                ("deposit_paid", 0.20),
                ("booked", 0.16),
                ("cancelled", 0.05),
            ],
            practitioner_cursors=cursors,
            phase_label="Phase 2 (H2 2026)",
        )

        for offset in range(0, len(phase2_planned), BATCH_SIZE):
            batch = phase2_planned[offset : offset + BATCH_SIZE]
            with conn.cursor() as cur:
                insert_appointment_batch(cur, batch)
            print(f"Prepared Phase 2 batch: {offset + len(batch)}/{len(phase2_planned)}")

        # 8. Refresh planner statistics
        with conn.cursor() as cur:
            cur.execute("ANALYZE;")

        # 9. Print actual table counts
        with conn.cursor() as cur:
            for tbl in [
                "branches",
                "practitioners",
                "services",
                "service_price_history",
                "customers",
                "appointments",
                "appointment_items",
                "payment_transactions",
                "status_history",
            ]:
                cur.execute(f"SELECT COUNT(*) FROM public.{tbl};")
                print(f"  public.{tbl}: {cur.fetchone()[0]}")

    return 0


if __name__ == "__main__":
    sys.exit(main())
