-- Does the risk table from 2012 to 2014 describe the loans of 2015? Each query reads the
-- tables and the view in sql/07_risk_scoring.sql and needs db.set_variables(). Charts are in
-- notebooks/06_risk_scoring.ipynb.
--
--   predicted  the average PD that the table gives to a group of loans
--   observed   the share of those loans that defaulted
--   gap        observed minus predicted, in percentage points. Above 0: the table was too low

-- name: risk_table
SELECT * FROM risk_table ORDER BY version, grade_group, fico_row, dti_start;

-- name: overall
SELECT version, count(*) AS loans, avg(pd_pct) AS predicted_pct, 100.0 * avg(default_flag::INT) AS observed_pct,
       ci_low(count(*) FILTER (default_flag), count(*))               AS ci_low_pct,
       ci_high(count(*) FILTER (default_flag), count(*))              AS ci_high_pct,
       100.0 * avg(default_flag::INT) - avg(pd_pct)                   AS gap_points
FROM scored_loans
WHERE issue_year = getvariable('backtest_year')
GROUP BY version ORDER BY version;

-- name: by_grade
SELECT grade_group, count(*) AS loans, avg(pd_pct) AS predicted_pct, 100.0 * avg(default_flag::INT) AS observed_pct,
       ci_low(count(*) FILTER (default_flag), count(*))               AS ci_low_pct,
       ci_high(count(*) FILTER (default_flag), count(*))              AS ci_high_pct,
       100.0 * avg(default_flag::INT) - avg(pd_pct)                   AS gap_points,
       100.0 * avg(default_flag::INT) / avg(pd_pct)                   AS observed_to_predicted
FROM scored_loans
WHERE version = 'With grade' AND issue_year = getvariable('backtest_year')
GROUP BY grade_group ORDER BY grade_group;

-- name: by_risk_level
-- Does a higher risk level still mean more defaults a year later?
SELECT version, risk_level, count(*) AS loans, avg(pd_pct) AS predicted_pct,
       100.0 * avg(default_flag::INT)                                 AS observed_pct,
       ci_low(count(*) FILTER (default_flag), count(*))               AS ci_low_pct,
       ci_high(count(*) FILTER (default_flag), count(*))              AS ci_high_pct,
       100.0 * count(*) / sum(count(*)) OVER (PARTITION BY version)   AS loan_share_pct,
       100.0 * count(*) FILTER (default_flag) / sum(count(*) FILTER (default_flag)) OVER (PARTITION BY version) AS default_share_pct
FROM scored_loans
WHERE issue_year = getvariable('backtest_year')
GROUP BY version, risk_level ORDER BY version, risk_level;

-- name: by_row
-- Each row of the table next to its 2015 loans
SELECT version, grade_group, fico_group, dti_group, r.base_loans, r.pd_pct, r.pd_low_pct, r.pd_high_pct,
       count(*) AS test_loans, count(*) FILTER (default_flag) AS test_defaults,
       100.0 * avg(default_flag::INT)                                 AS observed_pct,
       ci_low(count(*) FILTER (default_flag), count(*))               AS ci_low_pct,
       ci_high(count(*) FILTER (default_flag), count(*))              AS ci_high_pct
FROM scored_loans s
JOIN risk_table r USING (version, grade_group, fico_group, dti_group)
WHERE issue_year = getvariable('backtest_year')
GROUP BY ALL
ORDER BY version, r.pd_pct DESC;

-- name: drift
-- Why 2015 differs from 2012 to 2014. Different borrowers: the change in the average PD, with the PD of
-- each row held still. Same kind of borrower: what is left, so loans in the same row defaulting more.
WITH rates AS (
    SELECT version, CASE WHEN version = 'With grade' THEN grade_group END AS grade_group,
           100.0 * avg(default_flag::INT) FILTER (list_contains(getvariable('base_years'), issue_year)) AS base_pct,
           avg(pd_pct) FILTER (issue_year = getvariable('backtest_year')) AS predicted_pct,
           100.0 * avg(default_flag::INT) FILTER (issue_year = getvariable('backtest_year')) AS observed_pct
    FROM scored_loans
    GROUP BY GROUPING SETS ((version), (version, CASE WHEN version = 'With grade' THEN grade_group END))
)
SELECT DISTINCT version, coalesce(grade_group, 'All') AS grade_group, base_pct, observed_pct, observed_pct - base_pct AS change_points,
       predicted_pct - base_pct AS different_borrowers_points, observed_pct - predicted_pct AS same_kind_points
FROM rates
ORDER BY version, grade_group;

