-- What the portfolio looks like and who defaults. Each query reads the views
-- in sql/03_views.sql. Charts and findings are in notebooks/03_eda_portfolio.ipynb.

-- name: overview
SELECT m.loans, m.lent / 1e9 AS lent_billions, m.lent / m.loans AS average_loan,
       m.avg_int_rate_pct, m.default_rate_pct, m.loss_rate_pct, m.lost / 1e6 AS lost_millions,
       (SELECT median(funded_amnt) FROM loan_details)                 AS median_loan,
       (SELECT median(fico_score) FROM loan_details)                  AS median_credit_score
FROM segment_metrics m
WHERE dimension = 'All' AND issue_year IS NULL;

-- name: reconciliation
-- One table for every denominator: what each rate is divided by, and what it gives
WITH t AS (SELECT * FROM segment_totals WHERE dimension = 'All' AND issue_year IS NULL),
dollars AS (SELECT sum(funded_amnt) FILTER (default_flag) AS defaulted FROM loan_details)
SELECT metric, numerator, denominator, 100 * numerator / denominator AS rate_pct
FROM t, dollars, LATERAL (VALUES
    (1, 'Default rate, by loans (headline)', defaults::DOUBLE, resolved::DOUBLE),
    (2, 'Default rate, by dollars lent', defaulted, resolved_lent),
    (3, 'Loss rate (principal lost / dollars lent)', lost, resolved_lent),
    (4, 'Interest received / dollars lent', interest_received, resolved_lent),
    (5, 'Margin: interest minus loss', interest_received - lost, resolved_lent)
) AS v(n, metric, numerator, denominator)
ORDER BY n;

-- name: monthly_volume
-- Lending by month, with a 12-month average and a running total
SELECT issue_month, count(*) AS loans, sum(funded_amnt) / 1e6 AS millions,
       CASE WHEN row_number() OVER months >= 12
            THEN avg(sum(funded_amnt) / 1e6) OVER (ORDER BY issue_month ROWS 11 PRECEDING) END AS average_12_months,
       sum(sum(funded_amnt) / 1e9) OVER months                        AS running_billions
FROM loan_details
GROUP BY issue_month
WINDOW months AS (ORDER BY issue_month)
ORDER BY issue_month;

-- name: yearly
-- Growth against the year before
SELECT issue_year, loans, lent / 1e6 AS millions,
       100 * (lent / lag(lent) OVER (ORDER BY issue_year) - 1)        AS growth_pct,
       lent / loans AS average_loan, avg_int_rate_pct, default_rate_pct, loss_rate_pct, margin_pct
FROM segment_metrics
WHERE dimension = 'All' AND issue_year IS NOT NULL
ORDER BY issue_year;

-- name: loan_sizes
SELECT 2500 * floor(funded_amnt / 2500) AS bin, count(*) AS loans
FROM loan_details GROUP BY bin ORDER BY bin;

-- name: interest_rates
SELECT floor(int_rate) AS bin, count(*) AS loans
FROM loan_details GROUP BY bin ORDER BY bin;

-- name: credit_scores
SELECT 10 * floor(fico_score / 10) AS bin, count(*) AS loans
FROM loan_details GROUP BY bin ORDER BY bin;

-- name: by_grade
-- Default rate by grade, and each grade's share of the lending and of the loss
SELECT segment AS grade, loans, default_rate_pct, ci_low_pct, ci_high_pct, avg_int_rate_pct,
       100 * lent / sum(lent) OVER ()                                 AS lent_share_pct,
       100 * lost / sum(lost) OVER ()                                 AS lost_share_pct,
       loss_rate_pct
FROM segment_metrics
WHERE dimension = 'Grade' AND issue_year IS NULL
ORDER BY grade;

-- name: grade_by_year
-- The same grade in each issue year: risk, price and what was left after losses
SELECT segment AS grade, issue_year, loans, default_rate_pct, ci_low_pct, ci_high_pct,
       avg_int_rate_pct, interest_pct, loss_rate_pct, margin_pct
FROM segment_metrics
WHERE dimension = 'Grade' AND issue_year IS NOT NULL
ORDER BY grade, issue_year;

-- name: grade_mix
-- Did defaults rise because more loans went to risky grades, or because each grade got
-- riskier? Give every year the grade mix of 2013, the safest year, and compare.
WITH shares AS (
    SELECT issue_year, segment AS grade, default_rate_pct,
           resolved / sum(resolved) OVER (PARTITION BY issue_year)    AS share
    FROM segment_metrics
    WHERE dimension = 'Grade' AND issue_year IS NOT NULL
)
SELECT s.issue_year,
       sum(s.share * s.default_rate_pct)                              AS actual_pct,
       sum(base.share * s.default_rate_pct)                           AS with_2013_mix_pct,
       sum(s.share * base.default_rate_pct)                           AS with_2013_grade_rates_pct
