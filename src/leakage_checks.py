"""Test whether columns tagged "origination" really date from before the loan.

Usage: python src/leakage_checks.py
1. If the credit file was read at application, the age of the oldest account
   should equal the time from earliest_cr_line to issue_d.
2. A column refreshed after issue would predict default suspiciously well, so
   each numeric column's AUC is compared with known outcome columns.
"""
import duckdb
from sklearn.metrics import roc_auc_score

import columns
import config

BENCHMARKS = ["last_fico_range_high", "total_rec_prncp", "last_pymnt_amnt"]
SUSPICIOUS_AUC = 0.65

con = duckdb.connect()
con.execute("SET memory_limit='4GB'")
numeric = [c for c in columns.RISK_DRIVERS + columns.PRICING_COLUMNS + BENCHMARKS]
casts = ", ".join(f'try_cast("{c}" AS DOUBLE) AS "{c}"' for c in numeric)
resolved = ", ".join(f"'{s}'" for s in config.DEFAULT_STATUSES + config.GOOD_STATUSES)
defaults = ", ".join(f"'{s}'" for s in config.DEFAULT_STATUSES)
df = con.execute(f"""
    SELECT {casts}, (loan_status IN ({defaults}))::INT AS is_default,
           date_diff('month', strptime(earliest_cr_line, '%b-%Y'), strptime(issue_d, '%b-%Y')) AS history,
           year(strptime(issue_d, '%b-%Y')) AS yr
    FROM read_csv_auto('{config.LOANS_PATH.as_posix()}', all_varchar=true)
    WHERE trim(term) = '{config.TERM_MONTHS} months' AND loan_status IN ({resolved})
      AND strptime(issue_d, '%b-%Y') BETWEEN DATE '{config.ISSUE_START}' AND DATE '{config.ISSUE_END}'
    """).df()

print(f"Resolved loans in scope: {len(df):,}")
oldest = df[["mo_sin_old_il_acct", "mo_sin_old_rev_tl_op"]].max(axis=1)
gap = (df["history"] - oldest).dropna()
print("\nCredit history at issue minus age of the oldest listed account (months)")
print(f"  loans compared {len(gap):,}; median {gap.median():.0f}; "
      f"within 2 months {gap.abs().le(2).mean():.1%}; "
      f"account older than history by over 2 months {(gap < -2).mean():.2%}")
for year, part in gap.groupby(df["yr"]):
    print(f"  {year}: median {part.median():.0f}, within 2 months {part.abs().le(2).mean():.1%}")

print("\nHow well each column alone separates defaults (AUC, 0.5 = not at all)")
scores = {}
for name in numeric:
    part = df[[name, "is_default"]].dropna()
    if len(part) and part[name].nunique() > 1:
        auc = roc_auc_score(part["is_default"], part[name])
        scores[name] = max(auc, 1 - auc)
for name, score in sorted(scores.items(), key=lambda item: -item[1])[:18]:
    print(f"  {name}: {score:.3f}{'  (known outcome column)' if name in BENCHMARKS else ''}")
suspects = [n for n, s in scores.items() if s >= SUSPICIOUS_AUC and n not in BENCHMARKS]
print(f"Columns tested: {len(scores) - len(BENCHMARKS)}; "
      f"at or above {SUSPICIOUS_AUC}: {suspects or 'none'}")
