"""
AuraClinic Phase 4A — Real Supabase PostgreSQL Integration Test Suite
File: scripts/test_db_integrity.py

Mandatory 5 scenarios (NO mocking, NO skipping, NO assert True placeholders):
1. Concurrency / Overlap Exclusion Constraint (5 simultaneous threads via ThreadPoolExecutor + Barrier)
2. Historical Price & Duration Snapshot + Soft Delete & Physical DELETE protection
3. Anti-Delete / Anti-Update / Anti-Truncate Triggers on Append-Only Ledgers + Over-refund/Concurrency guard
4. Multi-Branch RLS Isolation with real Supabase Auth JWTs (branch_manager Q1, hq_admin, anon)
5. RPC Reporting Accuracy (Net Revenue, Top Practitioners, Repeat Rate, 00:00 Asia/Ho_Chi_Minh boundary)

Tests 1-3 and 6 replay the actual migrations in an isolated schema on the same Supabase
database. Tests 4-5 use public tables, Supabase Auth and the live PostgREST API.
"""

from __future__ import annotations

import base64
import json
from contextlib import contextmanager
import os
import threading
import time as py_time
from concurrent.futures import ThreadPoolExecutor
from datetime import date, datetime, time, timedelta, timezone
from decimal import Decimal, ROUND_HALF_UP
from typing import Any

from dotenv import load_dotenv
import psycopg
from psycopg import errors as pg_errors, sql
from psycopg.conninfo import conninfo_to_dict
from postgrest.exceptions import APIError
import pytest
from supabase import Client, create_client

load_dotenv()

VN_TZ = timezone(timedelta(hours=7))


def _require_env(name: str) -> str:
    val = os.getenv(name, "").strip()
    if not val:
        pytest.fail(f"Missing required environment variable: {name}")
    return val


@pytest.fixture(scope="session")
def db_url() -> str:
    ref = _require_env("AURACLINIC_PROJECT_REF")
    url = _require_env("DATABASE_URL")
    cfg = conninfo_to_dict(url)
    if (ref != "pfxnkgtchtnglqborrzx"
            or _require_env("SUPABASE_URL").rstrip("/") != f"https://{ref}.supabase.co"
            or not (cfg.get("host") == f"db.{ref}.supabase.co"
                    or (cfg.get("host", "").endswith(".pooler.supabase.com")
                        and cfg.get("user") == f"postgres.{ref}"))):
        pytest.fail("Project mismatch. Aborting AuraClinic integration tests.")
    return url


@pytest.fixture(scope="session")
def supabase_cfg() -> dict[str, str]:
    return {
        "url": _require_env("SUPABASE_URL"),
        "anon_key": _require_env("SUPABASE_ANON_KEY"),
        "bm_email": _require_env("BRANCH_MANAGER_EMAIL"),
        "bm_password": _require_env("BRANCH_MANAGER_PASSWORD"),
        "hq_email": _require_env("HQ_ADMIN_EMAIL"),
        "hq_password": _require_env("HQ_ADMIN_PASSWORD"),
    }


def _new_anon_client(cfg: dict[str, str]) -> Client:
    return create_client(cfg["url"], cfg["anon_key"])


def _new_authed_client(cfg: dict[str, str], email: str, password: str) -> Client:
    client = create_client(cfg["url"], cfg["anon_key"])
    res = client.auth.sign_in_with_password({"email": email, "password": password})
    assert res.session is not None and res.session.access_token, "Sandbox login failed"
    return client


@pytest.fixture(scope="module")
def sandbox(db_url):
    from isolated import isolated_schema

    with isolated_schema() as schema:
        if schema in ("public", "private", "auth"):
            pytest.fail("Unsafe integration schema")

        @contextmanager
        def connect():
            with psycopg.connect(db_url, prepare_threshold=None) as conn:
                conn.execute(sql.SQL("SET LOCAL search_path TO {}, pg_temp").format(sql.Identifier(schema)))
                assert conn.execute("SELECT current_schema()").fetchone()[0] == schema
                conn.execute("SET LOCAL statement_timeout = '20s'")
                yield conn

        yield connect


def _verified_claims(client):
    # Verify this exact token with Supabase Auth before using its claims in SQL.
    token = client.auth.get_session().access_token
    user = client.auth.get_user(token).user
    payload = token.split(".")[1]
    claims = json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))
    assert claims["sub"] == user.id and claims["role"] == "authenticated"
    return json.dumps(claims)


def _as_staff(conn, claims):
    conn.execute("SET LOCAL ROLE authenticated")
    conn.execute("SELECT set_config('request.jwt.claims', %s, true)", (claims,))
    assert conn.execute("SELECT auth.uid() IS NOT NULL").fetchone()[0]


def _future_day(conn, days):
    return conn.execute("SELECT (now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date").fetchone()[0] + timedelta(days=days)


