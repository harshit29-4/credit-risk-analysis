"""Print the figures in docs/risk_definitions.md.

Usage: python src/risk_definitions.py   (after src/build_db.py)
"""
import sys

import duckdb

import config
import db


def main():
    con = duckdb.connect(str(config.DATABASE_PATH), read_only=True)
    con.execute(f"CREATE TEMP VIEW loans_scope AS SELECT * FROM '{config.LOANS_SCOPE_PATH.as_posix()}'")
    for name, query in db.load_queries("02_risk_definitions.sql").items():
        result = con.execute(query).df()
        print(f"{name}\n{result.to_string(index=False)}\n")
    return bool((result["result"] == "PASS").all())  # the checks come last


if __name__ == "__main__":
    sys.exit(0 if main() else 1)
