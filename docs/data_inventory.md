# Data inventory

All files were retrieved on 2026-12-18. They are not stored in Git; `src/download.py` fetches the loan file and the FRED series.

## 1. LendingClub accepted loans (main dataset)

| Field | Value |
|---|---|
| Source | https://www.kaggle.com/datasets/wordsforthewise/lending-club |
| File | `data/raw/accepted_2007_to_2018Q4.csv.gz` |
| Licence | CC0 public domain, as stated on Kaggle |
| Version | Last updated on Kaggle in 2019 |
| Size | 392,582,231 bytes |
| SHA-256 | `55c16f75120f897683f02e7aabcf080d0e4a20c4832feb1d592cfa941bd62a2d` |
| Rows | 2,260,701: 2,260,668 loans and 33 title or total rows |
| Columns | 151, described in [data_dictionary.md](data_dictionary.md) |
| Issue dates | June 2007 to December 2018 |
| Payment data | Up to March 2019 |
| In scope | 589,635 loans (36-month, issued 2012 to 2015), of which 147 have no final outcome |

**Limitations**

- **Approved loans only.** Rejected applicants are not in the file, so results describe borrowers LendingClub accepted.
- **Not every LendingClub loan.** The file's own totals list a further $10.5 billion of loans that it does not include, next to $34.0 billion that it does.
- **No monthly payment history.** Each loan has one row with its latest state, so time to default is estimated from the last payment.
- **No charge-off date.**
- **Income is stated by the borrower** and often not verified.
- **Some credit-bureau columns start late.** 25 are empty for January to June 2012, and 17 columns known at issue have data only in 2015.
- **Bureau columns may be dated slightly after issue for 2012 and 2013.** Account ages run about 1 to 4 months past the issue date for loans issued from July 2012 to late 2013. The shift is about the same for good and defaulted loans. To reproduce: `python src/leakage_checks.py`.

## 2. FRED economic series

| Field | Value |
|---|---|
| Source | https://fred.stlouisfed.org/graph/fredgraph.csv?id=UNRATE,FEDFUNDS,CPIAUCSL,HPIPONM226S,USREC |
| File | `data/external/fred_national_monthly.csv` |
| SHA-256 | `3016c783d61744b36eb5c5bdaab4493b3cd14143818b9e6fcd5fd89d795c06ea` |
| Rows | 2,064 months; blank where a series has not started |

| Series | Meaning | Publisher | Months | Coverage | Last updated | Terms shown on FRED |
|---|---|---|---|---|---|---|
| [UNRATE](https://fred.stlouisfed.org/series/UNRATE) | Unemployment rate, seasonally adjusted | US Bureau of Labor Statistics | 946 | 1948-01 to 2026-11 | 2026-12-04 | Public domain, citation requested |
| [FEDFUNDS](https://fred.stlouisfed.org/series/FEDFUNDS) | Federal funds effective rate | Federal Reserve Board | 869 | 1954-07 to 2026-11 | 2026-12-01 | Public domain, citation requested |
| [CPIAUCSL](https://fred.stlouisfed.org/series/CPIAUCSL) | Consumer price index, seasonally adjusted | US Bureau of Labor Statistics | 958 | 1947-01 to 2026-11 | 2026-12-10 | Public domain, citation requested |
| [HPIPONM226S](https://fred.stlouisfed.org/series/HPIPONM226S) | US house price index for purchases, seasonally adjusted | US Federal Housing Finance Agency | 429 | 1991-01 to 2026-09 | See FRED | Public domain, citation requested |
| [USREC](https://fred.stlouisfed.org/series/USREC) | US recession months (1 = recession) | Federal Reserve Bank of St. Louis, from NBER dates | 2,064 | 1854-12 to 2026-11 | 2026-12-01 | Copyrighted, citation required |

**Limitations**

- **Figures can be revised.** A later download may differ slightly from this one.
- **House prices changed source.** The S&P index (`CSUSHPINSA`) used at first is copyrighted, so this public-domain index replaced it.

### State unemployment

| Field | Value |
|---|---|
| Source | FRED series named after each state, such as [CAUR](https://fred.stlouisfed.org/series/CAUR) for California |
| File | `data/external/fred_state_unemployment.csv` |
| SHA-256 | `cae361da2cbcf5f7820e6d36b0955ecd4aaa791ed9c308370101bfedd504f639` |
| Coverage | 50 states and Washington DC, monthly, 1976-01 to 2026-11, seasonally adjusted |
| Publisher and terms | US Bureau of Labor Statistics. Public domain, citation requested (checked for California and Washington DC) |

## 3. LendingClub data dictionary

| Field | Value |
|---|---|
| Source | `LCDataDictionary.xlsx` from https://www.kaggle.com/datasets/ethon0426/lending-club-20072020q1 |
| File | `data/external/lc_dictionary/LCDataDictionary.xlsx` (18,440 bytes) |
| Licence | Listed only as "other" on Kaggle |

Because the licence is unclear, the file is kept out of Git and the definitions in this project are paraphrased.
