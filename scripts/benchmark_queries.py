"""
AuraClinic Phase 4A — EXPLAIN (ANALYZE, BUFFERS) Performance Benchmark
File: scripts/benchmark_queries.py

Measures real PostgreSQL execution plans on the 10,000-row dataset BEFORE and AFTER
adding reporting/composite/partial covering indexes:
- Never sets enable_seqscan = off.
- Never drops PK, UNIQUE, or Exclusion Constraints.
- Runs identical SQL queries & parameters across 5 iterations per phase.
- Saves verbatim plans to docs/explain_before.txt and docs/explain_after.txt.
"""

from __future__ import annotations

import os
import re
import statistics
import sys
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

from dotenv import load_dotenv
import psycopg

VN_TZ = timezone(timedelta(hours=7))

REPORTING_INDEX_NAMES = [
    "idx_pt_branch_transacted_inc",
    "idx_pt_transacted_inc",
    "idx_appointments_completed_branch_start_inc",
    "idx_appointments_completed_start_inc",
    "idx_appointments_branch_start",
]

CREATE_INDEX_STATEMENTS = [
    """
    CREATE INDEX IF NOT EXISTS idx_appointments_branch_start
        ON public.appointments (branch_id, start_time DESC);
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_pt_branch_transacted_inc
        ON public.payment_transactions (branch_id, transacted_at)
        INCLUDE (transaction_type, amount);
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_pt_transacted_inc
        ON public.payment_transactions (transacted_at)
        INCLUDE (transaction_type, amount);
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_appointments_completed_branch_start_inc
        ON public.appointments (branch_id, start_time)
        INCLUDE (practitioner_id, customer_id, total_amount)
        WHERE status = 'completed';
    """,
    """
    CREATE INDEX IF NOT EXISTS idx_appointments_completed_start_inc
        ON public.appointments (start_time)
        INCLUDE (branch_id, practitioner_id, customer_id, total_amount)
        WHERE status = 'completed';
    """,
]


def get_db_url() -> str:
    load_dotenv()
    db_url = os.getenv("DATABASE_URL", "").strip()
    if not db_url:
        raise RuntimeError("DATABASE_URL is missing in .env.")
    return db_url


def extract_timing(plan_lines: list[str]) -> tuple[float | None, float | None]:
    planning_ms = None
    execution_ms = None
    for line in plan_lines:
        m_plan = re.search(r"Planning Time:\s*([0-9.]+)\s*ms", line)
        if m_plan:
            planning_ms = float(m_plan.group(1))
        m_exec = re.search(r"Execution Time:\s*([0-9.]+)\s*ms", line)
        if m_exec:
            execution_ms = float(m_exec.group(1))
    return planning_ms, execution_ms


