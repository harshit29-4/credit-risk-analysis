"""Go/no-go test: the key libraries import and the loan file is readable.

Usage: python src/smoke_test.py [--imports-only]
"""
import importlib
import platform
import sys

import config

LIBRARIES = ["pandas", "pyarrow", "duckdb", "lifelines", "scipy",
             "statsmodels", "sklearn", "matplotlib", "seaborn", "plotly"]


def check_imports():
    print(f"Python {platform.python_version()}")
    failed = []
    for name in LIBRARIES:
        try:
            print(f"  {name} {importlib.import_module(name).__version__}")
        except Exception as exc:
            failed.append(name)
            print(f"  {name} FAILED: {type(exc).__name__}: {exc}")
    return not failed


def check_tags():
    import csv
    import gzip

    import columns

    with gzip.open(config.LOANS_PATH, "rt", encoding="utf-8", newline="") as f:
        problems = columns.find_problems(next(csv.reader(f)))
    print(f"Column tags: {len(columns.TAGS)} columns, {len(columns.RISK_DRIVERS)} risk drivers, "
          f"{len(columns.OUTCOME_COLUMNS)} outcome columns")
    for problem in problems:
        print(f"  PROBLEM: {problem}")
    return not problems


def check_cleaned():
    import db

    missing = [path.name for path in db.TABLES.values() if not path.exists()]
    if missing:
        print(f"Cleaned files missing, run src/clean.py: {', '.join(missing)}")
        return False
    checks = db.connect().execute(db.load_queries("02_quality_checks.sql")["checks"]).fetchall()
    failed = [row[1] for row in checks if row[-1] != "PASS"]
    print(f"Quality checks: {len(checks) - len(failed)} of {len(checks)} passed")
    for name in failed:
        print(f"  FAILED: {name}")
    return not failed


def check_database():
    import duckdb

    import db

    if not config.DATABASE_PATH.exists():
        print("Database missing, run src/build_db.py")
        return False
    con = duckdb.connect(str(config.DATABASE_PATH), read_only=True)
    db.set_variables(con)
    checks = con.execute(db.load_queries("01_schema_checks.sql")["checks"]).fetchall()
    failed = [row[1] for row in checks if row[-1] != "PASS"]
    print(f"Schema checks: {len(checks) - len(failed)} of {len(checks)} passed")
    definitions = con.execute(db.load_queries("02_risk_definitions.sql")["checks"]).fetchall()
    broken = [row[0] for row in definitions if row[-1] != "PASS"]
    print(f"Definition checks: {len(definitions) - len(broken)} of {len(definitions)} passed")
    failed += broken
    totals = con.execute(db.load_queries("04_metrics.sql")["checks"]).fetchall()
    broken = [row[0] for row in totals if row[-1] != "PASS"]
    print(f"Metric checks: {len(totals) - len(broken)} of {len(totals)} passed")
    failed += broken
    curves = con.execute(db.load_queries("05_cohort_metrics.sql")["checks"]).fetchall()
    broken = [row[0] for row in curves if row[-1] != "PASS"]
    print(f"Cohort checks: {len(curves) - len(broken)} of {len(curves)} passed")
    failed += broken
    groups = con.execute(db.load_queries("06_segment_metrics.sql")["checks"]).fetchall()
    broken = [row[0] for row in groups if row[-1] != "PASS"]
    print(f"Segment checks: {len(groups) - len(broken)} of {len(groups)} passed")
    failed += broken
    scores = con.execute(db.load_queries("07_risk_metrics.sql")["checks"]).fetchall()
    broken = [row[0] for row in scores if row[-1] != "PASS"]
    print(f"Risk table checks: {len(scores) - len(broken)} of {len(scores)} passed")
    failed += broken
    losses = con.execute(db.load_queries("08_loss_metrics.sql")["checks"]).fetchall()
    broken = [row[0] for row in losses if row[-1] != "PASS"]
    print(f"Expected loss checks: {len(losses) - len(broken)} of {len(losses)} passed")
    failed += broken
    stress = con.execute(db.load_queries("09_scenario_metrics.sql")["checks"]).fetchall()
    broken = [row[0] for row in stress if row[-1] != "PASS"]
    print(f"Scenario checks: {len(stress) - len(broken)} of {len(stress)} passed")
    failed += broken
    for name in failed:
        print(f"  FAILED: {name}")

    # The database and the Power BI tables must tell the same story as the clean file
    totals = "SELECT count(*), count(*) FILTER (default_flag), round(sum(realised_loss)) FROM "
    sources = {
        "clean file": f"'{config.LOANS_SCOPE_PATH.as_posix()}'",
        "database": "loans_in_scope",
        "Power BI table": f"'{(config.MARTS_DIR / 'fact_loans.parquet').as_posix()}'",
    }
    found = {name: con.execute(totals + source).fetchone() for name, source in sources.items()}
    same = len(set(found.values())) == 1
    loans, defaults, loss = found["database"]
    print(f"Database: {loans:,} loans, {defaults:,} defaults, ${loss:,.0f} lost; "
          f"{'same in all three sources' if same else f'SOURCES DIFFER: {found}'}")
    return not failed and same


