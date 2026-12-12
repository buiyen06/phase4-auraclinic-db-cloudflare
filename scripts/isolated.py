"""Replay Phase 4A migrations in disposable schemas on the linked Supabase project."""
import re
from contextlib import contextmanager
from pathlib import Path
from uuid import uuid4

import psycopg
from dotenv import dotenv_values
from psycopg.conninfo import conninfo_to_dict

ROOT = Path(__file__).resolve().parents[1]
REF = "pfxnkgtchtnglqborrzx"


def verified_url():
    env = dotenv_values(ROOT / ".env")
    url = env["DATABASE_URL"]
    info = conninfo_to_dict(url)
    host = info["host"]
    if not (
        env["SUPABASE_URL"].rstrip("/") == f"https://{REF}.supabase.co"
        and env.get("AURACLINIC_PROJECT_REF", REF) == REF
        and (host == f"db.{REF}.supabase.co" or
             (host.endswith(".pooler.supabase.com") and info["user"] == f"postgres.{REF}"))
    ):
        raise RuntimeError("Unexpected project reference")
    return url


def replay(conn, schema):
    if not re.fullmatch("qa_[a-f0-9]{32}", schema):
        raise ValueError("Unsafe test schema")
    conn.execute(f"CREATE SCHEMA {schema}")
    conn.execute(f"CREATE SCHEMA {schema}_staff")
    for path in sorted((ROOT / "supabase/migrations").glob("*.sql")):
        sql = path.read_text(encoding="utf-8-sig")
        sql = re.sub(r"\bpublic\b", schema, sql)
        sql = re.sub(r"\bprivate\b", schema + "_staff", sql)
        # Shared extension already installed on Supabase.
        sql = re.sub(r"^(CREATE SCHEMA IF NOT EXISTS extensions|CREATE EXTENSION .*|GRANT USAGE ON SCHEMA extensions .*);", "", sql, flags=re.M)
        conn.execute(sql)
    conn.execute("SET search_path TO public, extensions")


@contextmanager
def isolated_schema():
    schema = "qa_" + uuid4().hex
    with psycopg.connect(verified_url()) as conn:
        with conn.transaction():
            replay(conn, schema)
            for table in ("branches", "practitioners", "services", "staff_profiles"):
                conn.execute(f"INSERT INTO {schema}.{table} OVERRIDING SYSTEM VALUE SELECT (jsonb_populate_record(NULL::{schema}.{table}, to_jsonb(src))).* FROM public.{table} src")
                if table != "staff_profiles":
                    conn.execute(f"SELECT setval(pg_get_serial_sequence('{schema}.{table}', 'id'), max(id)) FROM {schema}.{table}")
        try:
            yield schema
        finally:
            conn.execute("SET LOCAL lock_timeout = '5s'")
            conn.execute(f"DROP SCHEMA {schema}, {schema}_staff CASCADE")