# ============================================================================
# TEST 1 — CONCURRENCY / OVERLAP EXCLUSION CONSTRAINT (SQLSTATE 23P01)
# ============================================================================
def test_01_concurrency_overlap_exclusion_and_cancellation_release(sandbox) -> None:
    with sandbox() as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT p.id, p.branch_id
                FROM practitioners p
                JOIN branches b ON b.id = p.branch_id
                WHERE b.code = 'Q1_HCM' AND p.is_active = TRUE
                ORDER BY p.id
                LIMIT 2;
                """
            )
            pracs = cur.fetchall()
            assert len(pracs) == 2
            prac1_id, q1_branch_id = int(pracs[0][0]), int(pracs[0][1])
            prac2_id = int(pracs[1][0])

            # Pick a 60-minute active service
            cur.execute(
                """
                SELECT id FROM services
                WHERE is_active = TRUE AND deleted_at IS NULL AND current_duration_minutes = 60
                ORDER BY id LIMIT 1;
                """
            )
            row = cur.fetchone()
            assert row is not None
            svc_60_id = int(row[0])

        test_day = _future_day(conn, 90)

    slot_14_00 = datetime.combine(test_day, time(14, 0), tzinfo=VN_TZ)
    slot_14_30 = datetime.combine(test_day, time(14, 30), tzinfo=VN_TZ)

    # 5 overlapping concurrent requests on prac1: three at 14:00-15:00, two at 14:30-15:30
    request_specs = [
        (slot_14_00, "0901110001", "Khách Test Overlap 1"),
        (slot_14_30, "0901110002", "Khách Test Overlap 2"),
        (slot_14_00, "0901110003", "Khách Test Overlap 3"),
        (slot_14_30, "0901110004", "Khách Test Overlap 4"),
        (slot_14_00, "0901110005", "Khách Test Overlap 5"),
    ]

    barrier = threading.Barrier(len(request_specs))

    def attempt_booking(spec: tuple[datetime, str, str]) -> dict[str, Any]:
        start_ts, phone, cust_name = spec
        # Each thread opens an independent PostgreSQL connection & transaction
        with sandbox() as t_conn:
            barrier.wait(timeout=15)
            try:
                with t_conn.cursor() as t_cur:
                    t_cur.execute(
                        """
                        SELECT appointment_id, booking_code, start_time, end_time
                        FROM create_public_booking(
                            %s::BIGINT, %s::BIGINT, %s::TEXT, %s::TEXT, NULL, %s::TIMESTAMPTZ, %s::BIGINT[], 'Concurrency Test'
                        );
                        """,
                        (q1_branch_id, prac1_id, cust_name, phone, start_ts, [svc_60_id]),
                    )
                    res = t_cur.fetchone()
                t_conn.commit()
                return {"ok": True, "appointment_id": int(res[0]), "start_time": res[2]}
            except pg_errors.ExclusionViolation as exc:
                t_conn.rollback()
                return {
                    "ok": False,
                    "sqlstate": exc.sqlstate,
                    "constraint": exc.diag.constraint_name,
                    "msg": str(exc),
                }

    with ThreadPoolExecutor(max_workers=5) as pool:
        results = list(pool.map(attempt_booking, request_specs))

    successes = [r for r in results if r["ok"]]
    conflicts = [r for r in results if not r["ok"]]

    assert len(successes) == 1, f"Expected exactly 1 success, got {results}"
    assert len(conflicts) == 4, f"Expected exactly 4 exclusion conflicts, got {results}"
    for c in conflicts:
        assert c["sqlstate"] == "23P01", f"Expected SQLSTATE 23P01, got {c}"
        assert c["constraint"] == "excl_appointments_no_overlap", f"Unexpected constraint: {c}"

    winner_id = successes[0]["appointment_id"]
    winner_start = successes[0]["start_time"]

    with sandbox() as conn:
        with conn.cursor() as cur:
            # Adjacent slot 15:00-16:00 (when winner is 14:00-15:00) or 15:30-16:30 must SUCCEED
            adj_start = winner_start + timedelta(minutes=60)
            cur.execute(
                """
                SELECT appointment_id FROM create_public_booking(
                    %s::BIGINT, %s::BIGINT, 'Khách Liền Kề', '0901110006', NULL, %s::TIMESTAMPTZ, %s::BIGINT[], 'Adjacent slot'
                );
                """,
                (q1_branch_id, prac1_id, adj_start, [svc_60_id]),
            )
            adj_id = int(cur.fetchone()[0])

            # Different practitioner at the EXACT SAME time must SUCCEED
            cur.execute(
                """
                SELECT appointment_id FROM create_public_booking(
                    %s::BIGINT, %s::BIGINT, 'Khách Chuyên Viên 2', '0901110007', NULL, %s::TIMESTAMPTZ, %s::BIGINT[], 'Other practitioner'
                );
                """,
                (q1_branch_id, prac2_id, winner_start, [svc_60_id]),
            )
            other_prac_appt_id = int(cur.fetchone()[0])

            # Cancel the winning appointment -> frees the time slot in GiST index
            cur.execute(
                """
                UPDATE appointments
                SET status = 'cancelled', cancelled_reason = 'Concurrency test cleanup'
                WHERE id = %s;
                """,
                (winner_id,),
            )

            # Re-booking the exact same slot on prac1 must now SUCCEED
            cur.execute(
                """
                SELECT appointment_id FROM create_public_booking(
                    %s::BIGINT, %s::BIGINT, 'Khách Đặt Lại Sau Hủy', '0901110008', NULL, %s::TIMESTAMPTZ, %s::BIGINT[], 'Rebook after cancel'
                );
                """,
                (q1_branch_id, prac1_id, winner_start, [svc_60_id]),
            )
            rebooked_id = int(cur.fetchone()[0])

            # Cancel test helper bookings so reruns remain clean
            cur.execute(
                """
                UPDATE appointments
                SET status = 'cancelled', cancelled_reason = 'Test fixture release'
                WHERE id = ANY(%s) AND status <> 'cancelled';
                """,
                ([adj_id, other_prac_appt_id, rebooked_id],),
            )
        conn.commit()


# ============================================================================
# TEST 2 — HISTORICAL PRICE & DURATION SNAPSHOT + SOFT DELETE & DELETE GUARD
# ============================================================================
def test_02_historical_snapshot_and_soft_delete(sandbox, supabase_cfg: dict[str, str]) -> None:
    run_tag = int(py_time.time() * 1000)
    svc_code = f"SVC-SNAP-{run_tag}"

    with sandbox() as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT p.id, p.branch_id
                FROM practitioners p
                JOIN branches b ON b.id = p.branch_id
                WHERE b.code = 'Q1_HCM' AND p.is_active = TRUE
                ORDER BY p.id LIMIT 1;
                """
            )
            prac_id, branch_id = [int(x) for x in cur.fetchone()]

            # 1. Create dedicated test service: 450,000 VND / 60 minutes
            cur.execute(
                """
                INSERT INTO services (code, name, current_price, current_duration_minutes)
                VALUES (%s, %s, 450000, 60)
                RETURNING id;
                """,
                (svc_code, f"Dịch vụ Snapshot Test {run_tag}"),
            )
            svc_id = int(cur.fetchone()[0])

        test_day = _future_day(conn, 91)
        slot1 = datetime.combine(test_day, time(9, 0), tzinfo=VN_TZ)
        slot2 = datetime.combine(test_day, time(11, 0), tzinfo=VN_TZ)

        with conn.cursor() as cur:
            # 2. Book appointment #1 at 450,000 VND / 60 mins & pay in full + complete
            cur.execute(
                """
                SELECT appointment_id, total_amount, total_duration_minutes, end_time
                FROM create_public_booking(
                    %s::BIGINT, %s::BIGINT, 'Khách Snapshot 1', '0902220001', NULL, %s::TIMESTAMPTZ, %s::BIGINT[], 'Snapshot before change'
                );
                """,
                (branch_id, prac_id, slot1, [svc_id]),
            )
            appt1_id, amt1, dur1, end1 = cur.fetchone()
            assert int(amt1) == 450000
            assert int(dur1) == 60

            # Keep the snapshot test on the same Vietnamese reporting day.
            cur.execute(
                """INSERT INTO payment_transactions
                   (appointment_id,branch_id,transaction_type,amount,transacted_at)
                   VALUES (%s,%s,'deposit',150000,%s)""",
                (appt1_id, branch_id, slot1),
            )
            cur.execute("UPDATE appointments SET status='deposit_paid' WHERE id=%s", (appt1_id,))
            cur.execute(
                """INSERT INTO payment_transactions
                   (appointment_id,branch_id,transaction_type,amount,transacted_at)
                   VALUES (%s,%s,'final_payment',300000,%s)""",
                (appt1_id, branch_id, slot1 + timedelta(minutes=65)),
            )
            cur.execute(
                "UPDATE appointments SET status = 'completed', completed_at = %s WHERE id = %s;",
                (slot1 + timedelta(minutes=65), appt1_id),
            )
        conn.commit()

    # Check historical revenue via HQ Admin RPC BEFORE catalog price hike
    hq_client = _new_authed_client(supabase_cfg, supabase_cfg["hq_email"], supabase_cfg["hq_password"])
    claims = _verified_claims(hq_client)

    def reports():
        with sandbox() as conn:
            _as_staff(conn, claims)
            params = (test_day, test_day, branch_id)
            net = conn.execute("SELECT net_revenue FROM rpc_net_revenue(%s,%s,%s)", params).fetchone()
            top = conn.execute(
                "SELECT completed_revenue FROM rpc_top_practitioners(%s,%s,%s,5) WHERE practitioner_id=%s",
                (*params, prac_id),
            ).fetchone()
            return net[0], top[0]

    before = reports()

    with sandbox() as conn:
        with conn.cursor() as cur:
            # 3. Raise catalog price to 600,000 VND and duration to 90 minutes
            cur.execute(
                """
                UPDATE services
                SET current_price = 600000, current_duration_minutes = 90
                WHERE id = %s;
                """,
                (svc_id,),
            )

            # Verify appointment #1 & item snapshot remain untouched at 450,000 / 60 mins
            cur.execute(
                "SELECT total_amount, total_duration_minutes, end_time FROM appointments WHERE id = %s;",
                (appt1_id,),
            )
            old_total, old_dur, old_end = cur.fetchone()
            assert int(old_total) == 450000
            assert int(old_dur) == 60
            assert old_end == end1

            cur.execute(
                """
                SELECT unit_price_snapshot, duration_minutes_snapshot
                FROM appointment_items WHERE appointment_id = %s;
                """,
                (appt1_id,),
            )
            snap_price, snap_dur = cur.fetchone()
            assert int(snap_price) == 450000
            assert int(snap_dur) == 60

            # Verify illegal direct mutation of snapshot is blocked
            cur.execute("SAVEPOINT sp_snap_mut;")
            with pytest.raises(pg_errors.InsufficientPrivilege):
                cur.execute(
                    "UPDATE appointment_items SET unit_price_snapshot = 100 WHERE appointment_id = %s;",
                    (appt1_id,),
                )
            cur.execute("ROLLBACK TO SAVEPOINT sp_snap_mut;")

            # 4. Book appointment #2 after catalog change -> must capture 600,000 / 90 mins
            cur.execute(
                """
                SELECT appointment_id, total_amount, total_duration_minutes
                FROM create_public_booking(
                    %s::BIGINT, %s::BIGINT, 'Khách Snapshot 2', '0902220002', NULL, %s::TIMESTAMPTZ, %s::BIGINT[], 'Snapshot after change'
                );
                """,
                (branch_id, prac_id, slot2, [svc_id]),
            )
            appt2_id, amt2, dur2 = cur.fetchone()
            assert int(amt2) == 600000
            assert int(dur2) == 90

            # 5. Soft Delete the test service and verify:
            #    (a) physical DELETE is blocked by ON DELETE RESTRICT
            #    (b) new bookings using discontinued service are rejected
            #    (c) old appointments remain readable
            cur.execute("UPDATE services SET is_active = FALSE WHERE id = %s;", (svc_id,))

            cur.execute("SAVEPOINT sp_del_svc;")
            with pytest.raises(pg_errors.ForeignKeyViolation):
                cur.execute("DELETE FROM services WHERE id = %s;", (svc_id,))
            cur.execute("ROLLBACK TO SAVEPOINT sp_del_svc;")

            cur.execute("SAVEPOINT sp_book_discontinued;")
            with pytest.raises(pg_errors.InvalidParameterValue):
                cur.execute(
                    """
                    SELECT * FROM create_public_booking(
                        %s::BIGINT, %s::BIGINT, 'Khách Blocked', '0902220003', NULL, %s::TIMESTAMPTZ, %s::BIGINT[], NULL
                    );
                    """,
                    (branch_id, prac_id, slot2 + timedelta(hours=3), [svc_id]),
                )
            cur.execute("ROLLBACK TO SAVEPOINT sp_book_discontinued;")

            # Use the real branch manager's claims to exercise both write RPCs.
            manager = _new_authed_client(
                supabase_cfg, supabase_cfg["bm_email"], supabase_cfg["bm_password"]
            )
            _as_staff(conn, _verified_claims(manager))
            cur.execute(
                """SELECT appointment_status, net_paid
                   FROM record_payment_and_transition(%s, 'deposit', 100000)""",
                (appt2_id,),
            )
            assert cur.fetchone() == ("deposit_paid", 100000)
            cur.execute(
                "SELECT status, refunded_total FROM cancel_appointment(%s, 'Test cleanup', 100000)",
                (appt2_id,),
            )
            assert cur.fetchone() == ("cancelled", 100000)
        conn.commit()

    # Verify historical reporting for test_day did NOT change after catalog hike or Soft Delete
    assert reports() == before == (450000, 450000)