FROM shares s
JOIN shares base ON base.grade = s.grade AND base.issue_year = 2013
GROUP BY s.issue_year
ORDER BY s.issue_year;

-- name: by_income
-- Two loans with no income are left out
SELECT segment AS income_band, loans, default_rate_pct, ci_low_pct, ci_high_pct,
       lost / 1e6 AS lost_millions, loss_rate_pct, avg_int_rate_pct
FROM segment_metrics
WHERE dimension = 'Income' AND issue_year IS NULL AND segment <> 'Unknown'
ORDER BY income_band;

-- name: by_purpose
SELECT segment AS purpose, loans, 100.0 * loans / sum(loans) OVER () AS loan_share_pct,
       default_rate_pct, ci_low_pct, ci_high_pct, loss_rate_pct,
       100 * lost / sum(lost) OVER ()                                 AS lost_share_pct
FROM segment_metrics
WHERE dimension = 'Purpose' AND issue_year IS NULL
ORDER BY default_rate_pct DESC;

-- name: by_state
-- States with at least 500 loans, ranked. Lending started later in some states, so
-- same_years_pct shows the US default rate for loans issued in the same years.
WITH expected AS (
    SELECT s.segment, sum(s.resolved * us.default_rate_pct) / sum(s.resolved) AS same_years_pct
    FROM segment_metrics s
    JOIN segment_metrics us ON us.dimension = 'All' AND us.issue_year = s.issue_year
    WHERE s.dimension = 'State'
    GROUP BY s.segment
)
SELECT rank() OVER (ORDER BY m.default_rate_pct DESC) AS risk_rank,
       d.state_code, d.state_name, d.region, m.loans, m.default_rate_pct, m.ci_low_pct, m.ci_high_pct,
       e.same_years_pct, m.default_rate_pct - e.same_years_pct       AS gap_points,
       m.lost / 1e6 AS lost_millions
FROM segment_metrics m
JOIN dim_state d ON d.state_name = m.segment
JOIN expected e USING (segment)
WHERE m.dimension = 'State' AND m.issue_year IS NULL AND m.loans >= 500
ORDER BY risk_rank;

-- name: by_term
-- 36 and 60-month loans of the same grade. Only loans issued in 2012 and 2013, because
-- many later 60-month loans were still open in March 2019. Grade G has 39 short loans.
SELECT g.grade, l.term_months, count(*) AS loans,
       count(*) FILTER (l.censored_flag)                              AS open_loans,
       100.0 * count(*) FILTER (l.default_flag) / count(*) FILTER (NOT l.censored_flag) AS default_rate_pct,
       ci_low(count(*) FILTER (l.default_flag), count(*) FILTER (NOT l.censored_flag))  AS ci_low_pct,
       ci_high(count(*) FILTER (l.default_flag), count(*) FILTER (NOT l.censored_flag)) AS ci_high_pct
FROM fact_loans l
JOIN dim_grade g USING (sub_grade)
WHERE l.issue_month BETWEEN DATE '2012-01-01' AND DATE '2013-12-01'
GROUP BY g.grade, l.term_months
HAVING count(*) >= 500
ORDER BY g.grade, l.term_months;

-- name: checks
-- Every dimension must add back up to the portfolio, for all years and for each year
WITH source AS (
    SELECT count(*) AS loans, count(*) FILTER (default_flag) AS defaults,
           sum(funded_amnt) AS lent, sum(realised_loss) AS lost
    FROM loans_in_scope
), added AS (
    SELECT dimension, issue_year IS NULL AS all_years, sum(loans) AS loans, sum(defaults) AS defaults,
           sum(lent) AS lent, sum(lost) AS lost
    FROM segment_totals
    GROUP BY ALL
)
SELECT a.dimension || CASE WHEN all_years THEN ', all years' ELSE ', by issue year' END
           || ' adds up to the portfolio'                             AS check_name,
       CASE WHEN a.loans = s.loans AND a.defaults = s.defaults
                 AND abs(a.lent - s.lent) < 1 AND abs(a.lost - s.lost) < 1
            THEN 'PASS' ELSE 'FAIL' END                               AS result
FROM added a, source s
ORDER BY check_name;
