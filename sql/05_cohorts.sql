-- Cohort views: when loans default, by age. Run by src/build_db.py after 03_views.sql.
--
--   cohort       loans issued in the same quarter or year, with the same term
--   month        months since issue. The default month is defined in docs/risk_definitions.md
--   curve        defaults up to that month / ALL loans issued in the cohort. Loans repaid
--                early stay in the denominator, so the curve ends at the share that defaulted
--   complete     false where the data is too recent to show every default (see below)
--
-- A default reaches the file about five months after the last payment. Nearly every loan
-- that stopped paying by October 2018 is already closed, but few of those that stopped
-- later are. So default months after November 2018 are undercounted.

-- One row per loan issued from 2012, both terms, with two ways to date a default
CREATE VIEW cohort_loans AS
SELECT l.loan_id, l.in_scope, l.term_months, l.issue_month, d.year AS issue_year,
       d.year_quarter AS issue_quarter, g.grade, l.funded_amnt, l.outcome, l.default_flag,
       l.censored_flag, l.settled_flag, l.months_on_book,
       l.time_to_default_months                                       AS default_month,
       -- The check for settled debts: the first instalment that the money received does not
       -- cover. Never later than the headline date. The 0.05 allows for rounding.
       CASE WHEN l.default_flag AND l.settled_flag
            THEN least(l.time_to_default_months,
                       1 + floor((l.total_rec_prncp + l.total_rec_int) / l.installment + 0.05)::INTEGER)
            ELSE l.time_to_default_months END                         AS default_month_redated,
       l.ead, l.realised_loss
FROM fact_loans l
JOIN dim_date d ON d.month = l.issue_month
JOIN dim_grade g USING (sub_grade)
WHERE l.issue_month >= DATE '2012-01-01' AND NOT l.outside_credit_policy;

-- One row per cohort and month, with running totals of defaults and principal lost
CREATE VIEW vintage_curves AS
WITH members AS (
    SELECT l.*, c.cohort_type, c.cohort
    FROM cohort_loans l, LATERAL (VALUES ('Year', issue_year::VARCHAR), ('Quarter', issue_quarter)) AS c(cohort_type, cohort)
), cohorts AS (
    SELECT cohort_type, cohort, term_months, count(*) AS loans, sum(funded_amnt) AS lent,
           count(*) FILTER (censored_flag) AS open_loans, max(issue_month) AS last_issue_month
    FROM members
    GROUP BY ALL
), by_month AS (
    SELECT cohort_type, cohort, term_months, default_month AS month,
           count(*) AS defaults, sum(realised_loss) AS lost
    FROM members
    WHERE default_flag
    GROUP BY ALL
)
SELECT c.cohort_type, c.cohort, c.term_months, m.month, c.loans, c.open_loans,
       coalesce(b.defaults, 0)                                        AS defaults,
       sum(coalesce(b.defaults, 0)) OVER so_far                       AS defaults_to_date,
       sum(coalesce(b.lost, 0)) OVER so_far                           AS lost_to_date,
       100.0 * sum(coalesce(b.defaults, 0)) OVER so_far / c.loans     AS default_pct,
       100.0 * sum(coalesce(b.lost, 0)) OVER so_far / c.lent          AS loss_pct,
       -- Closed cohorts (under 0.1% still open) cannot change any more
       c.open_loans < 0.001 * c.loans
           OR c.last_issue_month + to_months(m.month::INTEGER) <= DATE '2018-11-01' AS complete
FROM cohorts c
JOIN range(1, 69) AS m(month) ON m.month <= c.term_months + 8
LEFT JOIN by_month b USING (cohort_type, cohort, term_months, month)
WINDOW so_far AS (PARTITION BY c.cohort_type, c.cohort, c.term_months ORDER BY m.month);
