-- Did the economy matter, and what would a downturn cost? Each query reads the tables and the
-- view in sql/09_scenarios.sql and needs db.set_variables(). Charts are in notebooks/08_scenarios.ipynb.

-- name: by_quarter
-- The US economy when the loans were issued, and how many of them defaulted later
SELECT issue_quarter, count(*) AS resolved, 100.0 * avg(default_flag::INT) AS default_rate_pct,
       ci_low(count(*) FILTER (default_flag), count(*)) AS ci_low_pct, ci_high(count(*) FILTER (default_flag), count(*)) AS ci_high_pct,
       avg(unemployment_rate) AS unemployment_pct, avg(fed_funds_rate) AS fed_funds_pct, avg(int_rate) AS loan_rate_pct
FROM loan_details JOIN econ_monthly ON month = issue_month
WHERE NOT censored_flag
GROUP BY issue_quarter ORDER BY issue_quarter;

-- name: state_years
-- States with enough loans, each compared with the other states of the same issue year.
-- more_defaults_pct   defaults above or below those of US loans of the same sub-grade and year
-- extra_*             unemployment above or below the average loan of that year, in points
WITH enough AS (
    SELECT *, 100 * (defaults / same_grade_defaults - 1) AS more_defaults_pct, 100.0 * defaults / resolved AS default_rate_pct
    FROM state_economy WHERE resolved >= getvariable('min_segment_loans')
)
SELECT issue_year, state_code, state_name, resolved, default_rate_pct, more_defaults_pct, unemployment_at_issue, unemployment_during_loan,
       unemployment_at_issue - sum(unemployment_at_issue * resolved) OVER y / sum(resolved) OVER y       AS extra_at_issue,
       unemployment_during_loan - sum(unemployment_during_loan * resolved) OVER y / sum(resolved) OVER y AS extra_during_loan,
       more_defaults_pct - sum(more_defaults_pct * resolved) OVER y / sum(resolved) OVER y               AS extra_defaults_pct
FROM enough
WINDOW y AS (PARTITION BY issue_year)
ORDER BY issue_year, state_code;

-- name: old_loans
-- 36-month loans from before the scope, some of which lived through the 2008-09 recession. Each is compared
-- with 2012 to 2014 loans with the same credit score and debt-to-income (the risk table without grade).
-- Loans that did not meet the credit policy are left out, as everywhere else
SELECT year(l.issue_month) AS issue_year, count(*) AS resolved, count(*) FILTER (l.default_flag) AS defaults,
       100.0 * avg(l.default_flag::INT)                               AS default_rate_pct,
       avg(t.pd_pct)                                                  AS similar_loans_pct,
       100 * (100 * avg(l.default_flag::INT) / avg(t.pd_pct) - 1)     AS more_defaults_pct,
       100 * (ci_low(count(*) FILTER (l.default_flag), count(*)) / avg(t.pd_pct) - 1)  AS low_pct,
       100 * (ci_high(count(*) FILTER (l.default_flag), count(*)) / avg(t.pd_pct) - 1) AS high_pct
FROM fact_loans l
JOIN dim_grade g USING (sub_grade)
JOIN risk_lookup k ON k.version = 'Without grade' AND k.grade = g.grade AND k.fico_band = l.fico_band AND k.dti_band = l.dti_band
JOIN risk_table t ON t.version = k.version AND t.grade_group = k.grade_group AND t.fico_group = k.fico_group AND t.dti_group = k.dti_group
WHERE l.term_months = getvariable('term_months') AND NOT l.censored_flag AND NOT l.outside_credit_policy
  AND l.issue_month <= getvariable('issue_end')
GROUP BY ALL ORDER BY issue_year;

-- name: scenario_table
-- The total, and two ways the scenarios could be too mild:
--   if_test_gap_repeats  each grade is raised by the gap found on the late 2015 loans (08_loss_metrics.sql)
--   if_nothing_recovered no money comes back after a default
WITH gap AS (
    SELECT grade_group, sum(realised_loss) / sum(expected_loss) AS too_low
    FROM loan_losses WHERE period LIKE '3%' GROUP BY grade_group
), grades AS (
    SELECT s.place, sum(s.expected_loss * g.too_low) AS raised, sum(s.expected_loss / r.lgd) AS unrecovered
    FROM scenario_losses s JOIN gap g ON g.grade_group = s.segment JOIN loss_rates r ON r.grade_group = s.segment
    WHERE s.dimension = 'Grade' GROUP BY s.place
)
SELECT scenario, pd_increase_pct, pd_pct, expected_loss / 1e6 AS expected_millions,
       (expected_loss - first_value(expected_loss) OVER (ORDER BY place)) / 1e6 AS extra_millions,
       expected_loss_rate_pct, raised / 1e6 AS if_test_gap_repeats_millions, unrecovered / 1e6 AS if_nothing_recovered_millions,
       actual_loss / 1e6 AS actual_millions
FROM scenario_losses JOIN grades USING (place)
WHERE dimension = 'All' ORDER BY place;

