"""Print the figures quoted in reports/ and README.md.

Usage: python src/report_numbers.py
"""
import duckdb
import pandas as pd

import config
import db

if __name__ == "__main__":
    pd.set_option("display.width", 220, "display.max_columns", 20, "display.max_rows", 60)
    con = duckdb.connect(str(config.DATABASE_PATH), read_only=True)
    db.set_variables(con)
    for name, query in db.load_queries("11_report_metrics.sql").items():
        print(f"\n{name}\n{con.execute(query).df().round(2).to_string(index=False)}")
