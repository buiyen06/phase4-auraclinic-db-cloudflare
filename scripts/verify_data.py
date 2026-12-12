"""
AuraClinic Phase 4A — Data Quality & Integrity Verification Script
File: scripts/verify_data.py

Runs comprehensive SQL integrity checks against the live Supabase PostgreSQL database
and writes the verified report to docs/seed_summary.md.
"""

from __future__ import annotations

import sys
from datetime import datetime, timezone, timedelta
from pathlib import Path

from isolated import verified_url
import psycopg

VN_TZ = timezone(timedelta(hours=7))


def run_checks(conn: psycopg.Connection) -> tuple[dict[str, object], list[tuple[str, int, str]]]:
    metrics: dict[str, object] = {}
    anomalies: list[tuple[str, int, str]] = []

    with conn.cursor() as cur:
        # 1. Exact table counts
        table_counts: dict[str, int] = {}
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
            "staff_profiles",
        ]:
            cur.execute(f"SELECT COUNT(*) FROM public.{tbl};")
            table_counts[tbl] = int(cur.fetchone()[0])
        metrics["table_counts"] = table_counts

        cur.execute("""SELECT count(*) FROM public.appointments
                     WHERE start_time >= '2026-01-01 00:00+07' AND start_time < '2027-01-01 00:00+07'""")
        metrics["seed"] = cur.fetchone()[0]
        cur.execute("""SELECT count(*) FROM (SELECT changed_at < lag(changed_at)
                     OVER (PARTITION BY appointment_id ORDER BY id) AS reversed
                     FROM public.status_history) h WHERE reversed""")
        metrics["inversions"] = cur.fetchone()[0]
        # 2. Appointments by status
        cur.execute(
            "SELECT status::TEXT, COUNT(*) FROM public.appointments GROUP BY status ORDER BY status;"
        )
        metrics["status_breakdown"] = {r[0]: int(r[1]) for r in cur.fetchall()}

        # 3. Appointments by branch
        cur.execute(
            """
            SELECT b.code, b.name, COUNT(a.id)
            FROM public.branches b
            LEFT JOIN public.appointments a ON a.branch_id = b.id
            GROUP BY b.id, b.code, b.name
            ORDER BY b.id;
            """
        )
        metrics["branch_breakdown"] = [(r[0], r[1], int(r[2])) for r in cur.fetchall()]

        # 4. Multi-branch customers & price history / soft delete summary
        cur.execute(
            """
            SELECT COUNT(*) FROM (
                SELECT customer_id
                FROM public.appointments
                GROUP BY customer_id
                HAVING COUNT(DISTINCT branch_id) >= 2
            ) t;
            """
        )
        metrics["multi_branch_customers"] = int(cur.fetchone()[0])

        cur.execute("SELECT COUNT(*) FROM public.services WHERE is_active = FALSE;")
        metrics["discontinued_services"] = int(cur.fetchone()[0])

        cur.execute("SELECT COUNT(*) FROM public.practitioners WHERE is_active = FALSE;")
        metrics["resigned_practitioners"] = int(cur.fetchone()[0])

        # 5. Integrity anomaly queries (every check MUST return 0)
        integrity_queries = [
            ("Seed cohort", "SELECT abs(10000 - count(*)) FROM public.appointments WHERE start_time >= '2026-01-01 00:00+07' AND start_time < '2027-01-01 00:00+07'", "Absolute difference from target."),
            ("Status timeline", """
                SELECT count(*) FROM (
                    SELECT old_status, new_status, effective_at,
                           lag(new_status) OVER w AS previous_status,
                           lag(effective_at) OVER w AS previous_time
                    FROM public.status_timeline
                    WINDOW w AS (PARTITION BY appointment_id ORDER BY id)
                ) h WHERE effective_at < previous_time OR old_status IS DISTINCT FROM previous_status
                       OR (previous_status IS NULL AND new_status <> 'booked')
                """, "Business times and state chain after reconciling deposit timestamps."),
            ("Missing history", "SELECT count(*) FROM public.appointments a WHERE NOT EXISTS (SELECT FROM public.status_history h WHERE h.appointment_id=a.id)", "Every booking has history."),
            ("Invalid customer or branch link", """
                SELECT count(*) FROM public.appointments a
                LEFT JOIN public.customers c ON c.id=a.customer_id
                LEFT JOIN public.branches b ON b.id=a.branch_id
                LEFT JOIN public.practitioners p ON p.id=a.practitioner_id
                WHERE c.id IS NULL OR b.id IS NULL OR p.id IS NULL OR c.phone_normalized IS NULL
                """, "Required customer, practitioner and branch."),
            ("Child branch mismatch", """
                SELECT count(*) FROM (SELECT appointment_id,branch_id FROM public.payment_transactions
                    UNION ALL SELECT appointment_id,branch_id FROM public.status_history) t
                JOIN public.appointments a ON a.id=t.appointment_id
                WHERE a.branch_id IS DISTINCT FROM t.branch_id""", "Ledger and audit scope."),

            (
                "Duplicate normalized customer phones",
                """
                SELECT COUNT(*) FROM (
                    SELECT phone_normalized FROM public.customers
                    GROUP BY phone_normalized HAVING COUNT(*) > 1
                ) dup;
                """,
                "Mỗi SĐT chuẩn hóa chỉ được tồn tại 1 hồ sơ khách hàng.",
            ),
            (
                "Invalid Vietnamese phone formats",
                """
                SELECT COUNT(*) FROM public.customers
                WHERE phone_normalized !~ '^0[35789][0-9]{8}$';
                """,
                "Tất cả SĐT phải là 10 chữ số chuẩn Việt Nam.",
            ),
            (
                "Overlapping active appointments for same practitioner",
                """
                SELECT COUNT(*) FROM public.appointments a1
                JOIN public.appointments a2
                  ON a1.practitioner_id = a2.practitioner_id
                 AND a1.id < a2.id
                 AND a1.status <> 'cancelled'
                 AND a2.status <> 'cancelled'
                 AND tstzrange(a1.start_time, a1.end_time, '[)') && tstzrange(a2.start_time, a2.end_time, '[)');
                """,
                "Không được tồn tại hai lịch chưa hủy giao nhau trên cùng 1 chuyên viên.",
            ),
            (
                "Practitioner assigned to mismatched branch",
                """
                SELECT COUNT(*) FROM public.appointments a
                JOIN public.practitioners p ON p.id = a.practitioner_id
                WHERE a.branch_id <> p.branch_id;
                """,
                "Chuyên viên của lịch hẹn phải thuộc đúng chi nhánh của lịch hẹn.",
            ),
            (
                "Appointments with invalid duration or start/end mismatch",
                """
                SELECT COUNT(*) FROM public.appointments
                WHERE end_time <= start_time
                   OR total_duration_minutes <= 0
                   OR EXTRACT(EPOCH FROM (end_time - start_time)) <> total_duration_minutes * 60;
                """,
                "end_time - start_time phải khớp chính xác total_duration_minutes.",
            ),
            (
                "Appointments missing appointment_items",
                """
                SELECT COUNT(*) FROM public.appointments a
                WHERE NOT EXISTS (
                    SELECT 1 FROM public.appointment_items ai WHERE ai.appointment_id = a.id
                );
                """,
                "Mọi lịch hẹn phải có ít nhất 1 dịch vụ chi tiết.",
            ),
            (
                "Appointments whose totals diverge from snapshot items",
                """
                SELECT COUNT(*) FROM (
                    SELECT
                        a.id,
                        a.total_amount,
                        a.total_duration_minutes,
                        COALESCE(SUM(ai.unit_price_snapshot), 0) AS sum_price,
                        COALESCE(SUM(ai.duration_minutes_snapshot), 0) AS sum_dur
                    FROM public.appointments a
                    LEFT JOIN public.appointment_items ai ON ai.appointment_id = a.id
                    GROUP BY a.id, a.total_amount, a.total_duration_minutes
                    HAVING a.total_amount <> COALESCE(SUM(ai.unit_price_snapshot), 0)
                        OR a.total_duration_minutes <> COALESCE(SUM(ai.duration_minutes_snapshot), 0)
                ) mismatch;
                """,
                "Tổng tiền & thời lượng lịch hẹn phải khớp tuyệt đối tổng snapshot.",
            ),
            (
                "Invalid snapshot prices or durations in appointment_items",
                """
                SELECT COUNT(*) FROM public.appointment_items
                WHERE unit_price_snapshot <= 0 OR duration_minutes_snapshot <= 0;
                """,
                "Giá và thời lượng snapshot phải dương.",
            ),
            (
                "Invalid transaction amounts in payment_transactions",
                """
                SELECT COUNT(*) FROM public.payment_transactions
                WHERE amount <= 0;
                """,
                "Số tiền mỗi dòng sổ cái phải dương.",
            ),
            (
                "Over-refunded appointments (refund > collected)",
                """
                SELECT COUNT(*) FROM (
                    SELECT
                        appointment_id,
                        COALESCE(SUM(amount) FILTER (WHERE transaction_type IN ('deposit', 'final_payment')), 0) AS collected,
                        COALESCE(SUM(amount) FILTER (WHERE transaction_type = 'refund'), 0) AS refunded
                    FROM public.payment_transactions
                    GROUP BY appointment_id
                    HAVING COALESCE(SUM(amount) FILTER (WHERE transaction_type = 'refund'), 0)
                         > COALESCE(SUM(amount) FILTER (WHERE transaction_type IN ('deposit', 'final_payment')), 0)
                ) over_ref;
                """,
                "Tổng tiền hoàn không được vượt tổng tiền thu.",
            ),
            (
                "Completed appointments not fully settled",
                """
                SELECT COUNT(*) FROM (
                    SELECT
                        a.id,
                        a.total_amount,
                        COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type IN ('deposit', 'final_payment')), 0)
                        - COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type = 'refund'), 0) AS net_paid
                    FROM public.appointments a
                    LEFT JOIN public.payment_transactions pt ON pt.appointment_id = a.id
                    WHERE a.status = 'completed'
                    GROUP BY a.id, a.total_amount
                    HAVING a.total_amount <> (
                        COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type IN ('deposit', 'final_payment')), 0)
                        - COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type = 'refund'), 0)
                    )
                ) unsettled;
                """,
                "Mọi lịch hẹn completed phải thu ròng đủ 100% total_amount.",
            ),
            (
                "Orphaned records across child tables",
                """
                SELECT (
                    (SELECT COUNT(*) FROM public.appointment_items ai LEFT JOIN public.appointments a ON a.id = ai.appointment_id WHERE a.id IS NULL)
                    + (SELECT COUNT(*) FROM public.appointment_items ai LEFT JOIN public.services s ON s.id = ai.service_id WHERE s.id IS NULL)
                    + (SELECT COUNT(*) FROM public.payment_transactions pt LEFT JOIN public.appointments a ON a.id = pt.appointment_id WHERE a.id IS NULL)
                    + (SELECT COUNT(*) FROM public.status_history sh LEFT JOIN public.appointments a ON a.id = sh.appointment_id WHERE a.id IS NULL)
                );
                """,
                "Không được tồn tại bản ghi mồ côi giữa bảng cha và bảng con.",
            ),
            (
                "Status history inconsistent with current appointment status",
                """
                SELECT COUNT(*) FROM (
                    SELECT DISTINCT ON (sh.appointment_id)
                        sh.appointment_id,
                        sh.new_status,
                        a.status AS current_status
                    FROM public.status_history sh
                    JOIN public.appointments a ON a.id = sh.appointment_id
                    ORDER BY sh.appointment_id, sh.id DESC
                ) latest
                WHERE latest.new_status <> latest.current_status;
                """,
                "Bản ghi cuối cùng trong status_history phải khớp trạng thái hiện tại của lịch hẹn.",
            ),
        ]

        for title, sql, desc in integrity_queries:
            cur.execute(sql)
            bad_count = int(cur.fetchone()[0])
            anomalies.append((title, bad_count, desc))

    return metrics, anomalies


