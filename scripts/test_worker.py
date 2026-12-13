"""Explicit Worker integration run. Writes cancelled QA bookings and audit history."""
import os
import re
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from threading import Barrier
from uuid import uuid4

import psycopg
import requests
from dotenv import dotenv_values

from isolated import ROOT, verified_url


def main(base):
    if not __debug__:
        raise RuntimeError("Assertions must be enabled")
    if not (base in ("http://localhost:8787", "http://127.0.0.1:8787") or
            (re.fullmatch(r"https://[a-z0-9-]+\.[a-z0-9-]+\.workers\.dev", base)
             and base == os.getenv("AURACLINIC_TRUSTED_ORIGIN"))):
        raise ValueError("Unknown Worker origin")
    env = dotenv_values(ROOT / ".env")
    with psycopg.connect(verified_url()) as conn:
        conn.execute("SET TRANSACTION READ ONLY")
        count = conn.execute("SELECT count(*) FROM public.appointments").fetchone()[0]
        clients = conn.execute("""
            SELECT c.id, c.phone_normalized, min(a.booking_code)
            FROM public.customers c JOIN public.appointments a ON c.id=a.customer_id
            JOIN public.branches b ON b.id=a.branch_id
            WHERE c.email LIKE 'khach.%@auraclinic-sim.invalid'
            GROUP BY c.id HAVING bool_and(b.code='CG_HN') AND bool_or(a.status='completed')
            ORDER BY c.id LIMIT 2
        """).fetchall()
    assert len(clients) == 2 and count >= 10000
    print(datetime.now(timezone.utc).isoformat(), base, "appointments", count)
    bm, hq = requests.Session(), requests.Session()

    def request(client, path, body=None):
        return client.request("GET" if body is None else "POST", base + "/api/" + path,
                              json=body, headers={"Origin": base}, timeout=45,
                              allow_redirects=False)

    def api(client, path, body=None):
        response = request(client, path, body)
        if not 200 <= response.status_code < 300:
            raise RuntimeError(path.split("?")[0], response.status_code)
        return response.json() if response.content else None

    for client, role in [(bm, "branch_manager"), (hq, "hq_admin")]:
        profile = api(client, "session", {
            k: env[f"{role.upper()}_{k.upper()}"] for k in ("email", "password")
        })
        assert profile["role"] == role
        if client is bm:
            branch = profile["branch_id"]
    assert request(requests, "admin/appointments").status_code in (401, 403)
    catalog = api(requests, "catalog")
    assert next(b for b in catalog["branches"] if b["code"] == "Q1_HCM")["id"] == branch
    staff = next(s for s in catalog["practitioners"] if s["branch_id"] == branch)
    services = sorted(catalog["services"], key=lambda s: s["current_duration_minutes"])[:2]
    service = services[0]
    original = service["current_price"]
    day = datetime.now(timezone(timedelta(hours=7))).date() + timedelta(days=120)
    while day.isoweekday() not in staff["working_days"]:
        day += timedelta(days=1)
    assert not api(requests, f"slots?id={staff['id']}&date={day}")
    marker = "Phase4B-QA-" + uuid4().hex
    payload = dict(p_branch_id=branch, p_practitioner_id=staff["id"],
                   p_customer_name="QA AuraClinic", p_customer_phone=clients[0][1],
                   p_start_time=f"{day}T10:00:00+07:00", p_notes=marker,
                   p_service_ids=[s["id"] for s in services])
    filters = dict(p_from_date="2026-01-01", p_to_date="2026-12-31", p_branch_id=None)

    def report(client, scope=None):
        start = time.perf_counter()
        data = api(client, "admin/reports", dict(filters, p_branch_id=scope))
        print("reports ms", round((time.perf_counter() - start) * 1000),
              "net", data["revenue"]["net_revenue"], "top", len(data["top"]),
              "repeat %", data["repeat"]["repeat_rate_percent"])
        assert data["top"] and all(not scope or r["branch_id"] == scope for r in data["top"])
        return data

    def by_code(client, code):
        return api(client, "admin/appointments?code=" + code)

    def price():
        return next(s["current_price"] for s in api(hq, "admin/catalog")["services"]
                    if s["id"] == service["id"])

    def change(value):
        api(hq, "admin/price", {"id": service["id"], "current_price": value})

    def cancel(row):
        payments = row["payment_transactions"]
        amount = sum(t["amount"] for t in payments if t["transaction_type"] == "deposit")
        api(bm, "admin/cancel", dict(p_appointment_id=row["id"], p_reason=marker,
                                    p_refund_amount=amount, p_payment_method="cash"))

    barrier = Barrier(20)

    def book(_):
        barrier.wait(timeout=15)
        return request(requests, "book", payload)

    assert report(bm, branch) == report(hq, branch)
    before = report(hq)
    try:
        with ThreadPoolExecutor(20) as pool:
            results = list(pool.map(book, range(20)))
        successes = [r.json() for r in results if r.ok]
        conflicts = sum(r.status_code == 409 for r in results)
        print("concurrent successes", len(successes), "conflicts", conflicts)
        assert len(successes) == 1 and conflicts == 19
        booking = successes[0]
        code = booking["booking_code"]
        assert booking["total_amount"] == sum(s["current_price"] for s in services)
        assert booking["total_duration_minutes"] == sum(s["current_duration_minutes"] for s in services)
        row = by_code(bm, code)[0]
        assert len(row["appointment_items"]) == 2
        assert price() == original
        try:
            change(original + 1000)
            assert price() == original + 1000
            assert by_code(bm, code)[0]["appointment_items"] == row["appointment_items"]
            assert report(hq) == before
        finally:
            if price() == original + 1000:
                change(original)
            assert price() == original
        print("snapshot, historical KPIs and price restoration verified")
        api(bm, "admin/payment", dict(p_appointment_id=row["id"], p_transaction_type="deposit",
                                     p_amount=10000, p_payment_method="cash"))
        paid = by_code(bm, code)[0]
        assert paid["status"] == "deposit_paid"
        cancel(paid)
        cancelled = by_code(bm, code)[0]
        assert cancelled["status"] == "cancelled"
        assert sorted((t["transaction_type"], t["amount"]) for t in
                      cancelled["payment_transactions"]) == [("deposit", 10000), ("refund", 10000)]
        assert report(hq)["revenue"]["net_revenue"] == before["revenue"]["net_revenue"]
        print("deposit, cancellation, refund and net revenue verified")
        customer, phone, prior = clients[1]
        assert by_code(hq, prior) and not by_code(bm, prior)
        cross = api(bm, "admin/book", dict(payload, p_customer_phone=phone))
        local = by_code(bm, cross["booking_code"])[0]
        assert local["customers"] is None and not by_code(bm, prior)
        with psycopg.connect(verified_url()) as conn:
            assert conn.execute("SELECT customer_id FROM public.appointments WHERE id=%s",
                                (local["id"],)).fetchone() == (customer,)
        print("slot reused, Hanoi identity linked, profile and external history hidden")
    finally:
        with psycopg.connect(verified_url()) as conn:
            codes = conn.execute("SELECT booking_code FROM public.appointments WHERE notes=%s "
                                 "AND status IN ('booked','deposit_paid')", (marker,)).fetchall()
        for (code,) in codes:
            cancel(by_code(bm, code)[0])
            assert by_code(bm, code)[0]["status"] == "cancelled"
    print("QA slots released")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "http://localhost:8787")
