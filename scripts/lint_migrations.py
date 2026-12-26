#!/usr/bin/env python3
"""Static SQL migration security lint enforcing STANDARDS.md §8.3, §8.4, and §8.6.6.

Runs without requiring a live Postgres container and checks every versioned
migration in ``supabase/migrations/*.sql`` for:
- Every ``public.<table>`` has ENABLE + FORCE RLS, OWNER TO postgres, and REVOKE ALL.
- Every ``public.<function>`` has SECURITY DEFINER, pinned search_path, OWNER TO postgres,
  and explicit REVOKE ALL ON FUNCTION.
- Zero ``FOR ALL`` or ``TO public`` policies (including dynamic EXECUTE format templates).
- Every ``FOR UPDATE`` policy includes both USING and WITH CHECK.
- Zero ``user_metadata`` references inside CREATE POLICY statements.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

MIGRATIONS_DIR = Path(__file__).resolve().parent.parent / "supabase" / "migrations"

_CREATE_TABLE_RE = re.compile(
    r"CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?public\.([a-z_][a-z0-9_]*)\s*\(",
    re.IGNORECASE,
)
_CREATE_FUNC_RE = re.compile(
    r"CREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION\s+public\.([a-z_][a-z0-9_]*)\s*\(([^)]*)\)",
    re.IGNORECASE | re.DOTALL,
)
_CREATE_POLICY_RE = re.compile(
    r"CREATE\s+POLICY\s+([^;]+);",
    re.IGNORECASE | re.DOTALL,
)
_FORMAT_POLICY_RE = re.compile(
    r"CREATE\s+POLICY\s+[^'\"]*?(FOR\s+ALL|TO\s+public)",
    re.IGNORECASE | re.DOTALL,
)


def _strip_sql_comments(sql: str) -> str:
    return re.sub(r"--[^\n]*", "", sql)


def _check_tables(corpus: str, tables: dict[str, str], errors: list[str]) -> None:
    for table, origin in sorted(tables.items()):
        t = re.escape(table)
        checks = (
            (
                rf"ALTER\s+TABLE\s+(?:ONLY\s+)?public\.{t}\s+ENABLE\s+ROW\s+LEVEL\s+SECURITY",
                f"table public.{table} ({origin}) missing ENABLE ROW LEVEL SECURITY",
            ),
            (
                rf"ALTER\s+TABLE\s+(?:ONLY\s+)?public\.{t}\s+FORCE\s+ROW\s+LEVEL\s+SECURITY",
                f"table public.{table} ({origin}) missing FORCE ROW LEVEL SECURITY",
            ),
            (
                rf"ALTER\s+TABLE\s+(?:ONLY\s+)?public\.{t}\s+OWNER\s+TO\s+postgres",
                f"table public.{table} ({origin}) missing OWNER TO postgres",
            ),
            (
                rf"REVOKE\s+ALL\s+ON\s+(?:TABLE\s+)?public\.{t}\s+FROM\s+PUBLIC\s*,\s*anon\s*,\s*authenticated",
                f"table public.{table} ({origin}) missing REVOKE ALL FROM PUBLIC, anon, authenticated",
            ),
        )
        for pattern, message in checks:
            if not re.search(pattern, corpus, re.IGNORECASE):
                errors.append(message)


def _check_functions(sql: str, filename: str, errors: list[str]) -> int:
    count = 0
    for match in _CREATE_FUNC_RE.finditer(sql):
        count += 1
        fn_name = match.group(1)
        body_start = match.start()
        body_end = sql.find("$$;", match.end())
        if body_end == -1:
            errors.append(f"{filename}: function public.{fn_name} missing closing $$;")
            continue
        header = sql[body_start : sql.find("$$", match.end())]
        if not re.search(r"\bSECURITY\s+DEFINER\b", header, re.IGNORECASE):
            errors.append(
                f"{filename}: function public.{fn_name} missing SECURITY DEFINER",
            )
        if not re.search(
            r"SET\s+search_path\s+(?:TO|=)\s*'public'\s*,\s*'pg_temp'",
            header,
            re.IGNORECASE,
        ):
            errors.append(
                f"{filename}: function public.{fn_name} missing pinned search_path 'public', 'pg_temp'",
            )
        if not re.search(
            rf"ALTER\s+FUNCTION\s+public\.{re.escape(fn_name)}\s*\([^)]*\)\s+OWNER\s+TO\s+postgres",
            sql,
            re.IGNORECASE,
        ):
            errors.append(
                f"{filename}: function public.{fn_name} missing OWNER TO postgres",
            )
        if not re.search(
            rf"REVOKE\s+ALL\s+ON\s+FUNCTION\s+public\.{re.escape(fn_name)}\s*\([^)]*\)\s+FROM\s+PUBLIC",
            sql,
            re.IGNORECASE,
        ):
            errors.append(
                f"{filename}: function public.{fn_name} missing REVOKE ALL FROM PUBLIC",
            )
    return count


def _check_policy_statement(stmt: str, filename: str, errors: list[str]) -> None:
    policy_name = stmt.split()[0]
    if re.search(r"\bFOR\s+ALL\b", stmt, re.IGNORECASE):
        errors.append(f"{filename}: policy {policy_name} uses forbidden FOR ALL")
    if re.search(r"\bTO\s+public\b", stmt, re.IGNORECASE):
        errors.append(
            f"{filename}: policy {policy_name} targets forbidden role public",
        )
    if re.search(r"\bFOR\s+UPDATE\b", stmt, re.IGNORECASE):
        if not re.search(r"\bUSING\s*\(", stmt, re.IGNORECASE):
            errors.append(
                f"{filename}: UPDATE policy {policy_name} missing USING clause",
            )
        if not re.search(r"\bWITH\s+CHECK\s*\(", stmt, re.IGNORECASE):
            errors.append(
                f"{filename}: UPDATE policy {policy_name} missing WITH CHECK clause",
            )
    if re.search(r"user_metadata", stmt, re.IGNORECASE):
        errors.append(f"{filename}: policy {policy_name} references user_metadata")


def _check_policies(sql: str, filename: str, errors: list[str]) -> int:
    count = 0
    for match in _CREATE_POLICY_RE.finditer(sql):
        count += 1
        _check_policy_statement(match.group(1), filename, errors)
    for fmt_match in _FORMAT_POLICY_RE.finditer(sql):
        errors.append(
            f"{filename}: dynamic policy template contains forbidden '{fmt_match.group(1)}'",
        )
    return count


def lint_migrations(migrations_dir: Path = MIGRATIONS_DIR) -> list[str]:
    errors: list[str] = []
    files = sorted(migrations_dir.glob("*.sql"))
    if not files:
        return [f"No SQL migration files found in {migrations_dir}"]

    tables: dict[str, str] = {}
    cleaned_parts: list[str] = []
    fn_count = 0
    policy_count = 0

    for path in files:
        raw = path.read_text(encoding="utf-8")
        cleaned = _strip_sql_comments(raw)
        cleaned_parts.append(cleaned)
        for tbl_match in _CREATE_TABLE_RE.finditer(cleaned):
            tables.setdefault(tbl_match.group(1), path.name)
        fn_count += _check_functions(cleaned, path.name, errors)
        policy_count += _check_policies(cleaned, path.name, errors)

    full_corpus = "\n".join(cleaned_parts)
    _check_tables(full_corpus, tables, errors)

    if not errors:
        print(
            f"✓ Migration lint passed ({len(files)} files, {len(tables)} tables, "
            f"{fn_count} function defs, {policy_count} policy defs).",
        )
    return errors


def main() -> int:
    errors = lint_migrations()
    if errors:
        print(f"✗ Migration lint failed with {len(errors)} issue(s):", file=sys.stderr)
        for err in errors:
            print(f"  - {err}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