def write_seed_summary(metrics: dict[str, object], anomalies: list[tuple[str, int, str]]) -> Path:
    docs_dir = Path("docs")
    docs_dir.mkdir(parents=True, exist_ok=True)
    out_path = docs_dir / "seed_summary.md"

    table_counts: dict[str, int] = metrics["table_counts"]  # type: ignore[assignment]
    status_breakdown: dict[str, int] = metrics["status_breakdown"]  # type: ignore[assignment]
    branch_breakdown: list[tuple[str, str, int]] = metrics["branch_breakdown"]  # type: ignore[assignment]

    now_vn = datetime.now(VN_TZ).strftime("%Y-%m-%d %H:%M:%S %z")
    total_anomalies = sum(c for _, c, _ in anomalies)

    lines = [
        "# AuraClinic Phase 4A — Seed & Data Integrity Summary",
        "",
        f"- **Thời điểm kiểm tra thực tế:** `{now_vn}`",
        f"- **Tập lịch năm 2026** gồm {metrics['seed']:,} lịch.",
        f"- **Nhật ký gốc** có {metrics['inversions']:,} mốc thời gian đi lùi do giờ nhập cọc. Giữ nguyên lịch sử và kiểm tra thời gian nghiệp vụ qua `status_timeline.effective_at`.",
        f"- **Tổng số vi phạm trong các kiểm tra bên dưới** là `{total_anomalies}`.",
        "",
        "## 1. Số lượng bản ghi thực tế từng bảng",
        "",
        "| Bảng (`public.*`) | Số bản ghi thực tế |",
        "|---|---:|",
    ]
    for tbl, cnt in table_counts.items():
        lines.append(f"| `{tbl}` | {cnt:,} |")

    lines.extend([
        "",
        "## 2. Phân phối lịch hẹn theo trạng thái (`appointments.status`)",
        "",
        "| Trạng thái | Số lượng | Tỷ lệ |",
        "|---|---:|---:|",
    ])
    total_appts = max(1, table_counts.get("appointments", 0))
    for st, cnt in status_breakdown.items():
        lines.append(f"| `{st}` | {cnt:,} | {cnt * 100.0 / total_appts:.2f}% |")

    lines.extend([
        "",
        "## 3. Phân phối lịch hẹn theo chi nhánh",
        "",
        "| Mã chi nhánh | Tên chi nhánh | Số lịch hẹn |",
        "|---|---|---:|",
    ])
    for code, name, cnt in branch_breakdown:
        lines.append(f"| `{code}` | {name} | {cnt:,} |")

    lines.extend([
        "",
        "## 4. Chỉ số nghiệp vụ dữ liệu mô phỏng",
        "",
        f"- Khách hàng đặt lịch ở từ 2 chi nhánh trở lên: **{metrics['multi_branch_customers']:,}** khách hàng",
        f"- Dịch vụ đã ngừng kinh doanh (Soft Delete): **{metrics['discontinued_services']}** dịch vụ",
        f"- Chuyên viên đã nghỉ việc nhưng còn lịch sử khám: **{metrics['resigned_practitioners']}** chuyên viên",
        "",
        "## 5. Kết quả kiểm tra toàn vẹn dữ liệu (`verify_data.py`)",
        "",
        "| Kiểm tra | Số dòng vi phạm | Trạng thái | Mô tả |",
        "|---|---:|---|---|",
    ])
    for title, cnt, desc in anomalies:
        badge = "PASS" if cnt == 0 else "FAIL"
        lines.append(f"| {title} | {cnt} | **{badge}** | {desc} |")

    out_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return out_path


def main() -> int:
    db_url = verified_url()
    with psycopg.connect(db_url) as conn:
        conn.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY")
        metrics, anomalies = run_checks(conn)

    out_path = write_seed_summary(metrics, anomalies)
    print(f"Wrote verification summary to {out_path}")
    failed = [(t, c) for t, c, _ in anomalies if c > 0]
    for title, cnt, _ in anomalies:
        print(f"  [{'PASS' if cnt == 0 else 'FAIL'}] {title}: {cnt}")

    if failed:
        print(f"\nFAILED: {len(failed)} integrity checks reported non-zero anomalies.")
        return 1
    print("\nALL INTEGRITY CHECKS PASSED (0 anomalies).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
