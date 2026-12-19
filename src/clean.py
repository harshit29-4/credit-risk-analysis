"""Turn the raw CSV into clean Parquet files, then run the quality checks.

Usage: python src/clean.py [--refresh-raw]

  data/raw/*.csv.gz -> data/interim/loans_raw.parquet      every row and column, typed
                    -> data/interim/loans.parquet          cleaned, all loans
                    -> data/processed/loans_scope.parquet  cleaned, loans in scope

The cleaning rules are in sql/00_clean_loans.sql. The first step takes about a
minute, so it is skipped when loans_raw.parquet exists, unless --refresh-raw is given.
"""
import os
import sys
import time

import duckdb

import columns
import config
import db


def save(con, query, path):
    """Write a query to Parquet through a temporary file, so a failed run leaves no half file."""
    start = time.time()
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(".tmp")
    con.execute(f"COPY ({query}) TO '{temporary.as_posix()}' (FORMAT parquet, COMPRESSION zstd)")
    os.replace(temporary, path)
    rows, width = con.execute(
        f"SELECT (SELECT count(*) FROM '{path.as_posix()}'), "
        f"(SELECT count(*) FROM (DESCRIBE SELECT * FROM '{path.as_posix()}'))").fetchone()
    print(f"{path.relative_to(config.ROOT).as_posix()}: {rows:,} rows, {width} columns, "
          f"{path.stat().st_size / 1e6:.0f} MB, {time.time() - start:.0f}s")


def main():
    con = duckdb.connect()
    con.execute("SET memory_limit='5GB'")
    con.execute("SET preserve_insertion_order=false")
    db.set_variables(con)

    if "--refresh-raw" in sys.argv or not config.LOANS_RAW_PATH.exists():
        # sample_size=-1 reads the whole file before choosing each column's type
        save(con, f"SELECT * FROM read_csv('{config.LOANS_PATH.as_posix()}', header=true, sample_size=-1)",
             config.LOANS_RAW_PATH)
    else:
        print(f"{config.LOANS_RAW_PATH.name} exists, using it (--refresh-raw rebuilds it)")

    con.execute(f"CREATE VIEW loans_raw AS SELECT * FROM '{config.LOANS_RAW_PATH.as_posix()}'")
    con.execute((db.SQL_DIR / "00_clean_loans.sql").read_text(encoding="utf-8"))
    save(con, "SELECT * FROM loans_clean", config.LOANS_CLEAN_PATH)

    available = {r[0] for r in con.execute("DESCRIBE loans_scope").fetchall()}
    sparse = [name for name, row in columns.TAGS.items()
              if float(row["missing_pct"]) > config.MAX_MISSING_PCT and name in available]
    print(f"Left out of the scope file, over {config.MAX_MISSING_PCT}% blank: {len(sparse)} columns")
    save(con, f"SELECT * EXCLUDE ({', '.join(sparse)}) FROM '{config.LOANS_CLEAN_PATH.as_posix()}' WHERE in_scope",
         config.LOANS_SCOPE_PATH)
    con.close()

    checks = db.connect().execute(db.load_queries("02_quality_checks.sql")["checks"]).df()
    print("\n" + checks.to_string(index=False))
    failed = int((checks["result"] != "PASS").sum())
    print(f"\n{len(checks) - failed} of {len(checks)} quality checks passed")
    return failed == 0


if __name__ == "__main__":
    sys.exit(0 if main() else 1)
