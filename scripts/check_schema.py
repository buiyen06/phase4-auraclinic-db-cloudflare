"""Compare Supabase catalogs with a transactional replay. Never print function bodies."""
import re
from uuid import uuid4

import psycopg
from isolated import replay, verified_url

QUERIES = {
    "tables": "select relname,relrowsecurity from pg_class where relnamespace=%s::regnamespace and relkind='r'",
    "columns": """select table_name||'.'||column_name, ordinal_position,udt_name,is_nullable,
                  column_default,identity_generation from information_schema.columns where table_schema=%s""",
    "constraints": """select conname,pg_get_constraintdef(oid),convalidated
                      from pg_constraint where connamespace=%s::regnamespace""",
    "indexes": "select indexname,indexdef from pg_indexes where schemaname=%s",
    "policies": """select policyname,roles,cmd,qual,with_check from pg_policies where schemaname=%s""",
    "triggers": """select tgname,pg_get_triggerdef(t.oid),tgenabled from pg_trigger t join pg_class c on c.oid=t.tgrelid
                   where c.relnamespace=%s::regnamespace and not tgisinternal""",
    "functions": """select proname,pg_get_functiondef(oid),has_function_privilege('anon',oid,'execute'),
                    has_function_privilege('authenticated',oid,'execute') from pg_proc
                    where pronamespace=%s::regnamespace and prokind='f'""",
    "views": "select viewname,definition from pg_views where schemaname=%s",
    "grants": """select table_name||'.'||column_name||'.'||grantee||'.'||privilege_type
                 from information_schema.column_privileges where table_schema=%s and grantee in ('anon','authenticated','PUBLIC')""",
}


def compare(conn):
    schema = "qa_" + uuid4().hex
    replay(conn, schema)
    conn.execute("SET LOCAL search_path=pg_catalog")
    differences = {}
    for label, query in [*QUERIES.items(), ("helpers", QUERIES["functions"])]:
        def catalog(ns):
            rows = conn.execute(query, (ns,)).fetchall()
            return {row[0]: re.sub(r"\s+", " ", str(row[1:]).replace(schema + "_staff", "private")
                                    .replace(schema, "public").replace("\\r", "")) for row in rows}

        live = catalog("private" if label == "helpers" else "public")
        expected = catalog(schema + "_staff" if label == "helpers" else schema)
        diff = sorted(k for k in live.keys() | expected.keys() if live.get(k) != expected.get(k))
        print(label, len(live), "differences", diff[:30])
        if diff:
            differences[label] = diff
    return differences


if __name__ == "__main__":
    with psycopg.connect(verified_url()) as conn, conn.transaction(force_rollback=True):
        raise SystemExit(int(bool(compare(conn))))
