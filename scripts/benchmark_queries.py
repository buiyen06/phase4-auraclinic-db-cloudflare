"""Phase 4A: isolated before/after plans plus live authenticated RPC plans.

The two unlogged tables exist only inside a rolled-back transaction.
They use shared buffers, unlike session-local temporary tables.
"""

from __future__ import annotations

import json
import re
import statistics
import sys
from datetime import datetime
from pathlib import Path

import psycopg
from verify_kpis import VN_TZ, load_config, sign_in

CREATE_INDEX_STATEMENTS = [
    """
    CREATE INDEX idx_appointments_branch_start
        ON phase4a_bench.appointments (branch_id, start_time DESC);
    """,
    """
    CREATE INDEX idx_pt_branch_transacted_inc
        ON phase4a_bench.payment_transactions (branch_id, transacted_at)
        INCLUDE (transaction_type, amount);
    """,
    """
    CREATE INDEX idx_pt_transacted_inc
        ON phase4a_bench.payment_transactions (transacted_at)
        INCLUDE (branch_id, transaction_type, amount);
    """,
    """
    CREATE INDEX idx_appointments_completed_branch_start_inc
        ON phase4a_bench.appointments (branch_id, start_time)
        INCLUDE (practitioner_id, customer_id, total_amount)
        WHERE status = 'completed';
    """,
    """
    CREATE INDEX idx_appointments_completed_start_inc
        ON phase4a_bench.appointments (start_time)
        INCLUDE (branch_id, practitioner_id, customer_id, total_amount)
        WHERE status = 'completed';
    """,
]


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


def report_queries(q1_branch_id: int):
    # Exact SQL statements equivalent to the 3 Reporting RPCs for branch Q1 (half-open Q3/2026)
    return [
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
                    ORDER BY agg.completed_revenue DESC, agg.completed_count DESC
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


def measure(conn, queries, output, expected=None):
    answers, medians = [], []
    for title, statement in queries:
        output.extend(["", f"### {title}", statement.strip(), ""])
        # One warm-up to verify identical output before timing.
        result = conn.execute(statement.replace("EXPLAIN (ANALYZE, BUFFERS)", "")).fetchall()
        if expected is not None and expected[len(answers)] != result:
            raise ValueError(f"Different results for {title}")
        answers.append(result)
        times = []
        for run in range(1, 6):
            lines = [r[0] for r in conn.execute(statement)]
            planning, execution = extract_timing(lines)
            if planning is None or execution is None:
                raise ValueError("Missing PostgreSQL timing")
            times.append(execution)
            output.extend([f"Run {run}", *lines, ""])
        medians.append(statistics.median(times))
        summary = f"{title} | Median: {medians[-1]} ms | Runs: {times}"
        output.append(summary)
        print(summary)
    return answers, medians


def copy_frozen(conn, table):
    # A new CTAS heap lacks visibility-map bits until vacuum. COPY FREEZE builds
    # an all-visible copy safely without VACUUM or committing the transaction.
    with conn.cursor() as cur:
        cur.execute(f"CREATE UNLOGGED TABLE phase4a_bench.{table} (LIKE public.{table})")
        with cur.copy(f"COPY pg_temp.{table} TO STDOUT (FORMAT BINARY)") as reader:
            data = b"".join(reader)
        with cur.copy(f"COPY phase4a_bench.{table} FROM STDIN (FORMAT BINARY, FREEZE)") as writer:
            writer.write(data)


def main():
    config = load_config()
    _, user_id = sign_in(config)
    before, after = [], []
    with psycopg.connect(config["DATABASE_URL"], prepare_threshold=None) as conn, conn.transaction(force_rollback=True):
        conn.execute("SET LOCAL statement_timeout = '20s'")
        branch = int(conn.execute("SELECT id FROM public.branches WHERE code='Q1_HCM'").fetchone()[0])
        conn.execute("CREATE SCHEMA phase4a_bench")
        conn.execute("""
            CREATE TEMP TABLE appointments AS
            SELECT * FROM public.appointments WHERE notes='Seeded appointment' ORDER BY id
        """)
        conn.execute("""
            CREATE TEMP TABLE payment_transactions AS
            SELECT t.* FROM public.payment_transactions t
            JOIN pg_temp.appointments a ON a.id=t.appointment_id ORDER BY t.id
        """)
        counts = []
        for table in ("appointments", "payment_transactions"):
            copy_frozen(conn, table)
            conn.execute(f"ANALYZE phase4a_bench.{table}")
            counts.append(conn.execute(f"SELECT count(*) FROM phase4a_bench.{table}").fetchone()[0])
        if counts[0] != 10000:
            raise ValueError(f"Expected 10000 seed appointments, found {counts[0]}")
        header = [
            f"Supabase AuraClinic | {datetime.now(VN_TZ).isoformat()}",
            f"Isolated unlogged copies | appointments={counts[0]}, payments={counts[1]}",
            "Shared buffers | COPY FREEZE | same data and statistics | warm-up + 5 timed runs",
        ]
        queries = report_queries(branch)
        isolated = [(t, s.replace("public.appointments", "phase4a_bench.appointments")
                         .replace("public.payment_transactions", "phase4a_bench.payment_transactions"))
                    for t, s in queries]
        before.extend([*header, "BEFORE | no indexes on either copy"])
        answers, _ = measure(conn, isolated, before)
        after.extend([*header, "AFTER | reporting indexes on both copies"])
        for ddl in CREATE_INDEX_STATEMENTS:
            conn.execute(ddl)
            after.append(ddl.strip())
        _, times = measure(conn, isolated, after, answers)
        after.append("Verified identical result sets before and after.")
        live_count = conn.execute("SELECT count(*) FROM public.appointments").fetchone()[0]
        after.append(f"Public SQL | appointments={live_count} | actual indexes")
        live_answers, live_times = measure(conn, queries, after)
        # PostgreSQL EXPLAIN requires a SQL session. Use the signed-in HQ subject.
        # verify_kpis.py separately tests PostgREST with the actual bearer token.
        conn.execute("SET LOCAL ROLE authenticated")
        conn.execute("SELECT set_config('request.jwt.claims', %s, true)",
                     (json.dumps({"sub": str(user_id), "role": "authenticated"}),))
        after.append("Public RPC | authenticated role, HQ subject | Q1, Q3/2026")
        calls = [
            (name, f"EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM public.{name}('2026-07-01','2026-09-30',{branch})")
            for name in ("rpc_net_revenue", "rpc_top_practitioners", "rpc_repeat_customer_rate")
        ]
        _, rpc_times = measure(conn, calls, after, live_answers)
        after.append("Verified identical live SQL and RPC result sets.")
    for phase, output in (("before", before), ("after", after)):
        path = Path("docs") / f"explain_{phase}.txt"
        path.write_text("\n".join(output) + "\n", encoding="utf-8")
        print(f"Saved {path}")
    return int(max(times + live_times + rpc_times) >= 25)


if __name__ == "__main__":
    sys.exit(main())
