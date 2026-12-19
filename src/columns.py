"""Column lists for the analysis, read from docs/column_tags.csv.

Use these lists instead of typing column names, so outcome columns cannot slip
in as risk drivers by accident.
"""
import csv

import config

TAGS_PATH = config.ROOT / "docs" / "column_tags.csv"

with open(TAGS_PATH, encoding="utf-8", newline="") as f:
    TAGS = {row["name"]: row for row in csv.DictReader(f)}


def _where(field, value):
    return [name for name, row in TAGS.items() if row[field] == value]


# Known when the loan was issued, and usable as risk drivers
RISK_DRIVERS = _where("risk_driver", "yes")
# LendingClub's own risk view; useful segments, but not independent drivers
PRICING_COLUMNS = _where("risk_driver", "priced")
# Only known after issue; never risk drivers
OUTCOME_COLUMNS = _where("tag", "outcome")
SENSITIVE_COLUMNS = _where("sensitive", "yes")

# Name patterns that always mean "after issue", kept separate from the CSV so a
# wrong tag there is still caught
OUTCOME_PREFIXES = (
    "last_", "next_", "out_prncp", "total_pymnt", "total_rec_", "recoveries",
    "collection_recovery", "hardship_", "settlement_", "debt_settlement",
    "payment_plan", "pymnt_plan", "deferral_", "orig_projected", "loan_status",
)


def find_problems(file_columns):
    """Return a list of tagging errors; empty means the driver lists are safe."""
    problems = []
    if set(TAGS) != set(file_columns):
        problems.append(f"tags and file differ: {sorted(set(TAGS) ^ set(file_columns))}")
    for name in RISK_DRIVERS + PRICING_COLUMNS:
        if TAGS[name]["tag"] != "origination":
            problems.append(f"{name} is a risk driver but tagged {TAGS[name]['tag']}")
        if name.startswith(OUTCOME_PREFIXES):
            problems.append(f"{name} is a risk driver but its name means after issue")
        if name in SENSITIVE_COLUMNS:
            problems.append(f"{name} is a risk driver but marked sensitive")
    for name in TAGS:
        if name.startswith(OUTCOME_PREFIXES) and TAGS[name]["tag"] != "outcome":
            problems.append(f"{name} should be tagged outcome")
    for row in TAGS.values():
        if row["risk_driver"] not in ("yes", "priced", "no"):
            problems.append(f"{row['name']}: bad risk_driver value")
        if row["tag"] not in ("origination", "outcome", "identifier", "text", "constant"):
            problems.append(f"{row['name']}: bad tag value")
    return problems
