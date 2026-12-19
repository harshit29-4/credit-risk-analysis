"""DuckDB helpers shared by the scripts, notebooks and tests."""
import re

import duckdb

import config

SQL_DIR = config.ROOT / "sql"
TABLES = {
    "loans_raw": config.LOANS_RAW_PATH,
    "loans_clean": config.LOANS_CLEAN_PATH,
    "loans_scope": config.LOANS_SCOPE_PATH,
}


def set_variables(con):
    """Make the scope and outcome settings in config.py available to SQL."""
    def texts(values):
        return "[" + ", ".join(f"'{v}'" for v in values) + "]"

    for name, value in {
        "term_months": config.TERM_MONTHS,
        "issue_start": f"DATE '{config.ISSUE_START}'",
        "issue_end": f"DATE '{config.ISSUE_END}'",
        "last_payment_month": f"DATE '{config.LAST_PAYMENT_MONTH}'",
        "income_cap": config.INCOME_CAP,
        "expected_scope_loans": config.EXPECTED_SCOPE_LOANS,
        "default_statuses": texts(config.DEFAULT_STATUSES),
        "good_statuses": texts(config.GOOD_STATUSES),
        "censored_statuses": texts(config.CENSORED_STATUSES),
        "late_statuses": texts(config.LATE_STATUSES),
        "base_years": list(config.BASE_YEARS),
        "backtest_year": config.BACKTEST_YEAR,
        "min_segment_loans": config.MIN_SEGMENT_LOANS,
        "adjust_end": f"DATE '{config.ADJUST_END}'",
    }.items():
        con.execute(f"SET VARIABLE {name} = {value}")


def connect():
    """Open an in-memory database with one view per saved Parquet file."""
    con = duckdb.connect()
    con.execute("SET memory_limit='5GB'")
    set_variables(con)
    for name, path in TABLES.items():
        if path.exists():
            con.execute(f"CREATE VIEW {name} AS SELECT * FROM '{path.as_posix()}'")
    return con


def load_queries(filename):
    """Read a SQL file whose queries each start with a '-- name: ...' line."""
    text = (SQL_DIR / filename).read_text(encoding="utf-8")
    parts = re.split(r"^-- name: *(\w+) *$", text, flags=re.MULTILINE)
    return {name: query.strip().rstrip(";") for name, query in zip(parts[1::2], parts[2::2])}
