"""
AuraClinic Phase 4A — Independent KPI Verification Script
File: scripts/verify_kpis.py

Verifies all 3 PostgreSQL Reporting RPCs (Net Revenue, Top Practitioners, Repeat Customer Rate)
by calling the real Supabase RPC endpoints with an authenticated hq_admin JWT AND comparing
against independent Python Decimal/integer calculations from raw PostgreSQL records.
Writes verified results to docs/KPI_VERIFICATION.md.
"""

from __future__ import annotations

import os
import sys
from collections import defaultdict
from datetime import date, datetime, time, timedelta, timezone
from decimal import Decimal, ROUND_HALF_UP
from pathlib import Path
from typing import Any
from urllib.parse import urlsplit

from dotenv import load_dotenv
import psycopg
from supabase import create_client

VN_TZ = timezone(timedelta(hours=7))


def load_config() -> dict[str, str]:
    load_dotenv()
    keys = [
        "SUPABASE_URL",
        "SUPABASE_ANON_KEY",
        "DATABASE_URL",
        "HQ_ADMIN_EMAIL",
        "HQ_ADMIN_PASSWORD",
    ]
    cfg: dict[str, str] = {}
    for k in keys:
        val = os.getenv(k, "").strip()
        if not val:
            raise RuntimeError(f"Missing required environment variable: {k}")
        cfg[k] = val
    ref = "pfxnkgtchtnglqborrzx"
    db = urlsplit(cfg["DATABASE_URL"])
    if cfg["SUPABASE_URL"].rstrip("/") != f"https://{ref}.supabase.co" or not (
        db.hostname == f"db.{ref}.supabase.co"
        or ((db.hostname or "").endswith(".pooler.supabase.com") and db.username == f"postgres.{ref}")
    ):
        raise RuntimeError("Unexpected AuraClinic project reference")
    return cfg


def vn_half_open_bounds(from_d: date, to_d: date) -> tuple[datetime, datetime]:
    start_dt = datetime.combine(from_d, time(0, 0), tzinfo=VN_TZ)
    end_dt = datetime.combine(to_d + timedelta(days=1), time(0, 0), tzinfo=VN_TZ)
    return start_dt, end_dt


def independent_net_revenue(
    conn: psycopg.Connection, from_d: date, to_d: date, branch_id: int | None
) -> dict[str, int]:
    start_dt, end_dt = vn_half_open_bounds(from_d, to_d)
    sql = """
        SELECT transaction_type::TEXT, amount
        FROM public.payment_transactions
        WHERE transacted_at >= %s
          AND transacted_at < %s
    """
    params: list[Any] = [start_dt, end_dt]
    if branch_id is not None:
        sql += " AND branch_id = %s"
        params.append(branch_id)

    total_deposit = 0
    total_final = 0
    total_refund = 0
    tx_count = 0

    with conn.cursor() as cur:
        cur.execute(sql, params)
        for tx_type, amount in cur:
            amt = int(amount)
            tx_count += 1
            if tx_type == "deposit":
                total_deposit += amt
            elif tx_type == "final_payment":
                total_final += amt
            elif tx_type == "refund":
                total_refund += amt

    total_collected = total_deposit + total_final
    return {
        "total_deposit": total_deposit,
        "total_final_payment": total_final,
        "total_collected": total_collected,
        "total_refund": total_refund,
        "net_revenue": total_collected - total_refund,
        "transaction_count": tx_count,
    }