def check_data():
    import duckdb

    if not config.LOANS_PATH.exists():
        print(f"Loan file missing: {config.LOANS_PATH}")
        return False
    con = duckdb.connect()
    con.execute(
        """CREATE TEMP TABLE loans AS
           SELECT trim(term) AS term, loan_status,
                  strptime(issue_d, '%b-%Y')::DATE AS issued
           FROM read_csv_auto(?, all_varchar=true)
           WHERE issue_d IS NOT NULL""",
        [str(config.LOANS_PATH)],
    )
    rows, first, last = con.execute(
        "SELECT count(*), min(issued), max(issued) FROM loans"
    ).fetchone()
    print(f"Rows with an issue date: {rows:,}; issued {first} to {last}")

    print("loan_status counts:")
    for status, n in con.execute(
        "SELECT loan_status, count(*) FROM loans GROUP BY 1 ORDER BY 2 DESC"
    ).fetchall():
        print(f"  {status}: {n:,}")

    print(f"{config.TERM_MONTHS}-month loans in scope, by issue year:")
    in_scope = unknown = 0
    for year, total, defaults, good, censored in con.execute(
        """SELECT year(issued), count(*),
                  count(*) FILTER (WHERE list_contains(?, loan_status)),
                  count(*) FILTER (WHERE list_contains(?, loan_status)),
                  count(*) FILTER (WHERE list_contains(?, loan_status))
           FROM loans
           WHERE term = ? AND issued BETWEEN ?::DATE AND ?::DATE
           GROUP BY 1 ORDER BY 1""",
        [list(config.DEFAULT_STATUSES), list(config.GOOD_STATUSES),
         list(config.CENSORED_STATUSES), f"{config.TERM_MONTHS} months",
         config.ISSUE_START, config.ISSUE_END],
    ).fetchall():
        in_scope += total
        unknown += total - defaults - good - censored
        print(f"  {year}: {total:,} loans, {defaults:,} defaults "
              f"({defaults / (defaults + good):.2%} of resolved), {censored:,} censored")
    print(f"In scope: {in_scope:,} (expected {config.EXPECTED_SCOPE_LOANS:,}); "
          f"status not covered by config: {unknown:,}")
    return in_scope == config.EXPECTED_SCOPE_LOANS and unknown == 0

if __name__ == "__main__":
    ok = check_imports()
    if "--imports-only" not in sys.argv:
        ok = check_data() and ok
        ok = ok and check_tags()
        ok = ok and check_cleaned()
        ok = ok and check_database()
    print("PASS" if ok else "FAIL")
    sys.exit(0 if ok else 1)
