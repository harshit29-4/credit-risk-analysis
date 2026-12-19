# Cleaned and calculated fields

These fields are added by [sql/00_clean_loans.sql](../sql/00_clean_loans.sql). Source columns keep their names and are described in [data_dictionary.md](data_dictionary.md).

## Files

| File | Contents |
|---|---|
| `data/interim/loans_raw.parquet` | Every row and column of the source file, with numbers stored as numbers |
| `data/interim/loans.parquet` | 2,260,668 cleaned loans. Leaves out `url`, `member_id`, `emp_title`, `desc` and `title` |
| `data/processed/loans_scope.parquet` | The 589,635 loans in scope. Also leaves out columns that are over 95% blank |

## Dates and scope

| Field | Meaning |
|---|---|
| `issue_date`, `last_payment_date`, `first_credit_date` | Source months as dates (first day of the month) |
| `issue_year`, `issue_quarter` | For cohorts, such as `2013-Q2` |
| `term_months` | 36 or 60 |
| `outside_credit_policy` | True for "Does not meet the credit policy" loans |
| `in_scope` | True for 36-month loans issued 2012 to 2015 inside the credit policy |

## Outcome and timing

| Field | Meaning |
|---|---|
| `status_clean` | `loan_status` without the credit policy prefix |
| `outcome` | `default`, `paid` or `open` |
| `default_flag`, `censored_flag` | True for `default`; true for `open` |
| `months_to_last_payment` | Months from issue to the last payment |
| `never_paid_flag` | Defaulted without making any payment |
| `time_to_default_months` | The instalment on which payments stopped: months to the last payment + 1, or 1 if never paid. Defaults only |
| `months_on_book` | Months the loan was followed: to default, to payoff, or to March 2019 if open. Can be more than 36 |

## Losses (defaults only, except `realised_loss`)

| Field | Meaning |
|---|---|
| `ead` | Principal still owed at default: `funded_amnt - total_rec_prncp` |
| `net_recovery` | `recoveries - collection_recovery_fee` |
| `lgd_raw` | `1 - net_recovery / ead`. Blank if nothing was owed |
| `lgd` | `lgd_raw` limited to 0 to 1 |
| `realised_loss` | `ead - net_recovery` for defaults, 0 for paid loans, blank for open loans. Principal only, so lost interest is not included |

## Borrower

| Field | Meaning |
|---|---|
| `fico_score` | Midpoint of the FICO band at issue |
| `credit_history_months` | Months from the first credit line to issue |
| `emp_length_years` | 0 (under 1 year) to 10 (10 or more). Blank if unknown |
| `home_ownership_clean` | `ANY`, `NONE` and `OTHER` merged into `OTHER` |
| `purpose_clean` | `educational` merged into `other` |
| `joint_flag` | True for joint applications |
| `dti_clean`, `dti_check` | DTI with the placeholders -1 and 999 set to blank, and the reason |
| `annual_inc_clean`, `income_check` | Income with zero set to blank and values over $1 million capped, and the reason |

## Bands

Each band includes its lower edge and stops before the next one. The number in front of each label keeps the order right in charts.

| Field | Edges |
|---|---|
| `fico_band` | 660, 680, 700, 720, 740 |
| `dti_band` | 10, 15, 20, 25, 30 |
| `income_band` | $40k, $60k, $80k, $120k |
| `rate_band` | 8%, 11%, 14%, 17% |

Blank values go to `Unknown`.
