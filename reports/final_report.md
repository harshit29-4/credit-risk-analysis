# Credit risk analysis: final report

Which borrowers drive the losses on LendingClub's 36-month loans, and what should a lender change? This report covers 589,635 loans issued 2012 to 2015, worth $7.45 billion, with payments followed to March 2019.

**The answer in three sentences.** One in seven borrowers defaulted, and 7 cents of every dollar lent was lost. Risk rose from 2013 to 2015 while prices fell, so by 2015 the weak grades earned almost nothing after losses. The better response is to reprice and monitor, not to decline whole groups.

## Key insights

### 1. The same grade became a riskier loan

**Grade E: 23.3% of 2013 loans defaulted, and 32.8% of 2015 loans.** LendingClub grades each loan from A (safest) to G. Every grade got riskier between 2013 and 2015. A different mix of grades does not explain it: with the 2013 mix, the 2015 default rate would have been higher still (15.6% instead of 14.9%).

**What it means:** a grade is not a fixed measure of risk. Compare grades within one issue year.

![Default rate by grade and issue year](figures/05_grade_drift.png)

### 2. Prices moved the wrong way

**Grade E: interest minus losses fell from 12.1% to 1.6% of the money lent.** The average rate on grade E went from 21.6% to 19.1% while its defaults rose. Grade F went below zero. At 2013 margins, grades D and E from 2015 would have left about $43 million more.

**What it means:** by 2015 the lender was taking more risk in the weak grades for almost no extra return, before fees and funding costs.

![Interest minus losses by grade, 2013 and 2015](figures/06_margin_by_grade.png)

### 3. The middle grades lose the most money

**Grades C and D: 37% of the money lent, 55% of the losses.** Grades E to G have the highest default rates but are only 4% of this lending. They are a bigger part of 60-month loans, which this report leaves out: with those included, they are about 14%.

**What it means:** cutting losses by a tenth in grades C and D would have saved about $29 million. The same cut in grades F and G would have saved $1 million.

![Share of dollars lent and lost by grade](figures/04_lent_vs_lost.png)

### 4. Three overlapping groups deserve a closer look

**Loans that match at least two of the three: 27% of loans, 38% of defaults.** The groups are credit scores of 660 to 679, renters, and incomes under $40,000. Each one stays riskier when the other factors are held equal. Loans that match none default at 9.4%, and loans that match all three at 23.5%.

**What it means:** look at combinations, not single facts. Small business loans have the highest rate (22.5%) but cause under 2% of defaults.

![Default rate against number of defaults, by group](figures/22_rate_vs_count.png)

### 5. The warning signs came early

**By month 12, 4.7% of 2015 loans had defaulted, against 3.8% of 2013 loans.** 2013 was the best year, not the normal one: 2012 loans stood at 4.6%, close to 2015, although fewer of them defaulted in the end (13.6% against 14.9%). For loans from the third quarter of 2016 it was 6.0%. Half of all defaults happen by month 17. The first year brings 31% of defaults but 45% of the losses, because early defaulters still owe most of the loan.

**What it means:** a lender does not have to wait three years to see a problem. Defaults by month 12 show it.

![Share of loans defaulted by age and issue quarter](figures/13_same_age.png)

### 6. Past default rates rank borrowers well, but the level goes out of date

**Predicted for 2015: 13.2%. Observed: 14.9%.** The prediction is a simple table of past default rates by grade, credit score and debt-to-income. Each step up in risk also defaulted more in 2015. The level was too low, mostly in the weak grades. With a correction for each grade, expected losses for late 2015 came within 5.3% of the real total ($147.8 million against $156.1 million).

**What it means:** the table is useful for sorting borrowers, but needs regular updates before it is used to set prices or budgets.

![Predicted and observed default rate of 2015 loans by grade](figures/25_backtest_by_grade.png)

### 7. Weak grades have little room for a downturn

**Grade E breaks even at 7% more defaults, and grade D at 27%.** If 25% more borrowers defaulted, expected losses on the 2015 loans would rise by $66 million, to $329 million. With 50% more they would rise by $132 million, to $395 million. These increases are assumptions, because the period had no recession. For comparison, loans issued in 2009 and 2008 defaulted 30% and 52% more often than similar loans from 2012 to 2014.

**What it means:** prices on D and E should leave a buffer.

![Interest minus losses by grade, with more defaults](figures/33_margin_under_stress.png)

## Recommendations

These are judgements built on the findings, not tested results.

| # | Recommendation | Why | Main assumption |
|---|---|---|---|
| 1 | **Reprice grades D and E.** | Their margin fell from about 12% to 4.5% and 1.6%. | Enough borrowers accept a higher rate, and it does not cause many more defaults. |
| 2 | **Pause grades F and G at 2015 prices.** | Their 2015 loans lost 3.1% of the money lent after interest. They were under 1% of lending. | Prices stay where they were. Over all four years together, these grades did cover their losses. |
| 3 | **Review loan size and price for borrowers who match two or more of the three groups.** | They hold 38% of defaults. | Smaller loans reduce losses. This needs a test. |
| 4 | **Track defaults by month 12, and update risk rates by grade every quarter.** | The rise was visible in the first year. | A bad first year still points to a bad final result, as it did for 2013 and 2015 loans. The link is not exact: 2012 loans started almost as badly as 2015 loans and ended better. |
| 5 | **Do not use a blanket cut-off.** | See the table below. | Funding costs the lender less than about 5% a year. |