def run_benchmark_suite(
    conn: psycopg.Connection, q1_branch_id: int, phase_title: str
) -> tuple[str, dict[str, dict[str, object]]]:
    # Exact SQL statements equivalent to the 3 Reporting RPCs for branch Q1 (half-open Q3/2026)
    queries = [
        (
            "KPI 1: Net Revenue (Branch Q1, 2026-07-01 .. 2026-09-30 Asia/Ho_Chi_Minh)",
            f"""
            EXPLAIN (ANALYZE, BUFFERS)
            SELECT
                {q1_branch_id}::BIGINT AS branch_id,
                COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type = 'deposit'), 0)::BIGINT AS total_deposit,
                COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type = 'final_payment'), 0)::BIGINT AS total_final_payment,
                COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type IN ('deposit', 'final_payment')), 0)::BIGINT AS total_collected,
                COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type = 'refund'), 0)::BIGINT AS total_refund,
                (
                    COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type IN ('deposit', 'final_payment')), 0)
                    - COALESCE(SUM(pt.amount) FILTER (WHERE pt.transaction_type = 'refund'), 0)
                )::BIGINT AS net_revenue,
                COUNT(*)::BIGINT AS transaction_count
            FROM public.payment_transactions pt
            WHERE pt.branch_id = {q1_branch_id}
              AND pt.transacted_at >= ('2026-07-01'::TIMESTAMP AT TIME ZONE 'Asia/Ho_Chi_Minh')
              AND pt.transacted_at <  ('2026-10-01'::TIMESTAMP AT TIME ZONE 'Asia/Ho_Chi_Minh');
            """,
        ),
        (
            "KPI 2: Top Practitioners (Branch Q1, 2026-07-01 .. 2026-09-30 Asia/Ho_Chi_Minh)",
            f"""
            EXPLAIN (ANALYZE, BUFFERS)
            WITH agg AS (
                SELECT
                    a.practitioner_id,
                    a.branch_id,
                    COUNT(*)::BIGINT AS completed_count,
                    COALESCE(SUM(a.total_amount), 0)::BIGINT AS completed_revenue
                FROM public.appointments a
                WHERE a.status = 'completed'
                  AND a.branch_id = {q1_branch_id}
                  AND a.start_time >= ('2026-07-01'::TIMESTAMP AT TIME ZONE 'Asia/Ho_Chi_Minh')
                  AND a.start_time <  ('2026-10-01'::TIMESTAMP AT TIME ZONE 'Asia/Ho_Chi_Minh')
                GROUP BY a.practitioner_id, a.branch_id
            )
            SELECT
                DENSE_RANK() OVER (
                    ORDER BY agg.completed_revenue DESC, agg.completed_count DESC, agg.practitioner_id ASC
                )::BIGINT AS rank_position,
                agg.practitioner_id,
                p.full_name,
                agg.branch_id,
                b.name,
                agg.completed_count,
                agg.completed_revenue
            FROM agg
            JOIN public.practitioners p ON p.id = agg.practitioner_id
            JOIN public.branches b      ON b.id = agg.branch_id
            ORDER BY agg.completed_revenue DESC, agg.completed_count DESC, agg.practitioner_id ASC
            LIMIT 10;
            """,
        ),
        (
            "KPI 3: Repeat Customer Rate (Branch Q1, 2026-07-01 .. 2026-09-30 Asia/Ho_Chi_Minh)",
            f"""
            EXPLAIN (ANALYZE, BUFFERS)
            WITH per_customer AS (
                SELECT
                    a.customer_id,
                    COUNT(*)::BIGINT AS completed_cnt
                FROM public.appointments a
                WHERE a.status = 'completed'
                  AND a.branch_id = {q1_branch_id}
                  AND a.start_time >= ('2026-07-01'::TIMESTAMP AT TIME ZONE 'Asia/Ho_Chi_Minh')
                  AND a.start_time <  ('2026-10-01'::TIMESTAMP AT TIME ZONE 'Asia/Ho_Chi_Minh')
                GROUP BY a.customer_id
            )
            SELECT
                {q1_branch_id}::BIGINT AS branch_id,
                COUNT(*)::BIGINT AS total_customers,
                COUNT(*) FILTER (WHERE per_customer.completed_cnt >= 2)::BIGINT AS repeat_customers,
                CASE
                    WHEN COUNT(*) = 0 THEN 0.00::NUMERIC(5,2)
                    ELSE ROUND((COUNT(*) FILTER (WHERE per_customer.completed_cnt >= 2))::NUMERIC * 100.0 / COUNT(*)::NUMERIC, 2)::NUMERIC(5,2)
                END AS repeat_rate_percent
            FROM per_customer;
            """,
        ),
    ]

    output_blocks = [
        f"================================================================================",
        f"AURACLINIC PHASE 4A — {phase_title}",
        f"Timestamp (VN): {datetime.now(VN_TZ).strftime('%Y-%m-%d %H:%M:%S %z')}",
        f"================================================================================",
        "",
    ]

    summary: dict[str, dict[str, object]] = {}

    with conn.cursor() as cur:
        cur.execute(
            """
            SELECT tablename, indexname, indexdef
            FROM pg_indexes
            WHERE schemaname = 'public'
              AND tablename IN ('appointments', 'payment_transactions')
            ORDER BY tablename, indexname;
            """
        )
        output_blocks.append("--- Active Indexes on appointments & payment_transactions ---")
        for tbl, idx_name, idx_def in cur.fetchall():
            output_blocks.append(f"  {tbl}.{idx_name}: {idx_def}")
        output_blocks.append("")

        for title, sql in queries:
            exec_times: list[float] = []
            plan_times: list[float] = []
            client_rtts: list[float] = []
            last_plan_lines: list[str] = []

            for run_idx in range(5):
                t0 = time.perf_counter()
                cur.execute(sql)
                lines = [r[0] for r in cur.fetchall()]
                rtt_ms = (time.perf_counter() - t0) * 1000.0
                client_rtts.append(rtt_ms)
                p_ms, e_ms = extract_timing(lines)
                if p_ms is not None:
                    plan_times.append(p_ms)
                if e_ms is not None:
                    exec_times.append(e_ms)
                last_plan_lines = lines

            summary[title] = {
                "exec_runs_ms": exec_times,
                "exec_median_ms": round(statistics.median(exec_times), 3) if exec_times else None,
                "exec_min_ms": round(min(exec_times), 3) if exec_times else None,
                "plan_median_ms": round(statistics.median(plan_times), 3) if plan_times else None,
                "client_rtt_median_ms": round(statistics.median(client_rtts), 2),
            }

            output_blocks.append(f"### {title}")
            output_blocks.append(
                f"5-Run PostgreSQL Execution Time (ms): {exec_times} | Median={summary[title]['exec_median_ms']} ms | "
                f"Client+Network RTT Median={summary[title]['client_rtt_median_ms']} ms"
            )
            output_blocks.append("")
            output_blocks.extend(last_plan_lines)
            output_blocks.append("")

    return "\n".join(output_blocks) + "\n", summary


