-- The definitions of default, late and loss, as queries on the database.
-- Written up in docs/risk_definitions.md. Run by src/risk_definitions.py, which
-- also adds the view loans_scope (the cleaned file) for the timing query.

-- name: default_rate
-- Defaults divided by loans with a known outcome, by issue year
SELECT coalesce(year(issue_month)::VARCHAR, 'All')                    AS issue_year,
       count(*)                                                       AS loans,
       count(*) FILTER (default_flag)                                 AS defaults,
       count(*) FILTER (censored_flag)                                AS open_loans,
       round(100.0 * count(*) FILTER (default_flag)
             / count(*) FILTER (NOT censored_flag), 2)                AS default_rate_pct
FROM loans_in_scope
GROUP BY ROLLUP (year(issue_month))
ORDER BY issue_year;

-- name: default_rate_alternatives
-- How much the headline depends on the definition
WITH totals AS (
    SELECT count(*)                                                       AS loans,
           count(*) FILTER (NOT censored_flag)                            AS resolved,
           count(*) FILTER (default_flag)                                 AS defaults,
           count(*) FILTER (default_flag AND time_to_default_months <= 36) AS defaults_by_36,
           count(*) FILTER (loan_status = 'Late (31-120 days)')           AS late_31,
           count(*) FILTER (censored_flag)                                AS open_loans,
           sum(funded_amnt) FILTER (default_flag)                         AS default_dollars,
           sum(funded_amnt) FILTER (NOT censored_flag)                    AS resolved_dollars
    FROM loans_in_scope
)
SELECT * FROM (
    SELECT 1 AS n, 'Headline: defaults / loans with a known outcome' AS definition,
           round(100.0 * defaults / resolved, 2) AS rate_pct FROM totals
    UNION ALL SELECT 2, 'Also count loans 31 to 120 days late as defaults',
           round(100.0 * (defaults + late_31) / (resolved + late_31), 2) FROM totals
    UNION ALL SELECT 3, 'Count every open loan as a default',
           round(100.0 * (defaults + open_loans) / loans, 2) FROM totals
    UNION ALL SELECT 4, 'Only defaults up to month 36, over all loans',
           round(100.0 * defaults_by_36 / loans, 2) FROM totals
    UNION ALL SELECT 5, 'Weighted by dollars lent',
           round(100.0 * default_dollars / resolved_dollars, 2) FROM totals
) ORDER BY n;

-- name: late_rate
-- Open loans of every year and term, in March 2019. In scope only 147 are open.
SELECT coalesce(term_months::VARCHAR, 'All')                          AS term_months,
       count(*)                                                       AS open_loans,
       round(sum(out_prncp) / 1e6, 1)                                 AS owed_millions,
       round(100.0 * count(*) FILTER (late_flag) / count(*), 2)       AS late_16_plus_pct,
       round(100.0 * count(*) FILTER (loan_status = 'Late (31-120 days)') / count(*), 2) AS late_31_plus_pct,
       round(100.0 * sum(out_prncp) FILTER (loan_status = 'Late (31-120 days)')
             / sum(out_prncp), 2)                                     AS late_31_plus_balance_pct
FROM fact_loans
WHERE outcome = 'open'
GROUP BY ROLLUP (term_months)
ORDER BY term_months;

-- name: past_delinquency
-- delinq_2yrs describes the borrower before the loan, not this loan
SELECT delinq_2yrs > 0                                                AS late_in_2_years_before,
       count(*)                                                       AS loans,
       round(100.0 * count(*) FILTER (default_flag)
             / count(*) FILTER (NOT censored_flag), 2)                AS default_rate_pct
FROM loans_in_scope
GROUP BY ALL
ORDER BY late_in_2_years_before;

-- name: loss_bridge
-- From dollars lent to dollars lost, for defaulted loans
SELECT n, step, round(dollars / 1e6, 1) AS millions
FROM (
    SELECT sum(funded_amnt) AS lent, sum(total_rec_prncp) AS repaid, sum(ead) AS ead,
           sum(net_recovery) AS recovered, sum(realised_loss) AS lost
    FROM loans_in_scope WHERE default_flag
), LATERAL (VALUES (1, 'Lent to borrowers who defaulted', lent), (2, 'Principal repaid before default', -repaid),
                   (3, 'Still owed at default (EAD)', ead), (4, 'Recovered, after collection fees', -recovered),
                   (5, 'Principal lost', lost)) AS steps(n, step, dollars)
ORDER BY n;

-- name: loss_rates
SELECT round(100 * sum(ead) / sum(funded_amnt) FILTER (default_flag), 1)          AS ead_pct_of_loan,
       round(100 * (1 - sum(net_recovery) / sum(ead)), 1)                         AS lgd_pct,
       round(100 * sum(realised_loss) / sum(funded_amnt) FILTER (NOT censored_flag), 2) AS loss_rate_pct,
       count(*) FILTER (default_flag AND net_recovery = 0)                        AS defaults_nothing_recovered
FROM loans_in_scope;

-- name: timing
-- Is the last payment month a fair date for default? Compare it with the number of
-- instalments the money received would cover. A large gap means paying late or in part.
WITH defaults AS (
    SELECT debt_settlement_flag = 'Y' AS settled, time_to_default_months,
           months_to_last_payment - (total_rec_prncp + total_rec_int) / installment AS gap
    FROM loans_scope
    WHERE default_flag AND NOT never_paid_flag
)
SELECT CASE settled WHEN true THEN 'Debt settlement' WHEN false THEN 'No settlement' ELSE 'All' END AS defaults,
       count(*)                                                       AS loans,
       round(median(gap), 2)                                          AS median_gap_months,
       round(100.0 * count(*) FILTER (gap < 1.5) / count(*), 1)       AS within_1_5_months_pct,
       round(100.0 * count(*) FILTER (gap >= 3) / count(*), 1)        AS gap_3_plus_months_pct,
       count(*) FILTER (time_to_default_months > 36)                  AS after_month_36
FROM defaults
GROUP BY ROLLUP (settled)
ORDER BY defaults;

-- name: checks
-- Each row counts the loans that break a definition. All years and terms.
WITH results AS (
    SELECT 1 AS n, 'Late loan that is not open' AS check_name,
           count(*) FILTER (late_flag AND outcome <> 'open') AS failing FROM fact_loans
    UNION ALL SELECT 2, 'Paid or charged-off loan that still shows a balance',
           count(*) FILTER (loan_status IN ('Fully Paid', 'Charged Off') AND out_prncp <> 0) FROM fact_loans
    UNION ALL SELECT 3, 'Default where lent <> repaid + recovered + lost (over 1 cent)',
           count(*) FILTER (default_flag AND (realised_loss IS NULL
               OR abs(funded_amnt - total_rec_prncp - net_recovery - realised_loss) > 0.01)) FROM fact_loans
    UNION ALL SELECT 4, 'Paid loan with a loss, or open loan with a loss filled in',
           count(*) FILTER ((outcome = 'paid' AND realised_loss IS DISTINCT FROM 0)
               OR (outcome = 'open' AND realised_loss IS NOT NULL)) FROM fact_loans
    UNION ALL SELECT 5, 'Default without a default month, or the reverse',
           count(*) FILTER (default_flag <> (time_to_default_months IS NOT NULL)) FROM fact_loans
    UNION ALL SELECT 6, 'Default that never paid, not dated to month 1',
           count(*) FILTER (never_paid_flag AND time_to_default_months <> 1) FROM fact_loans
)
SELECT check_name, failing, CASE WHEN failing = 0 THEN 'PASS' ELSE 'FAIL' END AS result
FROM results
ORDER BY n;