### Why not simply decline the riskiest loans?

Declining a loan avoids its loss but also gives up its interest. The table replays the loans from 2012 to 2015 under stricter limits.

| Policy | Loans declined | Loss avoided | Interest given up | Net effect |
|---|---|---|---|---|
| Accept grades A to E only | 0.8% | $10M | $13M | -$2M |
| Accept grades A to D only | 4.2% | $54M | $70M | -$16M |
| Debt-to-income up to 30% | 8.2% | $58M | $96M | -$38M |
| Grades A to D, and debt-to-income up to 30% | 11.8% | $103M | $156M | -$53M |
| Decline anyone in two or more of the three groups | 27.2% | $159M | $262M | -$103M |

None of these limits would have paid for itself on past loans. This is not a forecast, and it leaves out fees and funding costs.

**When would a cut-off pay off?** When the lender's money is expensive enough. The loans declined by the strictest grade and debt-to-income limits (A to D, up to 30%) earned $53 million more than they lost. Spread over the balance borrowers owed each year, that is about 5.2% a year. If funding costs more than that, declining them would have been better. For the other four limits the break-even is between 4.4% and 5.4%. The balance is estimated from the interest each loan paid and its rate.

The what-if page of the dashboard lets you try other limits.

## Fairness

The data has no protected attributes such as race, sex or age, so this project **cannot show whether lending was fair**. In the United States, the Equal Credit Opportunity Act bans discrimination in credit, and a neutral-looking rule can still raise concerns if it affects protected groups more. Three points matter here:

- **Location was not used to score risk.** State and zip code can stand in for race or ethnicity. They are left out of the risk table and the shortlist.
- **States still differ after allowing for grade, credit score and debt-to-income.** The four regions are within about half a point of what the risk table expects. Single states vary more: Nevada defaulted 2.6 points more than expected, and New Hampshire 4.4 points less. The data does not say why, and it is not a reason to price by state.
- **Renting and income can also act as stand-ins.** Any rule based on the three groups in insight 4 needs a compliance review first.

## Method

1. **Data.** LendingClub's accepted loans from Kaggle (2.26 million, public domain) and US economic series from FRED.
2. **Scope.** 36-month loans issued 2012 to 2015. They have reached the end of their term, so all but 147 outcomes are known.
3. **No hindsight.** All 151 columns were tagged as known at issue or only known later. Later columns were kept out of every risk comparison.
4. **Analysis.** Most of the work is SQL in DuckDB, with each rate defined once. Python was used for the statistics and charts: confidence intervals, significance tests, survival curves and one logistic regression.
5. **Expected loss.** Chance of default × amount lent × share still owed × share not recovered. Borrowers who defaulted still owed 58% of the loan on average, and 89% of that was never recovered.
6. **Testing.** Rates came from 2012 to 2014 loans, the correction from early 2015, and the test from late 2015.

### Targets set at the start

| Target | Result |
|---|---|
| Default rate by grade with 95% confidence intervals | **Met** |
| Gap between predicted and observed 2015 rates shown for every grade | **Met** |
| Corrected total within 1 point of the observed rate, on loans not used for the correction | **Met:** 14.6% against 14.7% |
| Expected loss within 10% of the real loss | **Met in total:** 5.3% too low. Not met for grades D and E (11% too low) or F and G (18% too low). |
| Dashboard and written report delivered | **Met** |

## Limits

- **Approved loans only.** Nothing here describes rejected applicants.
- **Associations, not causes.** The data shows who defaulted more, not why.
- **Margin is not profit.** It is interest minus lost principal, before fees, funding costs and the time value of money.
- **Default dates are estimates.** There is no monthly payment history, so a default is dated to the first missed instalment after the last payment.
- **No recession in the period.** The stress levels are assumptions.
- **A test of stability, not of a live system.** A lender in 2015 could not have had these rates, because the 2014 loans were still running.
- **Old data.** LendingClub no longer lends this way, so the findings describe that market.

## What to do next

1. Test higher rates on a small share of new grade D and E loans, and measure both acceptance and defaults.
2. Find out why similar borrowers defaulted more in 2015. This needs data on their other debts after the loan was issued.
3. Repeat the analysis with loans up to 2020, to compare the stress scenarios with a real shock.

## Where to find more

| Topic | Place |
|---|---|
| One-page summary for decision makers | [decision_memo.md](decision_memo.md) |
| Dashboard pages | [dashboard.pdf](dashboard.pdf) |
| Full analysis, step by step | [notebooks/](../notebooks/) |
| Figures quoted here | [sql/11_report_metrics.sql](../sql/11_report_metrics.sql), run with `python src/report_numbers.py` |
| Definitions of default, late and loss | [risk_definitions.md](../docs/risk_definitions.md) |