-- name: scenario_segments
SELECT dimension, segment, any_value(loans) AS loans, any_value(lent) / 1e6 AS lent_millions,
       sum(expected_loss) FILTER (scenario = 'Baseline') / 1e6        AS baseline_millions,
       sum(expected_loss) FILTER (scenario = 'Adverse') / 1e6         AS adverse_millions,
       sum(expected_loss) FILTER (scenario = 'Severe') / 1e6          AS severe_millions,
       sum(expected_loss_rate_pct) FILTER (scenario = 'Baseline')     AS baseline_rate_pct,
       sum(expected_loss_rate_pct) FILTER (scenario = 'Adverse')      AS adverse_rate_pct,
       sum(expected_loss_rate_pct) FILTER (scenario = 'Severe')       AS severe_rate_pct
FROM scenario_losses WHERE dimension <> 'All'
GROUP BY dimension, segment ORDER BY dimension, segment;

-- name: margin
-- What the 2015 loans really earned: interest received minus losses, per $100 lent. Then the same if more
-- dollars had gone into default, with the new defaults paying and losing like the real ones.
-- break_even_pct is the rise in defaults at which interest only just covers the losses. Below 0: it already did not
WITH dollars AS (
    SELECT coalesce(CASE WHEN grade IN ('F', 'G') THEN 'F-G' ELSE grade END, 'Total') AS grade_group,
           sum(funded_amnt) AS lent, sum(funded_amnt) FILTER (default_flag) AS bad,
           sum(total_rec_int) FILTER (NOT default_flag) / sum(funded_amnt) FILTER (NOT default_flag) AS paid_earns,
           (sum(realised_loss) - sum(total_rec_int) FILTER (default_flag)) / sum(funded_amnt) FILTER (default_flag) AS default_costs
    FROM loan_details
    WHERE NOT censored_flag AND issue_year = getvariable('backtest_year')
    GROUP BY ROLLUP (CASE WHEN grade IN ('F', 'G') THEN 'F-G' ELSE grade END)
), rise AS (
    SELECT 1 + max(pd_increase_pct) FILTER (scenario = 'Adverse') / 100 AS adverse,
           1 + max(pd_increase_pct) FILTER (scenario = 'Severe') / 100 AS severe FROM scenarios
)
SELECT grade_group, 100 * bad / lent AS default_dollars_pct, 100 * paid_earns AS paid_earns_pct, 100 * default_costs AS default_costs_pct,
       100 * (paid_earns - bad / lent * (paid_earns + default_costs))        AS margin_pct,
       100 * (paid_earns - rise.adverse * bad / lent * (paid_earns + default_costs)) AS adverse_margin_pct,
       100 * (paid_earns - rise.severe * bad / lent * (paid_earns + default_costs))  AS severe_margin_pct,
       100 * (paid_earns / (bad / lent * (paid_earns + default_costs)) - 1)  AS break_even_pct
FROM dollars, rise ORDER BY grade_group = 'Total', grade_group;

-- name: checks
WITH base AS (
    SELECT sum(expected_loss) AS expected, count(*) AS loans FROM loan_losses WHERE issue_year = getvariable('backtest_year')
), sums AS (
    SELECT dimension, scenario, sum(expected_loss) AS expected, sum(loans) AS loans FROM scenario_losses GROUP BY ALL
), totals AS (
    SELECT * FROM sums WHERE dimension = 'All'
), states AS (
    SELECT issue_year, sum(defaults) AS defaults, sum(same_grade_defaults) AS expected, sum(resolved) AS resolved,
           count(*) FILTER (unemployment_during_loan IS NULL) AS blanks
    FROM state_economy GROUP BY issue_year
)
SELECT 'The baseline is the corrected expected loss' AS check_name,
       CASE WHEN abs(t.expected - b.expected) < 1 AND t.loans = b.loans THEN 'PASS' ELSE 'FAIL' END AS result
FROM totals t, base b WHERE t.scenario = 'Baseline'
UNION ALL SELECT 'Every way of grouping the loans gives the same total',
       CASE WHEN max(abs(s.expected - t.expected)) < 1 AND max(abs(s.loans - t.loans)) = 0 THEN 'PASS' ELSE 'FAIL' END
       FROM sums s JOIN totals t USING (scenario)
UNION ALL SELECT 'No chance of default had to be capped at 100%',
       CASE WHEN max(abs(t.expected / b.expected - 1 - s.pd_increase_pct / 100)) < 1e-9 THEN 'PASS' ELSE 'FAIL' END
       FROM totals t JOIN scenarios s USING (scenario), base b
UNION ALL SELECT 'State rows hold every loan with a known outcome',
       CASE WHEN sum(resolved) = (SELECT count(*) FROM loan_details WHERE NOT censored_flag) AND sum(blanks) = 0
            THEN 'PASS' ELSE 'FAIL' END FROM states
UNION ALL SELECT 'Same-grade defaults add up to the real ones each year',
       CASE WHEN max(abs(defaults - expected)) < 0.01 THEN 'PASS' ELSE 'FAIL' END FROM states
ORDER BY check_name;