def independent_top_practitioners(
    conn: psycopg.Connection, from_d: date, to_d: date, branch_id: int | None, limit: int = 10
) -> list[dict[str, Any]]:
    start_dt, end_dt = vn_half_open_bounds(from_d, to_d)

    # Fetch appointment items to independently sum historical snapshots (never current service price)
    sql = """
        SELECT
            a.id,
            a.practitioner_id,
            p.full_name,
            a.branch_id,
            b.name,
            ai.unit_price_snapshot
        FROM public.appointments a
        JOIN public.practitioners p ON p.id = a.practitioner_id
        JOIN public.branches b ON b.id = a.branch_id
        JOIN public.appointment_items ai ON ai.appointment_id = a.id
        WHERE a.status = 'completed'
          AND a.start_time >= %s
          AND a.start_time < %s
    """
    params: list[Any] = [start_dt, end_dt]
    if branch_id is not None:
        sql += " AND a.branch_id = %s"
        params.append(branch_id)

    appt_seen: set[int] = set()
    counts: dict[tuple[int, int], int] = defaultdict(int)
    revenues: dict[tuple[int, int], int] = defaultdict(int)
    meta: dict[tuple[int, int], tuple[str, str]] = {}

    with conn.cursor() as cur:
        cur.execute(sql, params)
        for appt_id, prac_id, prac_name, bid, b_name, unit_price in cur:
            key = (int(prac_id), int(bid))
            meta[key] = (prac_name, b_name)
            revenues[key] += int(unit_price)
            if int(appt_id) not in appt_seen:
                appt_seen.add(int(appt_id))
                counts[key] += 1

    ranked = sorted(
        meta.keys(),
        key=lambda k: (-revenues[k], -counts[k], k[0]),
    )[:limit]

    results: list[dict[str, Any]] = []
    last_score: tuple[int, int] | None = None
    rank_pos = 0
    for key in ranked:
        score = (revenues[key], counts[key])
        if score != last_score:
            rank_pos += 1
            last_score = score
        results.append(
            {
                "rank_position": rank_pos,
                "practitioner_id": key[0],
                "practitioner_name": meta[key][0],
                "branch_id": key[1],
                "branch_name": meta[key][1],
                "completed_count": counts[key],
                "completed_revenue": revenues[key],
            }
        )
    return results


def independent_repeat_rate(
    conn: psycopg.Connection, from_d: date, to_d: date, branch_id: int | None
) -> dict[str, Any]:
    start_dt, end_dt = vn_half_open_bounds(from_d, to_d)
    sql = """
        SELECT customer_id
        FROM public.appointments
        WHERE status = 'completed'
          AND start_time >= %s
          AND start_time < %s
    """
    params: list[Any] = [start_dt, end_dt]
    if branch_id is not None:
        sql += " AND branch_id = %s"
        params.append(branch_id)

    per_customer: dict[int, int] = defaultdict(int)
    with conn.cursor() as cur:
        cur.execute(sql, params)
        for (cid,) in cur:
            per_customer[int(cid)] += 1

    total_customers = len(per_customer)
    repeat_customers = sum(1 for cnt in per_customer.values() if cnt >= 2)
    if total_customers == 0:
        rate = Decimal("0.00")
    else:
        rate = (Decimal(repeat_customers) * Decimal("100") / Decimal(total_customers)).quantize(
            Decimal("0.01"), rounding=ROUND_HALF_UP
        )
    return {
        "total_customers": total_customers,
        "repeat_customers": repeat_customers,
        "repeat_rate_percent": rate,
    }


def sign_in(cfg):
    sb = create_client(cfg["SUPABASE_URL"], cfg["SUPABASE_ANON_KEY"])
    auth_res = sb.auth.sign_in_with_password(
        {"email": cfg["HQ_ADMIN_EMAIL"], "password": cfg["HQ_ADMIN_PASSWORD"]}
    )
    if not auth_res.session:
        raise RuntimeError("Failed to sign in as HQ Admin for KPI verification.")

    return sb, auth_res.user.id


