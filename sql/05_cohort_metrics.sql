-- When loans default. Each query reads the views in sql/05_cohorts.sql.
-- Charts and findings are in notebooks/04_vintage_survival.ipynb.

-- name: timing_summary
-- Defaults and principal lost by age, loans in scope
SELECT count(*) AS defaults, median(default_month) AS median_month,
       100.0 * count(*) FILTER (default_month <= 12) / count(*)       AS defaults_by_12_pct,
       100.0 * count(*) FILTER (default_month <= 24) / count(*)       AS defaults_by_24_pct,
       100.0 * count(*) FILTER (default_month > 36) / count(*)        AS defaults_after_36_pct,
       100 * sum(realised_loss) FILTER (default_month <= 12) / sum(realised_loss) AS lost_by_12_pct,
       100 * sum(realised_loss) FILTER (default_month <= 24) / sum(realised_loss) AS lost_by_24_pct
FROM cohort_loans
WHERE in_scope AND default_flag;

-- name: year_curves
-- Loans in scope: 36-month loans by issue year
SELECT cohort, month, default_pct, loss_pct
FROM vintage_curves
WHERE cohort_type = 'Year' AND term_months = 36 AND cohort BETWEEN '2012' AND '2015'
ORDER BY cohort, month;

-- name: same_age
-- 36-month loans by issue quarter, compared at the same age. Later loans included.
-- A value is blank until every default up to that age is in the data.
SELECT cohort, any_value(loans) AS loans,
       max(default_pct) FILTER (month = 12 AND complete)              AS by_12_pct,
       max(default_pct) FILTER (month = 24 AND complete)              AS by_24_pct,
       max(default_pct) FILTER (month = 36 AND complete)              AS by_36_pct
FROM vintage_curves
WHERE cohort_type = 'Quarter' AND term_months = 36
GROUP BY cohort
ORDER BY cohort;

-- name: monthly_risk
-- Of the loans still open at the start of a month, the share that default in it.
-- Three months are pooled, because single months jump around in the small grades.
WITH months AS (SELECT unnest(range(1, 37)) AS month),
risk AS (
    SELECT coalesce(grade, 'All') AS grade, month,
           count(*)                                                   AS still_open,
           count(*) FILTER (default_flag AND months_on_book = month)  AS defaults
    FROM cohort_loans JOIN months ON months_on_book >= month
    WHERE in_scope
    GROUP BY GROUPING SETS ((grade, month), (month))
)
SELECT grade, month, still_open, defaults,
       100.0 * sum(defaults) OVER near / sum(still_open) OVER near    AS risk_pct
FROM risk
WINDOW near AS (PARTITION BY grade ORDER BY month ROWS BETWEEN 1 PRECEDING AND 1 FOLLOWING)
ORDER BY grade, month;

-- name: survival_input
-- Loans grouped by how long they were followed and how that ended. The survival models
-- use the counts as weights, which gives the same answer as one row per loan.
SELECT in_scope, issue_year, term_months, grade, settled_flag, months_on_book AS months,
       default_flag::INTEGER AS defaulted, count(*) AS loans
FROM cohort_loans
WHERE issue_year <= 2015
GROUP BY ALL
ORDER BY ALL;

-- name: defaults_and_losses
-- Share of all defaults, and of all principal lost, reached by each month
SELECT month,
       100.0 * sum(count(*)) OVER (ORDER BY month) / sum(count(*)) OVER () AS defaults_pct,
       100 * sum(sum(realised_loss)) OVER (ORDER BY month) / sum(sum(realised_loss)) OVER () AS lost_pct,
       100 * sum(ead) / sum(funded_amnt)                              AS still_owed_pct
FROM (SELECT *, default_month AS month FROM cohort_loans WHERE in_scope AND default_flag)
GROUP BY month
ORDER BY month;

-- name: terms_by_grade
-- 36 and 60-month loans issued in 2012 and 2013, which are almost all closed
SELECT grade, term_months, count(*) AS loans,
       100.0 * count(*) FILTER (default_month <= 12) / count(*)       AS by_12_pct,
       100.0 * count(*) FILTER (default_month <= 36) / count(*)       AS by_36_pct,
       100.0 * count(default_month) / count(*)                        AS final_pct,
       median(default_month)                                          AS median_month
FROM cohort_loans
WHERE issue_year IN (2012, 2013)
GROUP BY ALL
ORDER BY grade, term_months;

-- name: term_curves
-- The same loans month by month, to compare the two terms inside one grade
SELECT grade, term_months, m.month,
       100.0 * count(*) FILTER (default_month <= m.month) / count(*)  AS default_pct
FROM cohort_loans, (SELECT unnest(range(0, 67)) AS month) m
WHERE issue_year IN (2012, 2013) AND grade IN ('B', 'C', 'D', 'E') AND m.month <= term_months + 6
GROUP BY ALL
ORDER BY grade, term_months, month;

-- name: settled_by_year
SELECT coalesce(issue_year::VARCHAR, 'All') AS issue_year, count(*) AS defaults,
       count(*) FILTER (settled_flag)                                 AS settled,
       100.0 * count(*) FILTER (settled_flag) / count(*)              AS settled_pct,
       median(default_month) FILTER (settled_flag)                    AS median_month_settled,
       median(default_month) FILTER (NOT settled_flag)                AS median_month_other