-- name: same_borrowers_grade
-- Did borrowers with the same credit score and debt-to-income get a better grade in 2015? Each year is
-- weighted to the 2015 mix of score and debt-to-income, so only the grades can differ
WITH cells AS (
    SELECT issue_year, fico_band, dti_band, count(*) AS loans, avg((grade IN ('A', 'B'))::INT) AS ab_share
    FROM scored_loans WHERE version = 'Without grade' GROUP BY ALL
), weights AS (
    SELECT fico_band, dti_band, loans AS weight FROM cells WHERE issue_year = getvariable('backtest_year')
)
SELECT issue_year, 100.0 * sum(ab_share * weight) / sum(weight) AS grade_a_or_b_pct
FROM cells JOIN weights USING (fico_band, dti_band)
GROUP BY issue_year ORDER BY issue_year;

-- name: adjustment
-- Multiply every PD by observed / predicted of the early 2015 loans, then check the later 2015 loans.
-- One factor for all loans is the main correction. One factor per grade is the comparison.
WITH test AS (
    SELECT version, coalesce(grade_group, 'All') AS grade_group, issue_month <= getvariable('adjust_end') AS early,
           count(*) AS loans, sum(pd_pct) AS pd_sum, count(*) FILTER (default_flag) AS defaults
    FROM scored_loans WHERE issue_year = getvariable('backtest_year')
    GROUP BY version, grade_group, early
), factors AS (
    SELECT *, 100.0 * sum(defaults) FILTER (early) OVER (PARTITION BY version)
                  / sum(pd_sum) FILTER (early) OVER (PARTITION BY version) AS one_factor,
           100.0 * sum(defaults) FILTER (early) OVER (PARTITION BY version, grade_group)
                  / sum(pd_sum) FILTER (early) OVER (PARTITION BY version, grade_group) AS grade_factor
    FROM test
)
SELECT version, CASE WHEN grouping(grade_group) = 1 THEN 'Total' ELSE grade_group END AS grade_group, sum(loans) AS loans,
       any_value(one_factor) AS one_factor, CASE WHEN grouping(grade_group) = 0 THEN any_value(grade_factor) END AS grade_factor,
       sum(pd_sum) / sum(loans)                                       AS unadjusted_pct,
       sum(pd_sum * one_factor) / sum(loans)                          AS one_factor_pct,
       sum(pd_sum * grade_factor) / sum(loans)                        AS grade_factor_pct,
       100.0 * sum(defaults) / sum(loans)                             AS observed_pct
FROM factors
WHERE NOT early
GROUP BY GROUPING SETS ((version), (version, grade_group))
ORDER BY version, grouping(grade_group), grade_group;

-- name: checks
WITH known AS (
    SELECT count(*) FILTER (list_contains(getvariable('base_years'), issue_year)) AS base_loans,
           count(*) FILTER (default_flag AND list_contains(getvariable('base_years'), issue_year)) AS base_defaults,
           count(*) FILTER (issue_year = getvariable('backtest_year') AND dti_band <> 'Unknown') AS test_loans
    FROM loan_details WHERE NOT censored_flag
), added AS (
    SELECT version, sum(base_loans) AS base_loans, sum(base_defaults) AS base_defaults, min(base_loans) AS smallest
    FROM risk_table GROUP BY version
), scored AS (
    SELECT version, count(*) FILTER (issue_year = getvariable('backtest_year')) AS test_loans,
           avg(pd_pct / 100 - default_flag::INT) FILTER (list_contains(getvariable('base_years'), issue_year)) AS base_gap
    FROM scored_loans GROUP BY version
)
SELECT version || ': rows add up to the 2012 to 2014 loans'           AS check_name,
       CASE WHEN a.base_loans = k.base_loans AND a.base_defaults = k.base_defaults THEN 'PASS' ELSE 'FAIL' END AS result
FROM added a, known k
UNION ALL SELECT version || ': every row has enough loans',
       CASE WHEN smallest >= getvariable('min_segment_loans') THEN 'PASS' ELSE 'FAIL' END FROM added
UNION ALL SELECT version || ': every 2015 loan with a known debt-to-income is scored once',
       CASE WHEN s.test_loans = k.test_loans THEN 'PASS' ELSE 'FAIL' END FROM scored s, known k
UNION ALL SELECT version || ': PDs reproduce the 2012 to 2014 default rate',
       CASE WHEN abs(base_gap) < 1e-9 THEN 'PASS' ELSE 'FAIL' END FROM scored
ORDER BY check_name;
