-- The figures quoted in reports/ and at the top of README.md, and the fairness check by place.
-- Run with: python src/report_numbers.py

-- name: headline
SELECT loans, defaults, default_rate_pct, ci_low_pct, ci_high_pct, lent / 1e6 AS lent_millions, lost / 1e6 AS lost_millions,
       loss_rate_pct, margin_pct
FROM segment_metrics WHERE dimension = 'All' AND issue_year IS NULL;

-- name: by_year
SELECT issue_year, loans, default_rate_pct, avg_int_rate_pct, loss_rate_pct, margin_pct
FROM segment_metrics WHERE dimension = 'All' AND issue_year IS NOT NULL ORDER BY issue_year;

-- name: grade_shares
SELECT segment AS grade, loans, default_rate_pct, 100 * lent / sum(lent) OVER () AS lent_share_pct,
       100 * lost / sum(lost) OVER () AS lost_share_pct, lost / 1e6 AS lost_millions, margin_pct
FROM segment_metrics WHERE dimension = 'Grade' AND issue_year IS NULL ORDER BY grade;

-- name: grade_shares_both_terms
-- Grades E to G as a share of the money lent, with and without the 60-month loans
SELECT coalesce(term_months::VARCHAR, 'Both') AS term_months, 100 * sum(funded_amnt) FILTER (grade > 'D') / sum(funded_amnt) AS e_to_g_lent_share_pct
FROM cohort_loans WHERE issue_year BETWEEN 2012 AND 2015 GROUP BY ROLLUP (term_months) ORDER BY term_months;

-- name: grade_years
-- Default rate with its 95% range, contract rate and margin by grade, 2013 against 2015
SELECT segment AS grade, issue_year, resolved, lent / 1e6 AS lent_millions, default_rate_pct, ci_low_pct, ci_high_pct,
       avg_int_rate_pct, interest_pct, loss_rate_pct, margin_pct
FROM segment_metrics WHERE dimension = 'Grade' AND issue_year IN (2013, 2015) ORDER BY grade, issue_year;

-- name: policy
-- The what-if page in numbers: loans outside each limit, the loss avoided and the interest given up
WITH loans AS (
    SELECT l.*, funded_amnt AS lent FROM loan_details l WHERE NOT censored_flag
), policies AS (
    SELECT 'Grades A to E' AS policy, loan_id FROM loans WHERE grade > 'E'
    UNION ALL SELECT 'Grades A to D', loan_id FROM loans WHERE grade > 'D'
    UNION ALL SELECT 'Debt-to-income up to 30%', loan_id FROM loans WHERE dti > 30
    UNION ALL SELECT 'Grades A to D and debt-to-income up to 30%', loan_id FROM loans WHERE grade > 'D' OR dti > 30
    UNION ALL SELECT 'Two or more of the three groups declined', loan_id FROM loans
              WHERE (fico_band LIKE '2.%')::INT + (home_ownership = 'RENT')::INT + (income_band LIKE '1.%')::INT >= 2
)
SELECT policy, count(*) AS declined, 100.0 * count(*) / (SELECT count(*) FROM loans) AS declined_pct,
       count(*) FILTER (default_flag) AS defaults_avoided, sum(lent) / 1e6 AS lending_given_up_millions,
       sum(realised_loss) / 1e6 AS loss_avoided_millions, sum(total_rec_int) / 1e6 AS interest_given_up_millions,
       (sum(realised_loss) - sum(total_rec_int)) / 1e6 AS net_millions,
       -- Interest paid / yearly rate = the balance owed, added up over the years. If funding costs more than
       -- this share of that balance a year, declining the loans would have paid off
       100 * (sum(total_rec_int) - sum(realised_loss)) / sum(total_rec_int / (int_rate / 100)) AS break_even_funding_pct
FROM policies JOIN loans USING (loan_id) GROUP BY policy ORDER BY declined;

-- name: region_fairness
-- Do loans from some places default more than their grade, credit score and debt-to-income explain?
-- expected = the risk table without any correction, scaled so that each issue year is right in total
WITH scaled AS (
    SELECT s.loan_id, s.default_flag, s.pd_pct / 100 * sum(s.default_flag::INT) OVER y / (sum(s.pd_pct) OVER y / 100) AS expected
    FROM scored_loans s WHERE s.version = 'With grade' WINDOW y AS (PARTITION BY s.issue_year)
)
SELECT region, count(*) AS resolved, 100.0 * avg(default_flag::INT) AS default_rate_pct, 100 * avg(expected) AS expected_pct,
       100 * avg(default_flag::INT - expected) AS gap_points,
       196 * sqrt(sum(expected * (1 - expected))) / count(*) AS margin_of_error_points
FROM scaled JOIN (SELECT loan_id, region, state_name FROM loan_details) USING (loan_id) GROUP BY region ORDER BY gap_points DESC;

-- name: state_fairness
-- The same for each state with at least 500 loans
WITH scaled AS (
    SELECT s.loan_id, s.default_flag, s.pd_pct / 100 * sum(s.default_flag::INT) OVER y / (sum(s.pd_pct) OVER y / 100) AS expected
    FROM scored_loans s WHERE s.version = 'With grade' WINDOW y AS (PARTITION BY s.issue_year)
)
SELECT state_name, count(*) AS resolved, 100.0 * avg(default_flag::INT) AS default_rate_pct, 100 * avg(expected) AS expected_pct,
       100 * avg(default_flag::INT - expected) AS gap_points,
       sum(default_flag::INT - expected) / sqrt(sum(expected * (1 - expected))) AS z
FROM scaled JOIN (SELECT loan_id, region, state_name FROM loan_details) USING (loan_id) GROUP BY state_name
HAVING count(*) >= getvariable('min_segment_loans') ORDER BY gap_points DESC;

-- name: margin_gap
-- What the 2015 loans of each grade would have left if their margin had stayed at its 2013 level
SELECT n.segment AS grade, n.resolved_lent / 1e6 AS lent_2015_millions, o.margin_pct AS margin_2013_pct, n.margin_pct AS margin_2015_pct,
       (o.margin_pct - n.margin_pct) / 100 * n.resolved_lent / 1e6 AS margin_lost_millions
FROM (SELECT * FROM segment_metrics JOIN segment_totals USING (dimension, segment, issue_year)) n
JOIN segment_metrics o ON o.dimension = n.dimension AND o.segment = n.segment AND o.issue_year = 2013
WHERE n.dimension = 'Grade' AND n.issue_year = 2015 ORDER BY grade;
