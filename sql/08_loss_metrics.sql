-- How much money is lost, and could past loans have told us? Each query reads the tables and
-- the view in sql/08_expected_loss.sql and needs db.set_variables(). Charts are in
-- notebooks/07_expected_loss.ipynb.
--
--   expected  dollars the past rates say will be lost
--   actual    dollars that were lost (principal, after recoveries and collection fees)
--   gap       expected / actual - 1, in percent. Below 0: the estimate was too low

-- name: ingredients
-- The three rates by grade, and what they multiply to
SELECT r.grade_group, t.pd_2012_2014_pct, f.grade_factor, 100 * r.ead_share AS ead_share_pct, 100 * r.lgd AS lgd_pct, r.base_defaults
FROM loss_rates r
JOIN pd_factors f USING (grade_group)
JOIN (SELECT grade_group, 100.0 * sum(base_defaults) / sum(base_loans) AS pd_2012_2014_pct
      FROM risk_table WHERE version = 'With grade' GROUP BY ALL) t USING (grade_group)
ORDER BY grade_group;

-- name: by_year
-- Do the two dollar rates hold still over the years?
SELECT issue_year, 100.0 * avg(default_flag::INT)                     AS default_rate_pct,
       100 * sum(ead) / sum(funded_amnt) FILTER (default_flag)        AS ead_share_pct,
       100 * sum(realised_loss) / sum(ead)                            AS lgd_pct,
       100 * sum(realised_loss) / sum(funded_amnt)                    AS loss_rate_pct,
       sum(realised_loss) / 1e6                                       AS lost_millions
FROM loan_details
WHERE NOT censored_flag
GROUP BY issue_year ORDER BY issue_year;

-- name: backtest
-- Expected and actual dollars on the test loans, without a correction, with one, and with one per grade
SELECT coalesce(grade_group, 'Total') AS grade_group, count(*) AS loans, sum(funded_amnt) / 1e6 AS lent_millions,
       sum(expected_loss_uncorrected) / 1e6                           AS uncorrected_millions,
       sum(expected_loss_one_factor) / 1e6                            AS one_factor_millions,
       sum(expected_loss) / 1e6                                       AS expected_millions,
       sum(realised_loss) / 1e6                                       AS actual_millions,
       100 * (sum(expected_loss_uncorrected) / sum(realised_loss) - 1) AS uncorrected_gap_pct,
       100 * (sum(expected_loss_one_factor) / sum(realised_loss) - 1) AS one_factor_gap_pct,
       100 * (sum(expected_loss) / sum(realised_loss) - 1)            AS gap_pct
FROM loan_losses
WHERE period LIKE '3%'
GROUP BY ROLLUP (grade_group)
ORDER BY grouping(grade_group), grade_group;

-- name: bridge
-- From the first estimate to the actual loss of the test loans. First the correction, then what really
-- happened is swapped in, one rate at a time. The steps add up. Their sizes depend a little on the order
WITH grades AS (
    SELECT grade_group, any_value(ead_share) AS e, any_value(lgd) AS l,
           sum(expected_loss_uncorrected) AS first, sum(expected_loss) AS corrected, sum(pd * funded_amnt) AS expected_bad,
           coalesce(sum(funded_amnt) FILTER (default_flag), 0) AS bad, sum(owed_at_default) AS owed, sum(realised_loss) AS lost
    FROM loan_losses WHERE period LIKE '3%' GROUP BY grade_group
), totals AS (
    SELECT sum(first) AS first, sum(corrected - first) AS correction, sum((bad - expected_bad) * e * l) AS more_defaults,
           sum((owed - bad * e) * l) AS owed_more, sum(lost - owed * l) AS recovered_less, sum(lost) AS lost
    FROM grades
)
SELECT n, step, dollars / 1e6 AS millions
FROM totals, LATERAL (VALUES (1, 'Expected from 2012 to 2014 rates', first), (2, 'Correction for each grade', correction),
                             (3, 'More dollars in default', more_defaults), (4, 'More still owed at default', owed_more),
                             (5, 'Less recovered', recovered_less), (6, 'Actual loss', lost)) AS steps(n, step, dollars)
ORDER BY n;

-- name: by_segment
-- The expected loss table: every loan issued in 2015, with the corrected rates. The actual loss is next
-- to it, but only the late 2015 loans are a fair test
WITH groups AS (
    UNPIVOT (SELECT loan_id, funded_amnt, pd, default_flag, expected_loss, realised_loss, grade_group AS "Grade",
                    fico_band AS "Credit score", dti_band AS "Debt-to-income", risk_level AS "Risk level"
             FROM loan_losses WHERE issue_year = getvariable('backtest_year'))
    ON "Grade", "Credit score", "Debt-to-income", "Risk level" INTO NAME dimension VALUE segment
)
SELECT dimension, segment, count(*) AS loans, sum(funded_amnt) / 1e6 AS lent_millions, 100 * avg(pd) AS pd_pct,
       sum(expected_loss) / 1e6                                       AS expected_millions,
       100 * sum(expected_loss) / sum(funded_amnt)                    AS expected_loss_rate_pct,
       100 * sum(funded_amnt) / sum(sum(funded_amnt)) OVER (PARTITION BY dimension)     AS lent_share_pct,
       100 * sum(expected_loss) / sum(sum(expected_loss)) OVER (PARTITION BY dimension) AS loss_share_pct,
       sum(realised_loss) / 1e6                                       AS actual_millions,
       100 * sum(realised_loss) / sum(funded_amnt)                    AS actual_loss_rate_pct
FROM groups
GROUP BY dimension, segment
ORDER BY dimension, segment;