def main() -> int:
    db_url = get_db_url()
    docs_dir = Path("docs")
    docs_dir.mkdir(parents=True, exist_ok=True)

    with psycopg.connect(db_url, autocommit=True) as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT COUNT(*) FROM public.appointments;")
            appt_count = int(cur.fetchone()[0])
            if appt_count < 10000:
                print(f"[ABORT] Expected >= 10,000 appointments before benchmarking, found {appt_count}.")
                return 1

            cur.execute("SELECT id FROM public.branches WHERE code = 'Q1_HCM';")
            q1_id = int(cur.fetchone()[0])

            # Step 1: Temporarily drop ONLY the 5 reporting/partial optimization indexes
            # (NEVER drop PK, UNIQUE, or excl_appointments_no_overlap)
            print("Dropping reporting optimization indexes to measure baseline (BEFORE)...")
            for idx_name in REPORTING_INDEX_NAMES:
                cur.execute(f"DROP INDEX IF EXISTS public.{idx_name};")
            cur.execute("VACUUM ANALYZE public.payment_transactions;")
            cur.execute("VACUUM ANALYZE public.appointments;")

        before_txt, before_summary = run_benchmark_suite(conn, q1_id, "EXPLAIN BEFORE OPTIMIZATION (NO REPORTING INDEXES)")
        (docs_dir / "explain_before.txt").write_text(before_txt, encoding="utf-8")
        print("Saved docs/explain_before.txt")

        # Step 2: Re-create all reporting covering & partial indexes cleanly
        print("Creating covering & partial reporting indexes (AFTER)...")
        with conn.cursor() as cur:
            for stmt in CREATE_INDEX_STATEMENTS:
                cur.execute(stmt)
            cur.execute("VACUUM ANALYZE public.payment_transactions;")
            cur.execute("VACUUM ANALYZE public.appointments;")

        after_txt, after_summary = run_benchmark_suite(conn, q1_id, "EXPLAIN AFTER OPTIMIZATION (WITH COVERING & PARTIAL INDEXES)")
        (docs_dir / "explain_after.txt").write_text(after_txt, encoding="utf-8")
        print("Saved docs/explain_after.txt")

    print("\n--- BENCHMARK COMPARISON SUMMARY ---")
    all_under_25 = True
    for title in before_summary:
        b_med = before_summary[title]["exec_median_ms"]
        a_med = after_summary[title]["exec_median_ms"]
        if a_med is None or float(a_med) >= 25.0:
            all_under_25 = False
        print(f"  {title}\n    BEFORE Median: {b_med} ms  -->  AFTER Median: {a_med} ms")

    return 0 if all_under_25 else 1


if __name__ == "__main__":
    sys.exit(main())