# ============================================================================
# TEST 3 — ANTI-DELETE / ANTI-UPDATE / ANTI-TRUNCATE TRIGGERS + LEDGER CONCURRENCY
# ============================================================================
def test_03_anti_delete_immutable_ledger_and_over_refund_guard(sandbox) -> None:
    with sandbox() as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT p.id, p.branch_id
                FROM practitioners p
                JOIN branches b ON b.id = p.branch_id
                WHERE b.code = 'CG_HN' AND p.is_active = TRUE
                ORDER BY p.id LIMIT 1;
                """
            )
            prac_id, branch_id = [int(x) for x in cur.fetchone()]

            cur.execute(
                """
                SELECT id, current_price FROM services
                WHERE is_active = TRUE AND deleted_at IS NULL
                ORDER BY id LIMIT 1;
                """
            )
            svc_id, svc_price = [int(x) for x in cur.fetchone()]

        test_day = _future_day(conn, 92)
        slot = datetime.combine(test_day, time(10, 0), tzinfo=VN_TZ)

        with conn.cursor() as cur:
            # Create valid booking & insert a deposit transaction
            cur.execute(
                """
                SELECT appointment_id FROM create_public_booking(
                    %s::BIGINT, %s::BIGINT, 'Khách Ledger Test', '0903330001', NULL, %s::TIMESTAMPTZ, %s::BIGINT[], 'Ledger test'
                );
                """,
                (branch_id, prac_id, slot, [svc_id]),
            )
            appt_id = int(cur.fetchone()[0])

            deposit_amt = min(100000, svc_price // 2)
            cur.execute(
                """
                INSERT INTO payment_transactions (
                    appointment_id, branch_id, transaction_type, amount, payment_method, transacted_at
                ) VALUES (%s, %s, 'deposit', %s, 'bank_transfer', %s)
                RETURNING id;
                """,
                (appt_id, branch_id, deposit_amt, slot),
            )
            tx_id = int(cur.fetchone()[0])

            # A retry must be rejected even before the state transition.
            with pytest.raises((pg_errors.UniqueViolation, pg_errors.InvalidParameterValue)):
                with conn.transaction():
                    cur.execute(
                        """INSERT INTO payment_transactions
                           (appointment_id, branch_id, transaction_type, amount, payment_method, transacted_at)
                           VALUES (%s, %s, 'deposit', %s, 'bank_transfer', %s)""",
                        (appt_id, branch_id, deposit_amt, slot),
                    )

            cur.execute("UPDATE appointments SET status = 'deposit_paid' WHERE id = %s;", (appt_id,))
            cur.execute(
                "SELECT id FROM status_history WHERE appointment_id = %s ORDER BY id DESC LIMIT 1;",
                (appt_id,),
            )
            sh_id = int(cur.fetchone()[0])

            for invalid in ("booked", "completed"):
                with pytest.raises(pg_errors.InvalidParameterValue):
                    with conn.transaction():
                        cur.execute("UPDATE appointments SET status = %s WHERE id = %s",
                                    (invalid, appt_id))
            cur.execute("SET LOCAL lock_timeout = '3s'")

        # Verify DELETE, UPDATE, TRUNCATE are ALL blocked on payment_transactions & status_history
        with conn.cursor() as cur:
            for op_sql in [
                f"DELETE FROM payment_transactions WHERE id = {tx_id};",
                f"UPDATE payment_transactions SET amount = 1 WHERE id = {tx_id};",
                "TRUNCATE payment_transactions;",
                f"DELETE FROM status_history WHERE id = {sh_id};",
                f"UPDATE status_history SET reason = 'tampered' WHERE id = {sh_id};",
                "TRUNCATE status_history;",
            ]:
                cur.execute("SAVEPOINT sp_immutable;")
                with pytest.raises(pg_errors.InsufficientPrivilege) as exc_info:
                    cur.execute(op_sql)
                assert exc_info.value.sqlstate == "42501"
                cur.execute("ROLLBACK TO SAVEPOINT sp_immutable;")

            # Verify records still exist untouched
            cur.execute("SELECT amount FROM payment_transactions WHERE id = %s;", (tx_id,))
            assert int(cur.fetchone()[0]) == deposit_amt
            cur.execute("SELECT new_status::TEXT FROM status_history WHERE id = %s;", (sh_id,))
            assert cur.fetchone()[0] == "deposit_paid"

            # Verify over-refund is blocked
            cur.execute("SAVEPOINT sp_over_refund;")
            with pytest.raises(pg_errors.InvalidParameterValue):
                cur.execute(
                    """
                    INSERT INTO payment_transactions (
                        appointment_id, branch_id, transaction_type, amount, payment_method
                    ) VALUES (%s, %s, 'refund', %s, 'cash');
                    """,
                    (appt_id, branch_id, deposit_amt + 50000),
                )
            cur.execute("ROLLBACK TO SAVEPOINT sp_over_refund;")
        conn.commit()

    # Concurrent refund race test: 2 threads simultaneously try to refund full deposit_amt
    barrier = threading.Barrier(2)

    def try_full_refund(_: int) -> bool:
        with sandbox() as t_conn:
            barrier.wait(timeout=10)
            try:
                with t_conn.cursor() as t_cur:
                    t_cur.execute(
                        """
                        INSERT INTO payment_transactions (
                            appointment_id, branch_id, transaction_type, amount, payment_method, transacted_at
                        ) VALUES (%s, %s, 'refund', %s, 'bank_transfer', %s);
                        """,
                        (appt_id, branch_id, deposit_amt, slot),
                    )
                t_conn.commit()
                return True
            except pg_errors.InvalidParameterValue:
                t_conn.rollback()
                return False

    with ThreadPoolExecutor(max_workers=2) as pool:
        refund_outcomes = list(pool.map(try_full_refund, [1, 2]))

    assert refund_outcomes.count(True) == 1, f"Expected 1 valid refund, got {refund_outcomes}"
    assert refund_outcomes.count(False) == 1, f"Expected 1 blocked concurrent over-refund, got {refund_outcomes}"

    # Release future test slot cleanly
    with sandbox() as conn:
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE appointments SET status = 'cancelled', cancelled_reason = 'Test 3 release' WHERE id = %s;",
                (appt_id,),
            )
        conn.commit()


# ============================================================================
# TEST 4 — MULTI-BRANCH RLS ISOLATION (REAL SUPABASE AUTH JWTs)
# ============================================================================
def test_04_multi_branch_rls_real_jwt(db_url: str, supabase_cfg: dict[str, str]) -> None:
    with psycopg.connect(db_url) as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT code, id FROM public.branches ORDER BY id;")
            b_map = {code: int(bid) for code, bid in cur.fetchall()}

            # Pick one real appointment from Hanoi (CG_HN) to test unauthorized UPDATE protection
            cur.execute(
                """
                SELECT id, notes, status::TEXT, practitioner_id
                FROM public.appointments
                WHERE branch_id = %s AND status = 'cancelled'
                ORDER BY (notes = 'Ledger test') DESC NULLS LAST, id DESC LIMIT 1;
                """,
                (b_map["CG_HN"],),
            )
            hn_appt_id, hn_orig_notes, hn_orig_status, hn_practitioner = cur.fetchone()

    q1_id = b_map["Q1_HCM"]
    cg_id = b_map["CG_HN"]
    hc_id = b_map["HC_DN"]

    # 4A. ANON role restrictions
    anon_client = _new_anon_client(supabase_cfg)
    assert anon_client.table("branches").select("id,code,name").execute().data, "anon should see active branches"

    # Direct access to appointments / customers / payment_transactions / staff_profiles must return 0 rows or fail
    for protected_tbl in ["appointments", "customers", "payment_transactions", "status_history", "staff_profiles"]:
        try:
            column = "phone_normalized" if protected_tbl == "customers" else "id"
            res = anon_client.table(protected_tbl).select(column).limit(1).execute()
            if res.data != []:
                pytest.fail(f"anon read protected rows from {protected_tbl}")
        except APIError as err:
            assert err.code == "42501"

    # 4B. BRANCH_MANAGER (Quận 1) signed in with real Supabase Auth JWT
    bm_client = _new_authed_client(supabase_cfg, supabase_cfg["bm_email"], supabase_cfg["bm_password"])
    bm_uid = bm_client.auth.get_user().user.id

    q1_rows = bm_client.table("appointments").select("id, branch_id").eq("branch_id", q1_id).limit(10).execute().data
    assert len(q1_rows) > 0, "branch_manager Q1 must see Q1 appointments"
    assert all(int(r["branch_id"]) == q1_id for r in q1_rows)

    cg_rows = bm_client.table("appointments").select("id, branch_id").eq("branch_id", cg_id).limit(10).execute().data
    hc_rows = bm_client.table("appointments").select("id, branch_id").eq("branch_id", hc_id).limit(10).execute().data
    assert cg_rows == [], f"branch_manager Q1 saw Cau Giay rows: {cg_rows}"
    assert hc_rows == [], f"branch_manager Q1 saw Hai Chau rows: {hc_rows}"

    # Attempt unauthorized UPDATE on Cau Giay appointment
    try:
        upd_res = (
            bm_client.table("appointments")
            .update({"notes": hn_orig_notes})
            .eq("id", hn_appt_id)
            .execute()
        )
        assert upd_res.data == [], f"Unauthorized update unexpectedly modified row: {upd_res.data}"
    except APIError as err:
        assert err.code == "42501"

    # Verify via direct admin DB query that Cau Giay appointment was NOT modified
    with psycopg.connect(db_url) as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT notes, status::TEXT FROM public.appointments WHERE id = %s;", (hn_appt_id,))
            now_notes, now_status = cur.fetchone()
            assert now_notes == hn_orig_notes
            assert now_status == hn_orig_status

    # Roll back sensitive mutations even if a policy regresses.
    claims = _verified_claims(bm_client)
    with psycopg.connect(db_url) as conn, conn.transaction(force_rollback=True):
        _as_staff(conn, claims)
        assert conn.execute("SELECT DISTINCT branch_id FROM public.status_timeline").fetchall() == [(q1_id,)]
        q1_target_id = conn.execute(
            "SELECT id FROM public.appointments WHERE branch_id=%s AND status='booked' ORDER BY id LIMIT 1",
            (q1_id,),
        ).fetchone()[0]
        assert conn.execute(
            "UPDATE public.appointments SET notes='QA rollback' WHERE id=%s RETURNING notes",
            (q1_target_id,),
        ).fetchone() == ("QA rollback",)
        for statement, params in [
            ("SELECT * FROM public.cancel_appointment(%s, 'Scope test')", (hn_appt_id,)),
            ("SELECT * FROM public.record_payment_and_transition(%s, 'deposit', 1)", (hn_appt_id,)),
            ("""SELECT * FROM public.create_public_booking(
                %s, %s, 'QA rollback', '0901110001', NULL, now() + interval '7 days',
                ARRAY(SELECT id FROM public.services WHERE is_active ORDER BY id LIMIT 1)
            )""", (cg_id, hn_practitioner)),
        ]:
            with pytest.raises(pg_errors.InsufficientPrivilege):
                with conn.transaction():
                    conn.execute(statement, params)
        for statement, params in [
            ("UPDATE public.staff_profiles SET role='hq_admin', branch_id=NULL WHERE id=%s", (bm_uid,)),
            ("UPDATE public.staff_profiles SET branch_id=%s WHERE id=%s", (cg_id, bm_uid)),
            ("UPDATE public.appointments SET total_amount=1 WHERE id=%s", (q1_target_id,)),
            ("UPDATE public.appointments SET branch_id=%s WHERE id=%s", (cg_id, q1_target_id)),
            ("INSERT INTO public.appointments(branch_id, practitioner_id, customer_id) VALUES (%s,1,1)", (q1_id,)),
            ("""INSERT INTO public.payment_transactions(appointment_id, branch_id, transaction_type, amount)
                VALUES (%s,%s,'deposit',1)""", (q1_target_id, q1_id)),
        ]:
            try:
                with conn.transaction():
                    assert conn.execute(statement, params).rowcount == 0
            except pg_errors.InsufficientPrivilege:
                pass

    with psycopg.connect(db_url) as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT role::TEXT, branch_id FROM public.staff_profiles WHERE id = %s;", (bm_uid,))
            role_after, branch_after = cur.fetchone()
            assert role_after == "branch_manager"
            assert int(branch_after) == q1_id

    # A network outage or an incorrect parameter name must fail this test.
    period = {"p_from_date": "2026-01-01", "p_to_date": "2026-12-31", "p_branch_id": cg_id}
    for rpc in ("rpc_net_revenue", "rpc_top_practitioners", "rpc_repeat_customer_rate"):
        with pytest.raises(APIError) as denied:
            bm_client.rpc(rpc, period).execute()
        assert denied.value.code == "42501"

    with pytest.raises(APIError) as denied:
        bm_client.rpc("get_practitioner_busy_slots", {
            "p_practitioner_id": hn_practitioner, "p_date": "2027-08-01"
        }).execute()
    assert denied.value.code == "42501"

    # Calling RPC with NULL branch_id must return ONLY Q1's revenue
    bm_rpc_res = bm_client.rpc(
        "rpc_net_revenue",
        {"p_from_date": "2026-01-01", "p_to_date": "2026-12-31", "p_branch_id": None},
    ).execute().data[0]
    assert int(bm_rpc_res["branch_id"]) == q1_id

    # 4C. HQ_ADMIN signed in with real Supabase Auth JWT sees all 3 branches
    hq_client = _new_authed_client(supabase_cfg, supabase_cfg["hq_email"], supabase_cfg["hq_password"])
    for bid in (q1_id, cg_id, hc_id):
        rows = hq_client.table("appointments").select("id, branch_id").eq("branch_id", bid).limit(3).execute().data
        assert len(rows) > 0, f"hq_admin failed to read branch {bid}"


# ============================================================================
# TEST 5 — RPC REPORTING ACCURACY (100% MATCH + ASIA/HO_CHI_MINH BOUNDARY)
# ============================================================================
def test_05_rpc_reporting_accuracy_and_timezone_boundary(
    db_url: str, supabase_cfg: dict[str, str]
) -> None:
    hq_client = _new_authed_client(supabase_cfg, supabase_cfg["hq_email"], supabase_cfg["hq_password"])

    with psycopg.connect(db_url) as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT id FROM public.branches WHERE code = 'Q1_HCM';")
            q1_id = int(cur.fetchone()[0])

            # Test specific date range including midnight-adjacent transactions in Asia/Ho_Chi_Minh
            from_d = date(2026, 3, 1)
            to_d = date(2026, 5, 31)
            bound_start = datetime.combine(from_d, time(0, 0), tzinfo=VN_TZ)
            bound_end = datetime.combine(to_d + timedelta(days=1), time(0, 0), tzinfo=VN_TZ)

            cur.execute(
                """
                SELECT transaction_type::TEXT, amount
                FROM public.payment_transactions
                WHERE branch_id = %s
                  AND transacted_at >= %s
                  AND transacted_at < %s;
                """,
                (q1_id, bound_start, bound_end),
            )
            raw_txs = cur.fetchall()

    # Independent integer calculation in Python (zero FLOAT usage)
    exp_deposit = sum(int(amt) for t, amt in raw_txs if t == "deposit")
    exp_final = sum(int(amt) for t, amt in raw_txs if t == "final_payment")
    exp_refund = sum(int(amt) for t, amt in raw_txs if t == "refund")
    exp_collected = exp_deposit + exp_final
    exp_net = exp_collected - exp_refund

    rpc_row = hq_client.rpc(
        "rpc_net_revenue",
        {"p_from_date": from_d.isoformat(), "p_to_date": to_d.isoformat(), "p_branch_id": q1_id},
    ).execute().data[0]

    assert int(rpc_row["total_deposit"]) == exp_deposit
    assert int(rpc_row["total_final_payment"]) == exp_final
    assert int(rpc_row["total_collected"]) == exp_collected
    assert int(rpc_row["total_refund"]) == exp_refund
    assert int(rpc_row["net_revenue"]) == exp_net
    assert int(rpc_row["transaction_count"]) == len(raw_txs)

    # Verify Top Practitioners & Repeat Rate against independent Python checks
    with psycopg.connect(db_url) as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT customer_id, COUNT(*)
                FROM public.appointments
                WHERE status = 'completed'
                  AND branch_id = %s
                  AND start_time >= %s
                  AND start_time < %s
                GROUP BY customer_id;
                """,
                (q1_id, bound_start, bound_end),
            )
            cust_counts = cur.fetchall()

    total_cust = len(cust_counts)
    repeat_cust = sum(1 for _, c in cust_counts if int(c) >= 2)
    exp_rate = (
        Decimal("0.00")
        if total_cust == 0
        else (Decimal(repeat_cust) * Decimal("100") / Decimal(total_cust)).quantize(
            Decimal("0.01"), rounding=ROUND_HALF_UP
        )
    )

    rpc_repeat = hq_client.rpc(
        "rpc_repeat_customer_rate",
        {"p_from_date": from_d.isoformat(), "p_to_date": to_d.isoformat(), "p_branch_id": q1_id},
    ).execute().data[0]
    assert int(rpc_repeat["total_customers"]) == total_cust
    assert int(rpc_repeat["repeat_customers"]) == repeat_cust
    assert Decimal(str(rpc_repeat["repeat_rate_percent"])).quantize(Decimal("0.01")) == exp_rate

    # Verify Asia/Ho_Chi_Minh 23:45-23:59 boundary accuracy:
    # A transaction at 2026-06-30 23:50+07 (= 2026-06-30 16:50 UTC) must belong to June, NOT July!
    with psycopg.connect(db_url) as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT
                    COUNT(*) FILTER (WHERE transacted_at >= '2026-06-01 00:00:00+07'::timestamptz AND transacted_at < '2026-07-01 00:00:00+07'::timestamptz),
                    COUNT(*) FILTER (WHERE transacted_at >= '2026-07-01 00:00:00+07'::timestamptz AND transacted_at < '2026-08-01 00:00:00+07'::timestamptz),
                    COUNT(*) FILTER (WHERE transacted_at >= '2026-06-01 00:00:00+07'::timestamptz AND transacted_at < '2026-08-01 00:00:00+07'::timestamptz)
                FROM public.payment_transactions
                WHERE branch_id = %s;
                """,
                (q1_id,),
            )
            june_cnt, july_cnt, two_month_cnt = [int(x) for x in cur.fetchone()]

    june_rpc = hq_client.rpc(
        "rpc_net_revenue", {"p_from_date": "2026-06-01", "p_to_date": "2026-06-30", "p_branch_id": q1_id}
    ).execute().data[0]
    july_rpc = hq_client.rpc(
        "rpc_net_revenue", {"p_from_date": "2026-07-01", "p_to_date": "2026-07-31", "p_branch_id": q1_id}
    ).execute().data[0]
    two_month_rpc = hq_client.rpc(
        "rpc_net_revenue", {"p_from_date": "2026-06-01", "p_to_date": "2026-07-31", "p_branch_id": q1_id}
    ).execute().data[0]

    assert int(june_rpc["transaction_count"]) == june_cnt
    assert int(july_rpc["transaction_count"]) == july_cnt
    assert int(june_rpc["net_revenue"]) + int(july_rpc["net_revenue"]) == int(two_month_rpc["net_revenue"])
    assert june_cnt + july_cnt == two_month_cnt


def test_06_deposit_required_before_completion(sandbox, supabase_cfg) -> None:
    """Check both trigger gates and the authorized payment RPC in isolation."""
    manager = _new_authed_client(
        supabase_cfg, supabase_cfg["bm_email"], supabase_cfg["bm_password"]
    )
    claims = _verified_claims(manager)
    with sandbox() as conn:
        branch, practitioner, service = conn.execute("""
            SELECT b.id, p.id, s.id FROM branches b
            JOIN practitioners p ON p.branch_id=b.id CROSS JOIN services s
            WHERE b.code='Q1_HCM' AND p.is_active AND s.is_active
              AND s.current_duration_minutes=60
            ORDER BY p.id, s.id LIMIT 1
        """).fetchone()
        slot = datetime.combine(_future_day(conn, 80), time(10), tzinfo=VN_TZ)
        aid, total = conn.execute("""
            SELECT appointment_id, total_amount FROM create_public_booking(
                %s, %s, 'Deposit test', '0903330099', NULL, %s, %s::bigint[], NULL)
        """, (branch, practitioner, slot, [service])).fetchone()
        with pytest.raises(pg_errors.InvalidParameterValue, match="Invalid state transition"):
            with conn.transaction():
                conn.execute("UPDATE appointments SET status='completed' WHERE id=%s", (aid,))

        _as_staff(conn, claims)

        def payment(kind, amount):
            return conn.execute("""
                SELECT appointment_status, net_paid
                FROM record_payment_and_transition(%s,%s,%s)
            """, (aid, kind, amount)).fetchone()

        def rejected(kind, amount, reason):
            with pytest.raises(pg_errors.InvalidParameterValue, match=reason) as err:
                with conn.transaction():
                    payment(kind, amount)
            assert err.value.sqlstate == "22023"

        rejected("final_payment", total, "Final payment requires deposit_paid")
        rejected("deposit", total, "Deposit must be smaller")
        assert conn.execute(
            "SELECT count(*) FROM payment_transactions WHERE appointment_id=%s", (aid,)
        ).fetchone()[0] == 0
        deposit = total // 3
        assert payment("deposit", deposit) == ("deposit_paid", deposit)
        rejected("final_payment", total - deposit - 1, "outstanding balance")
        assert payment("final_payment", total - deposit) == ("completed", total)
        assert conn.execute("""
            SELECT new_status::text FROM status_history WHERE appointment_id=%s ORDER BY id
        """, (aid,)).fetchall() == [("booked",), ("deposit_paid",), ("completed",)]
        assert conn.execute("""
            SELECT count(*),sum(amount) FROM payment_transactions WHERE appointment_id=%s
        """, (aid,)).fetchone() == (2, total)


def test_07_cross_branch_booking_without_profile_disclosure(sandbox, supabase_cfg):
    """Real manager identity. Change assignment only in the disposable schema."""
    user = _new_authed_client(
        supabase_cfg, supabase_cfg["bm_email"], supabase_cfg["bm_password"]
    )
    claims = _verified_claims(user)
    hq_claims = _verified_claims(_new_authed_client(
        supabase_cfg, supabase_cfg["hq_email"], supabase_cfg["hq_password"]
    ))
    for index, (origin, dest) in enumerate([("CG_HN", "Q1_HCM"), ("Q1_HCM", "CG_HN")]):
        with sandbox() as conn, conn.transaction(force_rollback=True):
            def staff(code):
                return conn.execute("""
                    SELECT b.id,p.id FROM branches b JOIN practitioners p ON p.branch_id=b.id
                    WHERE b.code=%s AND p.is_active ORDER BY p.id LIMIT 1
                """, (code,)).fetchone()

            src, old_prac = staff(origin)
            dst, new_prac = staff(dest)
            service = conn.execute("SELECT id FROM services WHERE is_active ORDER BY id LIMIT 1").fetchone()[0]
            conn.execute("UPDATE staff_profiles SET branch_id=%s WHERE id=%s",
                         (dst, json.loads(claims)["sub"]))
            phone = f"090488000{index}"

            def book(branch, prac, day, number, name):
                slot = datetime.combine(_future_day(conn, day), time(10), tzinfo=VN_TZ)
                return conn.execute("""
                    SELECT * FROM create_public_booking(%s,%s,%s,%s,NULL,%s,%s::bigint[],NULL)
                """, (branch, prac, name, number, slot, [service])).fetchone()

            _as_staff(conn, hq_claims)
            old = book(src, old_prac, -30, phone, "Original profile")
            conn.execute("RESET ROLE")
            cid = conn.execute("SELECT customer_id FROM appointments WHERE id=%s", (old[0],)).fetchone()[0]
            for kind, amount, state in [("deposit", 50000, "deposit_paid"),
                                        ("final_payment", old[7]-50000, "completed")]:
                conn.execute("""INSERT INTO payment_transactions
                    (appointment_id, branch_id, transaction_type, amount) VALUES (%s,%s,%s,%s)""",
                    (old[0], src, kind, amount))
                conn.execute("UPDATE appointments SET status=%s WHERE id=%s", (state, old[0]))
            _as_staff(conn, claims)

            def check_privacy():
                assert conn.execute("SELECT id FROM customers WHERE id=%s", (cid,)).fetchall() == []
                for table, col in [("appointments", "id"), ("appointment_items", "appointment_id"),
                                   ("payment_transactions", "appointment_id"), ("status_history", "appointment_id")]:
                    assert not conn.execute(f"SELECT id FROM {table} WHERE {col}=%s", (old[0],)).fetchall()

            check_privacy()
            new = book(dst, new_prac, 40, "+84"+phone[1:], "Different local name")
            assert new[2] == dst and len(new) == 9
            assert conn.execute("SELECT customer_id FROM appointments WHERE id=%s", (new[0],)).fetchone() == (cid,)
            check_privacy()
            assert conn.execute("SELECT DISTINCT branch_id FROM appointments WHERE customer_id=%s",
                                (cid,)).fetchall() == [(dst,)]
            conn.execute("RESET ROLE")
            assert conn.execute("SELECT id,full_name FROM customers WHERE phone_normalized=%s",
                                (phone,)).fetchall() == [(cid, "Original profile")]