def main() -> int:
    cfg = load_config()
    sb, _ = sign_in(cfg)
    with psycopg.connect(cfg["DATABASE_URL"], prepare_threshold=None) as conn:
        conn.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
        with conn.cursor() as cur:
            cur.execute("SELECT id, code, name FROM public.branches ORDER BY id;")
            branches = [(int(r[0]), r[1], r[2]) for r in cur.fetchall()]

        periods = [
            (date(2026, 1, 1), date(2026, 12, 31)),
            (date(2026, 7, 1), date(2026, 9, 30)),
            (date(2024, 1, 1), date(2024, 1, 31)),
            (date(2026, 6, 30), date(2026, 6, 30)),
            (date(2026, 7, 1), date(2026, 7, 1)),
            (date(2025, 12, 31), date(2026, 1, 2)),
            (date(2026, 12, 31), date(2027, 1, 1)),
        ]
        scenarios = [
            (f"{code} · {start} … {end}", start, end, bid)
            for bid, code, _ in [(None, "Toàn chuỗi", ""), *branches]
            for start, end in periods
        ]

        coverage = conn.execute("""
            SELECT count(*) FILTER (WHERE status='cancelled'),
                   count(*) FILTER (WHERE status IN ('booked','deposit_paid')),
                   count(*) FILTER (WHERE status='completed' AND services.n > 1),
                   count(*) FILTER (WHERE status='completed' AND services.changed),
                   (SELECT count(*) FROM public.payment_transactions
                     WHERE transaction_type='refund' AND transacted_at >= '2026-01-01 00:00+07'
                       AND transacted_at < '2027-01-01 00:00+07')
            FROM public.appointments a
            JOIN (SELECT appointment_id, count(*) n,
                         bool_or(unit_price_snapshot <> current_price) changed
                    FROM public.appointment_items i JOIN public.services s ON s.id=i.service_id
                   GROUP BY appointment_id) services ON services.appointment_id=a.id
            WHERE start_time >= '2026-01-01 00:00+07' AND start_time < '2027-01-01 00:00+07'
        """).fetchone()

        report_lines = [
            "# AuraClinic Phase 4A — Independent KPI Verification Report",
            "",
            f"Năm 2026 có {coverage[0]} lịch hủy, {coverage[1]} lịch đang mở, "
            f"{coverage[2]} lịch hoàn thành nhiều dịch vụ, {coverage[3]} lịch hoàn thành "
            f"có giá khác giá hiện tại và {coverage[4]} khoản hoàn tiền.",
            "",
            f"- **Thời điểm đối soát:** `{datetime.now(VN_TZ).strftime('%Y-%m-%d %H:%M:%S %z')}`",
            "- **Phương thức gọi RPC:** Supabase PostgREST RPC bằng JWT `hq_admin` thật (`rpc_net_revenue`, `rpc_top_practitioners`, `rpc_repeat_customer_rate`).",
            "- **Phương thức tính độc lập:** Python truy xuất dữ liệu gốc từ PostgreSQL và tính bằng `int` / `Decimal` (tuyệt đối không dùng `FLOAT`, không dùng chính RPC làm expected value).",
            "",
            "## 1. Đối chiếu KPI 1 — Thực thu ròng (`rpc_net_revenue`)",
            "",
            "| Phạm vi | Khoảng ngày (VN) | RPC Net Revenue (VNĐ) | Python Net Revenue (VNĐ) | Tổng thu | Tổng hoàn | Sai lệch | Trạng thái |",
            "|---|---|---:|---:|---:|---:|---:|---|",
        ]

        mismatches = int(len(branches) != 3 or not all(coverage))

        for label, d_from, d_to, bid in scenarios:
            rpc_row = sb.rpc(
                "rpc_net_revenue",
                {"p_from_date": d_from.isoformat(), "p_to_date": d_to.isoformat(), "p_branch_id": bid},
            ).execute().data[0]
            py_res = independent_net_revenue(conn, d_from, d_to, bid)
            diff = int(rpc_row["net_revenue"]) - py_res["net_revenue"]
            ok = (
                diff == 0
                and rpc_row["branch_id"] == bid
                and int(rpc_row["transaction_count"]) == py_res["transaction_count"]
                and (d_from.year != 2024 or py_res["transaction_count"] == 0)
                and int(rpc_row["total_collected"]) == py_res["total_collected"]
                and int(rpc_row["total_refund"]) == py_res["total_refund"]
                and int(rpc_row["total_deposit"]) == py_res["total_deposit"]
                and int(rpc_row["total_final_payment"]) == py_res["total_final_payment"]
            )
            if not ok:
                mismatches += 1
            report_lines.append(
                f"| {label} | `{d_from}`..`{d_to}` | {int(rpc_row['net_revenue']):,} | {py_res['net_revenue']:,} | "
                f"{py_res['total_collected']:,} | {py_res['total_refund']:,} | {diff} | **{'PASS' if ok else 'FAIL'}** |"
            )

        report_lines.extend([
            "",
            "## 2. Đối chiếu KPI 2 — Top chuyên viên (`rpc_top_practitioners`)",
            "",
            "| Phạm vi | Số dòng RPC | Số dòng khác Python | Trạng thái |",
            "|---|---:|---:|---|",
        ])

        for label, d_from, d_to, bid in scenarios:
            rpc_rows = sb.rpc(
                "rpc_top_practitioners",
                {"p_from_date": d_from.isoformat(), "p_to_date": d_to.isoformat(), "p_branch_id": bid, "p_limit": 100},
            ).execute().data
            py_rows = independent_top_practitioners(conn, d_from, d_to, bid, limit=100)
            diff = abs(len(rpc_rows) - len(py_rows)) + sum(r != p for r, p in zip(rpc_rows, py_rows))
            ok = diff == 0 and (d_from.year != 2024 or not py_rows)
            if not ok:
                mismatches += 1
            report_lines.append(
                f"| {label} | {len(rpc_rows)} | {diff} | **{'PASS' if ok else 'FAIL'}** |"
            )

        # Include actual Top 5 sample for chain-wide 2026
        top5 = sb.rpc(
            "rpc_top_practitioners",
            {"p_from_date": "2026-01-01", "p_to_date": "2026-12-31", "p_branch_id": None, "p_limit": 5},
        ).execute().data
        report_lines.extend([
            "",
            "### Top 5 chuyên viên toàn chuỗi năm 2026 (số liệu thật)",
            "",
            "| Hạng | Chuyên viên | Chi nhánh | Số ca hoàn thành | Doanh thu snapshot (VNĐ) |",
            "|---:|---|---|---:|---:|",
        ])
        for row in top5:
            report_lines.append(
                f"| {row['rank_position']} | {row['practitioner_name']} | {row['branch_name']} | "
                f"{int(row['completed_count']):,} | {int(row['completed_revenue']):,} |"
            )

        report_lines.extend([
            "",
            "## 3. Đối chiếu KPI 3 — Repeat Customer Rate (`rpc_repeat_customer_rate`)",
            "",
            "| Phạm vi | Tổng khách (`>=1` ca) | Khách quay lại (`>=2` ca) | RPC Rate (%) | Python Rate (%) | Sai lệch | Trạng thái |",
            "|---|---:|---:|---:|---:|---:|---|",
        ])

        for label, d_from, d_to, bid in scenarios:
            rpc_row = sb.rpc(
                "rpc_repeat_customer_rate",
                {"p_from_date": d_from.isoformat(), "p_to_date": d_to.isoformat(), "p_branch_id": bid},
            ).execute().data[0]
            py_res = independent_repeat_rate(conn, d_from, d_to, bid)
            rpc_rate = Decimal(str(rpc_row["repeat_rate_percent"]))
            diff = rpc_rate - py_res["repeat_rate_percent"]
            ok = (
                int(rpc_row["total_customers"]) == py_res["total_customers"]
                and rpc_row["branch_id"] == bid
                and (d_from.year != 2024 or py_res["total_customers"] == 0)
                and int(rpc_row["repeat_customers"]) == py_res["repeat_customers"]
                and diff == Decimal("0.00")
            )
            if not ok:
                mismatches += 1
            report_lines.append(
                f"| {label} | {py_res['total_customers']:,} | {py_res['repeat_customers']:,} | "
                f"{rpc_rate}% | {py_res['repeat_rate_percent']}% | {diff}% | **{'PASS' if ok else 'FAIL'}** |"
            )

    out_path = Path("docs/KPI_VERIFICATION.md")
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text("\n".join(report_lines) + "\n", encoding="utf-8")
    print(f"Wrote KPI verification report to {out_path} (mismatches={mismatches})")
    return 1 if mismatches > 0 else 0


if __name__ == "__main__":
    sys.exit(main())
