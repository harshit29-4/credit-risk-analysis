# Credit Risk Analysis

**Which borrowers drive a lender's losses, and what should it change?** I analysed 589,635 LendingClub loans with a 36-month term, issued 2012 to 2015 and worth $7.45 billion, to find out who defaults, when, how much money is lost, and what to do about it.

**Tools:** SQL (DuckDB) · Python (pandas, statsmodels, lifelines) · Power BI

**Author:** Harshit Kumar · [LinkedIn](https://www.linkedin.com/in/harshit-kumar-099b292b2/)

![The Power BI dashboard, page by page. On the last page, two sliders replay past loans under stricter limits](reports/figures/dashboard.gif)

## Key findings

1. **Risk rose while prices fell.** The default rate on grade E loans went from 23.3% (2013) to 32.8% (2015), while their average interest rate fell from 21.6% to 19.1%. What was left after losses dropped from 12.1% to 1.6% of the money lent.
2. **The middle grades lose the most money.** Grades C and D got 37% of the money and caused 55% of the losses. The riskiest grades, E to G, are only 4% of these 36-month loans by value (about 14% if 60-month loans are included).
3. **Three overlapping groups stand out:** credit scores of 660 to 679, renters, and incomes under $40,000. Loans that match at least two are 27% of loans and 38% of defaults.
4. **Strict cut-offs would have backfired, unless the lender's money was expensive.** Accepting only grades A to D with a debt-to-income of up to 30% would have avoided $103 million of losses, but given up $156 million of interest. That trade only pays off if funding costs the lender more than about 5.2% a year.

**My recommendations:** reprice grades D and E, pause grades F and G at 2015 prices, review loan size and price for the overlapping groups, track defaults by month 12 as an early warning, and do not use a blanket cut-off.

*Grades run from A (safest) to G. The amounts left after losses are before fees and funding costs. These are associations among approved loans, not causes.*

| Read more | |
|---|---|
| [Decision memo](reports/decision_memo.md) ([PDF](reports/decision_memo.pdf)) | One page: three findings, who should act, what to check next |
| [Final report](reports/final_report.md) ([PDF](reports/final_report.pdf)) | Seven insights with charts, recommendations, fairness and limits |
| [Summary slides](reports/summary_slides.pdf) | Seven slides |
| [Dashboard pages](reports/dashboard.pdf) | All six pages as a PDF, no software needed |

## What this project shows

- **SQL:** a star schema of 2.26 million loans, with window functions, cohorts and reusable views. Each rate is defined once ([sql/](sql/)).
- **Statistics:** confidence intervals, significance tests with a correction for multiple comparisons, survival curves and a logistic regression ([notebooks/](notebooks/)).
- **Testing on later data:** default rates from 2012 to 2014 were checked on 2015 loans. After a correction, the expected loss came within 5.3% of the real one.
- **Dashboard:** six Power BI pages with filters, drilldowns and a what-if policy page.
- **Documentation:** a [data dictionary](docs/data_dictionary.md) and [risk definitions](docs/risk_definitions.md).

## Dashboard

| Page | What it answers |
|---|---|
| [Overview](reports/figures/dashboard_1_overview.png) | Which borrowers drive the losses, and what should change? |
| [Executive summary](reports/figures/dashboard_2_executive.png) | How did lending, defaults, losses and margins develop, and what could a downturn cost? |
| [Who defaults](reports/figures/dashboard_3_groups.png) | Which groups have a high default rate, and which hold the most defaults? |
| [Explore loans](reports/figures/dashboard_4_explore.png) | Filters by year, grade, credit score, debt-to-income, income and purpose, down to single loans |
| [What-if policy](reports/figures/dashboard_5_whatif.png) | What would stricter limits on grade and debt-to-income have saved, and what would they have cost? |
| [Data and definitions](reports/figures/dashboard_6_definitions.png) | Where do the numbers come from? |

![What-if page: two sliders, and what the policy saves and costs](reports/figures/dashboard_5_whatif.png)

To use the filters and sliders, see [How to run](#how-to-run).

## Analysis notebooks

| Notebook | Main result |
|---|---|
| [02 Data quality](notebooks/02_data_quality.ipynb) | What was checked and cleaned |
| [03 Portfolio overview](notebooks/03_eda_portfolio.ipynb) | Every grade got riskier between 2013 and 2015, and margins shrank |
| [04 When loans default](notebooks/04_vintage_survival.ipynb) | Half of all defaults happen by month 17. The first year brings 45% of the losses |
| [05 Who defaults](notebooks/05_segmentation_stats.ipynb) | Credit score matters most: 18.3% default at 660 to 679, against 5.8% at 740 or more |
| [06 Risk table](notebooks/06_risk_scoring.ipynb) | Past rates rank borrowers well, but predicted 13.2% for 2015 when 14.9% defaulted |
| [07 Expected loss](notebooks/07_expected_loss.ipynb) | $147.8 million expected for late 2015, and $156.1 million lost |
| [08 Economy and scenarios](notebooks/08_scenarios.ipynb) | 25% to 50% more defaults would add $66 million to $132 million of losses on 2015 loans |

## Business questions

1. **How risky is this portfolio?** Default, delinquency and charge-off rates, and how they change over time.
2. **Who defaults?** Which borrower and loan segments carry the most risk, with statistically sound comparisons.
3. **When do loans default?** Vintage curves and survival analysis by loan age.
4. **How much money is lost?** Expected loss (EL) = probability of default (PD) × exposure at default (EAD) × loss given default (LGD), by segment, plus a stress scenario.
5. **What should the lender do?** Policy recommendations, such as grade or debt-to-income cut-offs, backed by numbers.

## Scope

| Boundary | Choice |
|---|---|
| Segment | 36-month loans |
| Period | Issued January 2012 to December 2015 |
| Unit of analysis | One loan |
| Horizon | The 36-month loan life |
| Data snapshot | Loans issued up to December 2018, with payments recorded up to March 2019 |

### Loans in scope

| Issue year | Loans | Outcome not known (censored) | Use in risk scoring |
|---|---|---|---|
| 2012 | 43,470 | 0 | Calculate segment default rates |
| 2013 | 100,422 | 0 | Calculate segment default rates |
| 2014 | 162,570 | 0 | Calculate segment default rates |
| 2015 | 283,173 | 147 | Back-test |
| **Total** | **589,635** | **147** | |

### Outcome definition

- **Default:** `Charged Off` or `Default`.
- **Good:** `Fully Paid`.
- **Censored:** `Current`, `In Grace Period` or `Late`. These 147 loans are left out of headline default rates and kept in the survival analysis.

On this basis 14.03% of loans defaulted, and 7.03% of the dollars lent were lost. Exact definitions of default, late and loss are in [docs/risk_definitions.md](docs/risk_definitions.md).

### Excluded and flagged loans

| Population | Treatment |
|---|---|
| Rows with no issue date (33) | Excluded. |
| 60-month loans (255,270 issued 2012 to 2015) | Excluded from headline rates. Used only in the survival analysis. |
| Loans issued outside 2012 to 2015 | Excluded from headline rates. Later loans are used only in the survival analysis. |
| "Does not meet the credit policy" loans (2,749) | Excluded. All were issued between 2007 and 2010, so none fall in the period. |
| Joint applications (239 in scope, all issued in 2015) | Kept and flagged, so results can be checked with and without them. |

## Targets

| Target set at the start | Result |
|---|---|
| Default rate by grade with 95% confidence intervals | Met |
| Gap between predicted and observed 2015 rates reported for every grade | Met |
| Corrected default rate within 1 point of the real one, on loans not used for the correction | Met: 14.6% against 14.7% |
| Expected loss within 10% of the real loss | Met in total (5.3% too low), but not for grades D to G (11% to 18% too low) |
| Dashboard and written report delivered | Met |

## How to run

Requires Python 3.12 or later (built on 3.13) and a free Kaggle account. From the project folder, in PowerShell:

```powershell
# 1. Create the environment
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.lock.txt

# 2. Sign in to Kaggle in the browser (once)
.\.venv\Scripts\kaggle.exe auth login

# 3. Download the loan file (about 393 MB) and the FRED series
.\.venv\Scripts\python.exe src\download.py

# 4. Clean the data and run the quality checks (about 2 minutes the first time)
.\.venv\Scripts\python.exe src\clean.py

# 5. Build the database and the Power BI tables
.\.venv\Scripts\python.exe src\build_db.py

# 6. Run the tests, then check the libraries, the data and the scope
.\.venv\Scripts\python.exe -m unittest discover tests
.\.venv\Scripts\python.exe src\smoke_test.py
```

To open the dashboard, install Power BI Desktop (free, Windows), run steps 1 to 5, and open `dashboard/credit_risk.pbip`. Under **Transform data > Edit parameters**, set `MartsFolder` to the full path of `data\processed\marts` on your PC. Then click **Refresh** to load the data.

Step 6 should end with `PASS`. Paths, scope and outcome definitions are set in [src/config.py](src/config.py).

To print the figures quoted in the report, run `src\report_numbers.py`. To rebuild the PDFs of the report, memo and slides, run `src\build_reports.py` (needs Chrome or Edge).

## Database

`src/build_db.py` creates `data/processed/credit.duckdb`, a star schema: one table of loans, linked to small tables that describe the month, grade, state and purpose. The SQL is in [sql/01_schema.sql](sql/01_schema.sql). The views in [sql/03_views.sql](sql/03_views.sql) define every rate once, so all charts use the same denominators. The views in [sql/05_cohorts.sql](sql/05_cohorts.sql) follow loans by age, and those in [sql/06_segments.sql](sql/06_segments.sql) compare groups of borrowers. [sql/07_risk_scoring.sql](sql/07_risk_scoring.sql) builds the risk table, and [sql/08_expected_loss.sql](sql/08_expected_loss.sql) turns it into an expected loss for each loan. [sql/09_scenarios.sql](sql/09_scenarios.sql) adds the stress scenarios, and [sql/10_dashboard.sql](sql/10_dashboard.sql) prepares the tables that only the dashboard needs.

```mermaid
erDiagram
    dim_date ||--o{ fact_loans : "issue month"
    dim_date |o--o{ fact_loans : "last payment month"
    dim_grade ||--o{ fact_loans : "sub-grade"
    dim_state ||--o{ fact_loans : "state"
    dim_purpose ||--o{ fact_loans : "purpose"
    dim_date ||--o| econ_monthly : "month"
    dim_date ||--o{ econ_state_monthly : "month"
    dim_state ||--o{ econ_state_monthly : "state"

    fact_loans {
        bigint loan_id PK
        date issue_month FK
        date last_payment_month FK
        varchar sub_grade FK
        varchar state_code FK
        varchar purpose FK
        boolean in_scope
        varchar loan_status
        varchar outcome
        double funded_amnt
        double realised_loss
    }
    dim_date {
        date month PK
        int year
        varchar year_quarter
    }
    dim_grade {
        varchar sub_grade PK
        varchar grade
        int sub_grade_rank
    }
    dim_state {
        varchar state_code PK
        varchar state_name
        varchar region
    }
    dim_purpose {
        varchar purpose PK
        varchar purpose_name
        varchar purpose_group
    }
    econ_monthly {
        date month PK
        double unemployment_rate
        double fed_funds_rate
        double house_price_index
    }
    econ_state_monthly {
        varchar state_code PK
        date month PK
        double unemployment_rate
    }
```

| Table | One row per | Rows |
|---|---|---|
| `fact_loans` | Loan, all years. The view `loans_in_scope` holds the 589,635 loans in scope | 2,260,668 |
| `dim_date` | Month, 2007 to 2020 | 168 |
| `dim_grade` | Sub-grade, A1 to G5 | 35 |
| `dim_state` | State, plus Washington DC | 51 |
| `dim_purpose` | Loan purpose | 13 |
| `econ_monthly` | Month, US figures | 168 |
| `econ_state_monthly` | State and month | 8,568 |

Each loan has exactly one issue month, sub-grade, state and purpose. It has at most one last payment month, because some borrowers never paid. The same tables, with only the loans in scope, are saved as Parquet in `data/processed/marts/` for Power BI, together with the scenario table `scenario_losses`.

## Data

- **LendingClub accepted loans**, 2007 to 2018 Q4, from [Kaggle](https://www.kaggle.com/datasets/wordsforthewise/lending-club) (CC0).
- **US economic series** from [FRED](https://fred.stlouisfed.org/): unemployment, Fed Funds rate, CPI, house prices and recessions.

The data is not stored in this repo, because the loan file is about 393 MB. To get it:

- **With the script:** run steps 1 to 3 of [How to run](#how-to-run). This downloads the loan file from Kaggle and the FRED series. You need a free Kaggle account.
- **By hand:** open the [Kaggle page](https://www.kaggle.com/datasets/wordsforthewise/lending-club), sign in, and download `accepted_2007_to_2018Q4.csv.gz`. Save it in `data/raw/` without changing its name, and without unpacking it. Then run `src\download.py --only fred` for the economic series.

Sources, terms and file hashes are in [docs/data_inventory.md](docs/data_inventory.md), every source column is described in [docs/data_dictionary.md](docs/data_dictionary.md), and the fields added by cleaning are in [docs/cleaned_fields.md](docs/cleaned_fields.md).
