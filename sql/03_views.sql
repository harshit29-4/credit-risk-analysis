-- Views for the analysis and the dashboard. Run by src/build_db.py after 01_schema.sql.
-- Every rate has one definition and it lives here, so no query sets its own denominator:
--
--   resolved       loans with a known outcome (paid or default). Open loans are left out
--   default rate   defaults / resolved loans
--   loss rate      principal lost / dollars lent, on resolved loans
--   interest rate  the rate on the contract, averaged over loans
--   interest       interest actually received / dollars lent, on resolved loans
--   margin         interest minus loss rate. Before fees, funding costs and the time value of money
--
-- All of them cover the whole life of the loan. They are not yearly rates.

-- 95% confidence limits for a share, in percent (Wilson method, safe for small groups)
CREATE MACRO ci_low(hits, n) AS
    100 * (hits / n + 1.9208 / n - 1.96 * sqrt(hits / n * (1 - hits / n) / n + 0.9604 / (n * n))) / (1 + 3.8416 / n);
CREATE MACRO ci_high(hits, n) AS
    100 * (hits / n + 1.9208 / n + 1.96 * sqrt(hits / n * (1 - hits / n) / n + 0.9604 / (n * n))) / (1 + 3.8416 / n);

-- One row per loan in scope, with readable labels from the dimension tables
CREATE VIEW loan_details AS
SELECT l.*, d.year AS issue_year, d.year_quarter AS issue_quarter,
       g.grade, g.grade_rank, s.state_name, s.region, p.purpose_name, p.purpose_group
FROM loans_in_scope l
JOIN dim_date d ON d.month = l.issue_month
JOIN dim_grade g USING (sub_grade)
JOIN dim_state s USING (state_code)
JOIN dim_purpose p USING (purpose);

-- The building blocks of every rate: one row per segment of each dimension, all years
-- together (issue_year is NULL) and each issue year alone
CREATE VIEW segment_totals AS
SELECT CASE WHEN grouping(grade) = 0 THEN 'Grade'
            WHEN grouping(income_band) = 0 THEN 'Income'
            WHEN grouping(purpose_name) = 0 THEN 'Purpose'
            WHEN grouping(state_name) = 0 THEN 'State'
            WHEN grouping(fico_band) = 0 THEN 'Credit score'
            WHEN grouping(dti_band) = 0 THEN 'Debt-to-income'
            ELSE 'All' END                                            AS dimension,
       coalesce(grade, income_band, purpose_name, state_name, fico_band, dti_band, 'All') AS segment,
       issue_year,
       count(*)                                                       AS loans,
       count(*) FILTER (NOT censored_flag)                            AS resolved,
       count(*) FILTER (default_flag)                                 AS defaults,
       sum(funded_amnt)                                               AS lent,
       sum(funded_amnt) FILTER (NOT censored_flag)                    AS resolved_lent,
       sum(int_rate)                                                  AS int_rate_sum,
       coalesce(sum(total_rec_int) FILTER (NOT censored_flag), 0)     AS interest_received,
       coalesce(sum(realised_loss), 0)                                AS lost
FROM loan_details
GROUP BY GROUPING SETS (
    (), (grade), (income_band), (purpose_name), (state_name), (fico_band), (dti_band),
    (issue_year), (issue_year, grade), (issue_year, income_band), (issue_year, purpose_name),
    (issue_year, state_name), (issue_year, fico_band), (issue_year, dti_band));

-- The same rows with the rates worked out
CREATE VIEW segment_metrics AS
SELECT dimension, segment, issue_year, loans, resolved, defaults, lent, lost,
       100.0 * defaults / nullif(resolved, 0)                         AS default_rate_pct,
       ci_low(defaults, nullif(resolved, 0))                          AS ci_low_pct,
       ci_high(defaults, nullif(resolved, 0))                         AS ci_high_pct,
       int_rate_sum / loans                                           AS avg_int_rate_pct,
       100 * interest_received / nullif(resolved_lent, 0)             AS interest_pct,
       100 * lost / nullif(resolved_lent, 0)                          AS loss_rate_pct,
       100 * (interest_received - lost) / nullif(resolved_lent, 0)    AS margin_pct
FROM segment_totals;
