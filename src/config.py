"""Project paths and analysis scope."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DATA_RAW = ROOT / "data" / "raw"
DATA_EXTERNAL = ROOT / "data" / "external"
DATA_INTERIM = ROOT / "data" / "interim"
DATA_PROCESSED = ROOT / "data" / "processed"

KAGGLE_DATASET = "wordsforthewise/lending-club"
LOANS_FILE = "accepted_2007_to_2018Q4.csv.gz"
LOANS_PATH = DATA_RAW / LOANS_FILE

# Made by src/clean.py
LOANS_RAW_PATH = DATA_INTERIM / "loans_raw.parquet"
LOANS_CLEAN_PATH = DATA_INTERIM / "loans.parquet"
LOANS_SCOPE_PATH = DATA_PROCESSED / "loans_scope.parquet"

# Made by src/build_db.py
DATABASE_PATH = DATA_PROCESSED / "credit.duckdb"
MARTS_DIR = DATA_PROCESSED / "marts"

FRED_SERIES = ["UNRATE", "FEDFUNDS", "CPIAUCSL", "HPIPONM226S", "USREC"]
FRED_URL = "https://fred.stlouisfed.org/graph/fredgraph.csv"
FRED_PATH = DATA_EXTERNAL / "fred_national_monthly.csv"
# FRED leaves out series beyond the twelfth without an error
FRED_MAX_SERIES = 12
# State unemployment series are named <state>UR, such as CAUR
STATES = (
    "AK AL AR AZ CA CO CT DC DE FL GA HI IA ID IL IN KS KY LA MA MD ME MI MN MO MS "
    "MT NC ND NE NH NJ NM NV NY OH OK OR PA RI SC SD TN TX UT VA VT WA WI WV WY"
).split()
FRED_STATE_PATH = DATA_EXTERNAL / "fred_state_unemployment.csv"

# Core scope: 36-month loans issued 2012-01 to 2015-12 (both months included)
TERM_MONTHS = 36
ISSUE_START = "2012-01-01"
ISSUE_END = "2015-12-31"
EXPECTED_SCOPE_LOANS = 589_635

# Loans are issued up to 2018-12, but payments are recorded up to this month
LAST_PAYMENT_MONTH = "2019-03-01"

# Outcomes. Censored loans are left out of headline default rates and kept in
# the survival analysis.
DEFAULT_STATUSES = ("Charged Off", "Default")
GOOD_STATUSES = ("Fully Paid",)
CENSORED_STATUSES = (
    "Current",
    "In Grace Period",
    "Late (16-30 days)",
    "Late (31-120 days)",
)
# Open loans that count as late. A loan in its grace period does not.
LATE_STATUSES = ("Late (16-30 days)", "Late (31-120 days)")

# Segment default rates come from BASE_YEARS and are back-tested on BACKTEST_YEAR
BASE_YEARS = (2012, 2013, 2014)
BACKTEST_YEAR = 2015
# Smallest number of loans a row of the risk table may rest on
MIN_SEGMENT_LOANS = 500
# The correction for drift comes from back-test loans issued up to this day. The rest check it
ADJUST_END = "2015-06-30"

# Cleaning limits
INCOME_CAP = 1_000_000
MAX_MISSING_PCT = 95
