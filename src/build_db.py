"""Build the DuckDB database and export its tables for Power BI.

Usage: python src/build_db.py   (after src/download.py and src/clean.py)

  data/processed/credit.duckdb   star schema and views, see sql/01_schema.sql, 03_views.sql,
                                 05_cohorts.sql, 06_segments.sql, 07_risk_scoring.sql,
                                 08_expected_loss.sql, 09_scenarios.sql and 10_dashboard.sql
  data/processed/marts/*.parquet tables for Power BI: the star schema with the loans in scope only,
                                 the scenario table and the dashboard views
"""
import os
import sys
import time

import duckdb

import config
import db

DIMENSIONS = ["dim_date", "dim_grade", "dim_state", "dim_purpose", "econ_monthly", "econ_state_monthly"]
# Power BI table: where it comes from, if not from the table of the same name
MART_SOURCES = {"fact_loans": "dashboard_loans", "dim_state": "dashboard_states"}
DASHBOARD_VIEWS = ["dashboard_segments", "dashboard_row_counts", "dashboard_missing", "dashboard_definitions"]


def add_inputs(con):
    """Create the temporary views that sql/01_schema.sql reads from."""
    con.execute(f"CREATE TEMP VIEW loans_clean AS SELECT * FROM '{config.LOANS_CLEAN_PATH.as_posix()}'")
    con.execute(f"""CREATE TEMP VIEW fred_national AS
        SELECT observation_date::DATE AS month, * EXCLUDE (observation_date)
        FROM '{config.FRED_PATH.as_posix()}'""")
    con.execute(f"""CREATE TEMP VIEW fred_state AS
        SELECT observation_date::DATE AS month, left(series, 2) AS state_code, unemployment_rate
        FROM (UNPIVOT (SELECT * FROM '{config.FRED_STATE_PATH.as_posix()}')
              ON COLUMNS(* EXCLUDE (observation_date)) INTO NAME series VALUE unemployment_rate)""")


def create_schema(con):
    for name in ["01_schema.sql", "03_views.sql", "05_cohorts.sql", "06_segments.sql",
                 "07_risk_scoring.sql", "08_expected_loss.sql", "09_scenarios.sql",
                 "10_dashboard.sql"]:
        con.execute((db.SQL_DIR / name).read_text(encoding="utf-8"))


def run_checks(con):
    """Print the schema checks; return how many failed."""
    checks = con.execute(db.load_queries("01_schema_checks.sql")["checks"]).df()
    print(checks.to_string(index=False))
    failed = int((checks["result"] != "PASS").sum())
    print(f"{len(checks) - failed} of {len(checks)} schema checks passed\n")
    return failed


def export_marts(con):
    config.MARTS_DIR.mkdir(parents=True, exist_ok=True)
    for name in ["fact_loans", *DIMENSIONS, "scenario_losses", *DASHBOARD_VIEWS]:
        source = MART_SOURCES.get(name, name)
        path = config.MARTS_DIR / f"{name}.parquet"
        con.execute(f"COPY (SELECT * FROM {source}) TO '{path.as_posix()}' (FORMAT parquet, COMPRESSION snappy)")
        rows = con.execute(f"SELECT count(*) FROM '{path.as_posix()}'").fetchone()[0]
        print(f"marts/{path.name}: {rows:,} rows, {path.stat().st_size / 1e6:.1f} MB")


def main():
    start = time.time()
    # Build next to the old database and swap at the end, so a failed run changes nothing
    temporary = config.DATABASE_PATH.with_suffix(".building")
    temporary.unlink(missing_ok=True)
    con = duckdb.connect(str(temporary))
    con.execute("SET memory_limit='5GB'")
    db.set_variables(con)
    add_inputs(con)
    create_schema(con)
    for name in ["fact_loans", *DIMENSIONS]:
        print(f"{name}: {con.execute(f'SELECT count(*) FROM {name}').fetchone()[0]:,} rows")
    print()
    if run_checks(con):
        con.close()
        print("Checks failed, so the existing database was not replaced")
        return False
    export_marts(con)
    con.close()
    try:
        os.replace(temporary, config.DATABASE_PATH)
    except PermissionError:
        print(f"Close any program that has {config.DATABASE_PATH.name} open, then run this again")
        return False
    print(f"\n{config.DATABASE_PATH.name}: {config.DATABASE_PATH.stat().st_size / 1e6:.0f} MB, "
          f"built in {time.time() - start:.0f}s")
    return True


if __name__ == "__main__":
    sys.exit(0 if main() else 1)
