# Risk definitions

What default, late and loss mean in this project. Every later phase uses these definitions.

Unless stated otherwise, figures cover the 589,635 loans in scope: 36-month loans issued 2012 to 2015, with payments recorded up to March 2019. To reproduce them, run `python src/risk_definitions.py`. The queries are in [sql/02_risk_definitions.sql](../sql/02_risk_definitions.sql).

## Summary

| Term | Definition | Result |
|---|---|---|
| **Default** | The loan's final status is `Charged Off` or `Default` | 82,728 loans |
| **Default rate** | Defaults / loans with a known outcome | 14.03% |
| **Late** | The loan is still open and 16 to 120 days behind | 66 loans in scope |
| **Loss** | Principal still owed at default, minus what was recovered after collection fees | $523.6 million |
| **Loss rate** | Loss / dollars lent, on loans with a known outcome | 7.03% |

Default and loss rates cover the whole life of the loan. They are not yearly rates, so do not compare them with the yearly charge-off rates that banks publish.

## Loan statuses

Each loan has one status, as it stood at the end of the data.

| Status | Days behind | Outcome | In scope |
|---|---|---|---|
| `Fully Paid` | None | Paid | 506,760 |
| `Current` | None | Open | 72 |
| `In Grace Period` | 1 to 15 | Open | 9 |
| `Late (16-30 days)` | 16 to 30 | Open, late | 5 |
| `Late (31-120 days)` | 31 to 120 | Open, late | 61 |
| `Default` | 121 or more | Default | 0 |
| `Charged Off` | Usually no later than 150 | Default | 82,728 |

LendingClub moves a loan to `Default` at 121 days behind. It charges the loan off, generally by day 150, when it no longer reasonably expects enough payment ([LendingClub collections page](https://www.lendingclub.com/info/collections-process.action), read through a search summary on 19 Dec 2026).

## Default

- **Default rate = defaults / (defaults + paid).** Open loans are left out, because their outcome is unknown.
- **All defaults count**, including the 869 dated after month 36.
- **Count loans for "how often", dollars for "how much".** Say which one a chart uses.

| Issue year | Loans | Defaults | Open | Default rate |
|---|---|---|---|---|
| 2012 | 43,470 | 5,903 | 0 | 13.58% |
| 2013 | 100,422 | 12,378 | 0 | 12.33% |
| 2014 | 162,570 | 22,315 | 0 | 13.73% |
| 2015 | 283,173 | 42,132 | 147 | 14.89% |
| **All** | **589,635** | **82,728** | **147** | **14.03%** |

The headline barely depends on the choices above:

| Alternative definition | Default rate |
|---|---|
| **Headline** | **14.03%** |
| Also count loans 31 to 120 days late as defaults | 14.04% |
| Count every open loan as a default | 14.06% |
| Only defaults up to month 36, over all loans | 13.88% |
| Weighted by dollars lent | 13.61% |

The dollar-weighted rate is lower, so defaulted loans were smaller than average.

## Late

- **Late = `Late (16-30 days)` or `Late (31-120 days)`.** A loan in its grace period is not late.
- **Headline late rate = open loans 31 or more days behind / all open loans.** Being 30 days behind is the usual industry mark.
- **Use the late rate only for open loans of every year and term.** In scope only 147 loans are open, and they are the slowest payers, so a late rate there means nothing.

| Open loans, March 2019 | Loans | Still owed | 16+ days late | 31+ days late | 31+ days late, by balance |
|---|---|---|---|---|---|
| 36 months | 586,548 | $4.64 billion | 2.56% | 2.13% | 2.25% |
| 60 months | 326,021 | $4.87 billion | 3.31% | 2.76% | 2.87% |
| **All** | **912,569** | **$9.51 billion** | **2.83%** | **2.35%** | **2.57%** |

Two limits:

- **The data is a snapshot.** It does not show loans that were late and then caught up, so we cannot say how many loans were ever late.
- **Late fees do not fill that gap.** Every defaulted loan was late, yet only 12% show a late fee received.

**Late before the loan is a different thing.** `delinq_2yrs` counts times the borrower was 30 or more days late on other debts in the two years before this loan. It describes the borrower, and is known at issue. Borrowers with at least one had a default rate of 14.97%, against 13.81% for the rest.

## When a default happens

**Default month = months from issue to the last payment, plus 1.** This is the first instalment that was missed. The 424 borrowers who never paid are dated to month 1 and flagged with `never_paid_flag`.

The file has no default or charge-off date, so this is an estimate of when payments stopped. The charge-off came months later.

To test it, we compared the month of the last payment with the number of instalments the money received would cover:

| Defaults with a payment | Loans | Gap under 1.5 months | Gap of 3 months or more | Dated after month 36 |
|---|---|---|---|---|
| No debt settlement | 72,888 | 92.6% | 3.9% | 498 |
| Debt settlement | 9,416 | 74.0% | 22.5% | 371 |
| **All** | **82,304** | **90.5%** | **6.0%** | **869** |

- The date fits well for nine in ten defaults.
- For the 6% with a gap of 3 months or more, the borrower skipped or part-paid instalments before the last payment, so trouble probably started earlier than our date.
- Settled debts make up 11% of these defaults but 43% of those dated after month 36. Their last payment may be a settlement payment, so read the end of the default curves with care. [Notebook 04](../notebooks/04_vintage_survival.ipynb) repeats the timing without them, and the median default month stays at 17. `settled_flag` marks these loans.

## Loss

| Term | Definition |
|---|---|
| **Exposure at default (EAD)** | `funded_amnt - total_rec_prncp`: principal not repaid |
| **Net recovery** | `recoveries - collection_recovery_fee` |
| **Loss** (`realised_loss`) | EAD - net recovery. Zero for paid loans, blank for open loans |
| **Loss given default (LGD)** | Loss / EAD, as a share of dollars: 89.1% |
| **Loss rate** | Total loss / dollars lent, on loans with a known outcome: 7.03% |

From dollars lent to dollars lost, for the 82,728 defaults:

| Step | $ million |
|---|---|
| Lent | 1,013.9 |
| Principal repaid before default | -426.2 |
| **Still owed at default (EAD)** | **587.7** |
| Recovered, after collection fees | -64.1 |
| **Principal lost** | **523.6** |

Borrowers who defaulted still owed 58% of the loan on average, weighted by dollars.

- **Loss means principal only.** It leaves out unpaid interest. It also does not subtract the $143.8 million of interest these borrowers paid before defaulting, so it is not the lender's profit or loss.
- **Recoveries may be incomplete.** 18,365 defaults (22%) show nothing recovered. For recent ones, money may still come in.
- **Totals use exact values.** LGD per loan is limited to 0 to 1, but `realised_loss` is not, so dollar totals add up. On 41 loans more came back than was owed (up to $3,908 more), so their loss is below zero.

## Where the definitions live

| Place | What it holds |
|---|---|
| [src/config.py](../src/config.py) | Which statuses count as default, paid, open and late |
| `fact_loans` in the database | `loan_status`, `outcome`, `default_flag`, `censored_flag`, `late_flag`, `never_paid_flag`, `settled_flag`, `time_to_default_months`, `ead`, `net_recovery`, `lgd`, `realised_loss`, `out_prncp` |
| [sql/02_risk_definitions.sql](../sql/02_risk_definitions.sql) | The rates above, and six checks that `smoke_test.py` runs on all 2.26 million loans |
