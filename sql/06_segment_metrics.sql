-- Which groups default more, and which differences are real. Each query reads the
-- views in sql/06_segments.sql. Tests, the regression and charts are in
-- notebooks/05_segmentation_stats.ipynb.

-- name: segments
SELECT * FROM segment_comparison ORDER BY kind, dimension, segment;

-- name: by_year
-- The default rate of each group in each issue year, to see if a gap holds every year
SELECT dimension, segment, issue_year, count(*) AS resolved, count(*) FILTER (default_flag) AS defaults,
       100.0 * avg(default_flag::INT)                                 AS default_rate_pct
FROM loan_segments
GROUP BY ALL
ORDER BY dimension, segment, issue_year;

-- name: dti_by_grade
-- Does debt-to-income matter inside a grade? Grades F and G are left out (few loans per cell)
SELECT grade, dti_band, count(*) AS resolved, 100.0 * avg(default_flag::INT) AS default_rate_pct,
       ci_low(count(*) FILTER (default_flag), count(*))               AS ci_low_pct,
       ci_high(count(*) FILTER (default_flag), count(*))              AS ci_high_pct
FROM loan_details
WHERE NOT censored_flag AND grade < 'F' AND dti_band <> 'Unknown'
GROUP BY ALL
ORDER BY grade, dti_band;

-- name: other_definitions
-- The rate of each group if default is defined differently (see docs/risk_definitions.md)
SELECT s.dimension, s.segment, count(*) AS loans,
       100.0 * count(*) FILTER (l.default_flag) / count(*) FILTER (NOT l.censored_flag) AS headline_pct,
       100.0 * count(*) FILTER (l.default_flag AND l.time_to_default_months <= 36) / count(*) AS by_month_36_pct,
       100.0 * sum(l.funded_amnt) FILTER (l.default_flag) / sum(l.funded_amnt) FILTER (NOT l.censored_flag) AS by_dollars_pct
FROM loan_segments s
JOIN loan_details l USING (loan_id)
GROUP BY ALL
HAVING count(*) >= 500
ORDER BY s.dimension, s.segment;

-- name: size_by_income
-- Loan size inside each income band
SELECT i.segment AS income_band, s.segment AS loan_size, count(*) AS resolved,
       100.0 * avg(s.default_flag::INT)                               AS default_rate_pct
FROM loan_segments s
JOIN loan_segments i ON i.loan_id = s.loan_id AND i.dimension = 'Income' AND i.segment <> 'Unknown'
WHERE s.dimension = 'Loan size'
GROUP BY ALL
ORDER BY income_band, loan_size;

-- name: model_loans
-- One row per loan for the regression: factors known when the loan was requested, without
-- LendingClub's own view of the risk (grade, interest rate)
PIVOT (SELECT loan_id, issue_year, default_flag, dimension, segment FROM loan_segments
       WHERE dimension NOT IN ('Grade', 'Interest rate', 'Region'))
ON dimension USING first(segment) GROUP BY loan_id, issue_year, default_flag
ORDER BY loan_id;

-- name: shortlist
-- Candidates for the segments to investigate: groups described at application, with at least
-- 500 loans and a confidence interval fully above the portfolio rate. The worst group of each
-- factor, ranked by defaults above what the portfolio rate would give. The notebook then drops
-- any that are not riskier with the other factors held equal.
WITH worst AS (
    SELECT *
    FROM segment_comparison
    WHERE kind IN ('Borrower', 'Loan request') AND NOT small_sample AND ci_low_pct > portfolio_rate_pct
    QUALIFY row_number() OVER (PARTITION BY dimension ORDER BY excess_defaults DESC) = 1
)
SELECT rank() OVER (ORDER BY excess_defaults DESC) AS place, dimension, segment, resolved, defaults,
       default_rate_pct, ci_low_pct, ci_high_pct, loan_share_pct, default_share_pct,
       excess_defaults, excess_same_year, same_grade_ratio
FROM worst
ORDER BY place;

-- name: overlap
-- The three shortlisted groups share borrowers. How many of the three does each loan match?
SELECT (fico_band LIKE '2.%')::INT + (home_ownership = 'RENT')::INT + (income_band LIKE '1.%')::INT AS matches,
       count(*) AS resolved, count(*) FILTER (default_flag) AS defaults,
       100.0 * count(*) / sum(count(*)) OVER ()                       AS loan_share_pct,
       100.0 * count(*) FILTER (default_flag) / sum(count(*) FILTER (default_flag)) OVER () AS default_share_pct,
       100.0 * avg(default_flag::INT)                                 AS default_rate_pct,
       ci_low(count(*) FILTER (default_flag), count(*))               AS ci_low_pct,
       ci_high(count(*) FILTER (default_flag), count(*))              AS ci_high_pct
FROM loan_details
WHERE NOT censored_flag
GROUP BY matches
ORDER BY matches;

-- name: checks
WITH source AS (
    SELECT count(*) AS resolved, count(*) FILTER (default_flag) AS defaults FROM loans_in_scope WHERE NOT censored_flag
), added AS (
    SELECT dimension, sum(resolved) AS resolved, sum(defaults) AS defaults, sum(excess_defaults) AS excess
    FROM segment_comparison GROUP BY dimension
)
SELECT a.dimension || ' adds up to the portfolio'                     AS check_name,
       CASE WHEN a.resolved = s.resolved AND a.defaults = s.defaults AND abs(a.excess) < 0.01
            THEN 'PASS' ELSE 'FAIL' END                               AS result
FROM added a, source s
UNION ALL
SELECT 'Rates match segment_metrics', CASE WHEN count(*) > 0 AND max(abs(c.default_rate_pct - m.default_rate_pct)) < 1e-9
                                           THEN 'PASS' ELSE 'FAIL' END
FROM segment_comparison c
JOIN segment_metrics m ON m.dimension = c.dimension AND m.segment = c.segment AND m.issue_year IS NULL
ORDER BY check_name;