FROM cohort_loans
WHERE in_scope AND default_flag
GROUP BY ROLLUP (issue_year)
ORDER BY issue_year;

-- name: settled_check
-- The same timing figures with settled debts kept, left out, or given an earlier date
SELECT v.n, v.version, count(*) AS defaults, median(v.month) AS median_month,
       100.0 * count(*) FILTER (v.month <= 12) / count(*)             AS by_12_pct,
       100.0 * count(*) FILTER (v.month <= 24) / count(*)             AS by_24_pct,
       100.0 * count(*) FILTER (v.month > 36) / count(*)              AS after_36_pct,
       count(*) FILTER (v.month > 36)                                 AS after_36
FROM cohort_loans, LATERAL (VALUES
    (1, 'Headline: every default, dated by last payment', default_month),
    (2, 'Settled debts left out', CASE WHEN NOT settled_flag THEN default_month END),
    (3, 'Settled debts dated by money received', default_month_redated)
) AS v(n, version, month)
WHERE in_scope AND default_flag AND v.month IS NOT NULL
GROUP BY ALL
ORDER BY n;

-- name: settled_curves
-- Share of defaults reached by each month, for the same three versions
SELECT m.month,
       100.0 * count(*) FILTER (default_month <= m.month) / count(*)  AS headline_pct,
       100.0 * count(*) FILTER (NOT settled_flag AND default_month <= m.month)
           / count(*) FILTER (NOT settled_flag)                       AS without_pct,
       100.0 * count(*) FILTER (default_month_redated <= m.month) / count(*) AS redated_pct
FROM cohort_loans, (SELECT unnest(range(1, 45)) AS month) m
WHERE in_scope AND default_flag
GROUP BY m.month
ORDER BY m.month;

-- name: settled_by_cohort
-- Does the ranking of issue years hold? Settled loans leave both sides of the rate.
SELECT issue_year,
       100.0 * count(*) FILTER (default_month <= 12) / count(*)       AS by_12_pct,
       100.0 * count(*) FILTER (default_month <= 12 AND NOT settled_flag)
           / count(*) FILTER (NOT settled_flag)                       AS by_12_without_pct,
       100.0 * count(*) FILTER (default_month_redated <= 12) / count(*) AS by_12_redated_pct,
       100.0 * count(*) FILTER (default_month <= 24) / count(*)       AS by_24_pct,
       100.0 * count(*) FILTER (default_month <= 24 AND NOT settled_flag)
           / count(*) FILTER (NOT settled_flag)                       AS by_24_without_pct,
       100.0 * count(*) FILTER (default_month_redated <= 24) / count(*) AS by_24_redated_pct
FROM cohort_loans
WHERE in_scope
GROUP BY issue_year
ORDER BY issue_year;

-- name: reporting_delay
-- Closed and open loans by month of last payment, every year and term. The share still
-- open jumps in November 2018: later defaults had not reached the file.
SELECT last_payment_month, count(*) FILTER (default_flag) AS defaults,
       count(*) FILTER (censored_flag) AS still_open
FROM fact_loans
WHERE last_payment_month BETWEEN DATE '2018-06-01' AND DATE '2019-03-01'
GROUP BY last_payment_month
ORDER BY last_payment_month;

-- name: checks
WITH ends AS (
    SELECT cohort_type, cohort, term_months, max(month) AS month FROM vintage_curves GROUP BY ALL
), final AS (
    SELECT c.* FROM vintage_curves c JOIN ends USING (cohort_type, cohort, term_months, month)
), source AS (
    SELECT term_months, count(*) AS loans, count(*) FILTER (default_flag) AS defaults, sum(realised_loss) AS lost
    FROM fact_loans WHERE issue_month >= DATE '2012-01-01' AND NOT outside_credit_policy
    GROUP BY term_months
), added AS (
    SELECT cohort_type, term_months, sum(loans) AS loans, sum(defaults_to_date) AS defaults, sum(lost_to_date) AS lost
    FROM final GROUP BY ALL
)
SELECT 'Curves by ' || lower(cohort_type) || ', ' || term_months || ' months: end at every loan, default and dollar lost' AS check_name,
       CASE WHEN a.loans = s.loans AND a.defaults = s.defaults AND abs(a.lost - s.lost) < 1
            THEN 'PASS' ELSE 'FAIL' END AS result
FROM added a JOIN source s USING (term_months)
UNION ALL
SELECT 'Cohorts 2012 to 2015, 36 months: same defaults as the loans in scope',
       CASE WHEN (SELECT sum(defaults_to_date) FROM final
                  WHERE cohort_type = 'Year' AND term_months = 36 AND cohort <= '2015')
               = (SELECT count(*) FROM loans_in_scope WHERE default_flag) THEN 'PASS' ELSE 'FAIL' END
UNION ALL
SELECT 'New date for settled debts: from month 1 up to the headline date',
       CASE WHEN count(*) FILTER (default_flag AND default_month_redated BETWEEN 1 AND default_month)
               = count(*) FILTER (default_flag) THEN 'PASS' ELSE 'FAIL' END
FROM cohort_loans
ORDER BY check_name;