-- name: backtest_segments
-- The same groups on the test loans only
WITH groups AS (
    UNPIVOT (SELECT loan_id, expected_loss, expected_loss_uncorrected, realised_loss, grade_group AS "Grade",
                    fico_band AS "Credit score", dti_band AS "Debt-to-income", risk_level AS "Risk level"
             FROM loan_losses WHERE period LIKE '3%')
    ON "Grade", "Credit score", "Debt-to-income", "Risk level" INTO NAME dimension VALUE segment
)
SELECT dimension, segment, count(*) AS loans, sum(expected_loss) / 1e6 AS expected_millions, sum(realised_loss) / 1e6 AS actual_millions,
       100 * (sum(expected_loss_uncorrected) / sum(realised_loss) - 1) AS uncorrected_gap_pct,
       100 * (sum(expected_loss) / sum(realised_loss) - 1)            AS gap_pct
FROM groups GROUP BY dimension, segment ORDER BY dimension, segment;

-- name: nothing_recovered
-- Defaults with no recovery on file. If that only means "not yet", the loss is overstated.
-- lgd_if_like_others gives those loans the recovery rate of the defaults that did recover something
SELECT coalesce(issue_year::VARCHAR, 'All') AS issue_year, count(*) AS defaults,
       100.0 * count(*) FILTER (net_recovery = 0) / count(*)          AS nothing_recovered_pct,
       100 * sum(realised_loss) / sum(ead)                            AS lgd_pct,
       100 * sum(realised_loss) FILTER (net_recovery <> 0) / sum(ead) FILTER (net_recovery <> 0) AS lgd_if_like_others_pct,
       sum(realised_loss) / 1e6                                       AS lost_millions,
       sum(ead) * sum(realised_loss) FILTER (net_recovery <> 0) / sum(ead) FILTER (net_recovery <> 0) / 1e6 AS lost_if_like_others_millions
FROM loan_details WHERE default_flag
GROUP BY ROLLUP (issue_year) ORDER BY issue_year;

-- name: recovery_by_last_payment
-- Are the blanks simply the newest defaults?
SELECT year(issue_month + to_months(time_to_default_months)) AS default_year, count(*) AS defaults,
       100.0 * count(*) FILTER (net_recovery = 0) / count(*)          AS nothing_recovered_pct,
       100 * sum(realised_loss) / sum(ead)                            AS lgd_pct
FROM loan_details WHERE default_flag
GROUP BY ALL ORDER BY default_year;

-- name: lgd_per_loan
-- The per-loan LGD is limited to 0 to 1 and blank when nothing was owed. Does that change the headline?
SELECT 100 * sum(realised_loss) / sum(ead)                            AS lgd_pct,
       100 * sum(lgd * ead) / sum(ead) FILTER (lgd IS NOT NULL)       AS lgd_limited_pct,
       100 * avg(lgd)                                                 AS lgd_average_loan_pct,
       count(*) FILTER (net_recovery > ead)                           AS recovered_more_than_owed,
       count(*) FILTER (ead = 0)                                      AS nothing_owed
FROM loan_details WHERE default_flag;

-- name: resample_groups
-- The inputs of the three rates and of the test, for the range in the notebook. Identical loans are counted
-- together, and amounts are kept only where the estimate uses them, so that redrawing the loans is fast
SELECT left(period, 1)::INT AS period, grade_group, fico_group, dti_group, default_flag,
       CASE WHEN period LIKE '3%' OR (period LIKE '1%' AND default_flag) THEN funded_amnt ELSE 0 END AS lent,
       CASE WHEN period LIKE '2%' THEN 0 ELSE realised_loss END       AS lost,
       count(*)                                                       AS loans
FROM loan_losses
GROUP BY ALL
ORDER BY ALL;

-- name: checks
WITH scored AS (
    SELECT count(*) AS loans, sum(realised_loss) AS lost, count(*) FILTER (expected_loss IS NULL OR expected_loss < 0
           OR expected_loss > funded_amnt) AS impossible,
           sum(pd) FILTER (period LIKE '2%') - count(*) FILTER (default_flag AND period LIKE '2%') AS early_gap
    FROM loan_losses
), known AS (
    SELECT count(*) AS loans, sum(realised_loss) AS lost FROM loan_details
    WHERE NOT censored_flag AND dti_band <> 'Unknown'
), base AS (
    SELECT sum(r.ead_share * r.lgd * b.lent) AS rebuilt, sum(b.lost) AS lost
    FROM loss_rates r JOIN (SELECT grade_group, sum(funded_amnt) AS lent, sum(realised_loss) AS lost FROM loan_losses
                            WHERE default_flag AND period LIKE '1%' GROUP BY ALL) b USING (grade_group)
)
SELECT 'Every loan that can be scored has one expected loss' AS check_name,
       CASE WHEN s.loans = k.loans THEN 'PASS' ELSE 'FAIL' END AS result FROM scored s, known k
UNION ALL SELECT 'Actual losses add up to the database',
       CASE WHEN abs(s.lost - k.lost) < 1 THEN 'PASS' ELSE 'FAIL' END FROM scored s, known k
UNION ALL SELECT 'No expected loss is negative or above the loan', CASE WHEN impossible = 0 THEN 'PASS' ELSE 'FAIL' END FROM scored
UNION ALL SELECT 'Corrected PDs reproduce the early 2015 defaults', CASE WHEN abs(early_gap) < 0.01 THEN 'PASS' ELSE 'FAIL' END FROM scored
UNION ALL SELECT 'Share owed x LGD reproduces the 2012 to 2014 losses', CASE WHEN abs(rebuilt - lost) < 1 THEN 'PASS' ELSE 'FAIL' END FROM base
ORDER BY check_name;
