-- Views that only the Power BI dashboard needs. Run by src/build_db.py after 09_scenarios.sql,
-- which exports them to data/processed/marts/. The numbers come from the views of the earlier phases.

-- The loans in scope, with the risk level of each one (from the risk table). Three loans from 2015 have
-- no debt-to-income, so no risk level
CREATE VIEW dashboard_loans AS
SELECT l.*, coalesce(r.risk_level, 'Unknown') AS risk_level
FROM loans_in_scope l
LEFT JOIN (SELECT loan_id, risk_level FROM scored_loans WHERE version = 'With grade') r USING (loan_id);

-- Where each state sits on the tile map: one equal square per state, roughly in its place
CREATE VIEW dashboard_states AS
SELECT s.*, t.tile_row, t.tile_column
FROM dim_state s
LEFT JOIN (VALUES
    ('AK', 1, 1), ('ME', 1, 11),
    ('VT', 2, 10), ('NH', 2, 11),
    ('WA', 3, 1), ('ID', 3, 2), ('MT', 3, 3), ('ND', 3, 4), ('MN', 3, 5), ('IL', 3, 6), ('WI', 3, 7), ('MI', 3, 8),
    ('NY', 3, 9), ('RI', 3, 10), ('MA', 3, 11),
    ('OR', 4, 1), ('NV', 4, 2), ('WY', 4, 3), ('SD', 4, 4), ('IA', 4, 5), ('IN', 4, 6), ('OH', 4, 7), ('PA', 4, 8),
    ('NJ', 4, 9), ('CT', 4, 10),
    ('CA', 5, 1), ('UT', 5, 2), ('CO', 5, 3), ('NE', 5, 4), ('MO', 5, 5), ('KY', 5, 6), ('WV', 5, 7), ('VA', 5, 8),
    ('MD', 5, 9), ('DE', 5, 10),
    ('AZ', 6, 2), ('NM', 6, 3), ('KS', 6, 4), ('AR', 6, 5), ('TN', 6, 6), ('NC', 6, 7), ('SC', 6, 8), ('DC', 6, 9),
    ('OK', 7, 4), ('LA', 7, 5), ('MS', 7, 6), ('AL', 7, 7), ('GA', 7, 8),
    ('HI', 8, 1), ('TX', 8, 4), ('FL', 8, 9)
) AS t(state_code, tile_row, tile_column) USING (state_code);

-- Groups of borrowers and loans: default rate against number of defaults. LendingClub's own labels (grade,
-- interest rate, income check) and region are left out, because they cannot enter the shortlist, and so are
-- groups of under 30 loans. The shortlist is the top 3 of the query "shortlist" in 06_segment_metrics.sql.
-- All three are also riskier with the other factors held equal (notebooks/05_segmentation_stats.ipynb)
CREATE VIEW dashboard_segments AS
WITH worst AS (
    SELECT dimension, segment, rank() OVER (ORDER BY excess_defaults DESC) AS place
    FROM (SELECT * FROM segment_comparison
          WHERE kind IN ('Borrower', 'Loan request') AND NOT small_sample AND ci_low_pct > portfolio_rate_pct
          QUALIFY row_number() OVER (PARTITION BY dimension ORDER BY excess_defaults DESC) = 1)
)
SELECT s.dimension || ': ' || CASE WHEN s.dimension = 'Home' THEN lower(s.segment)
                                   ELSE regexp_replace(s.segment, '^[0-9]\. ', '') END AS group_name,
       s.dimension AS factor, s.resolved, s.defaults, s.ci_low_pct / 100 AS ci_low, s.ci_high_pct / 100 AS ci_high,
       s.loan_share_pct / 100 AS loan_share, s.default_share_pct / 100 AS default_share, s.excess_defaults,
       CASE WHEN w.place <= 3 THEN w.place END                        AS shortlist_place,
       CASE WHEN w.place <= 3 THEN 'Shortlist' WHEN s.small_sample THEN 'Under 500 loans'
            ELSE 'Other groups' END                                   AS status
FROM segment_comparison s
LEFT JOIN worst w USING (dimension, segment)
WHERE s.kind IN ('Borrower', 'Loan request') AND s.resolved >= 30;

-- Data quality page: how the file was narrowed down, and which fields have gaps
CREATE VIEW dashboard_row_counts AS
SELECT 1 AS place, 'All loans in the file' AS step, count(*) AS loans FROM fact_loans
UNION ALL SELECT 2, '36-month loans', count(*) FILTER (term_months = 36) FROM fact_loans
UNION ALL SELECT 3, 'Issued 2012 to 2015', count(*) FROM loans_in_scope
UNION ALL SELECT 4, 'Outcome known', count(*) FILTER (NOT censored_flag) FROM loans_in_scope
UNION ALL SELECT 5, 'Defaulted', count(*) FILTER (default_flag) FROM loans_in_scope;

CREATE VIEW dashboard_missing AS
WITH counts AS (
    UNPIVOT (SELECT count(*) AS loans,
                    count(*) FILTER (emp_length_years IS NULL)        AS "Years in job",
                    count(*) FILTER (revol_util IS NULL)              AS "Credit limit used",
                    count(*) FILTER (last_payment_month IS NULL)      AS "Last payment date",
                    count(*) FILTER (censored_flag)                   AS "Final outcome",
                    count(*) FILTER (dti IS NULL)                     AS "Debt-to-income",
                    count(*) FILTER (income_band = 'Unknown')         AS "Income",
                    count(*) FILTER (fico_score IS NULL)              AS "Credit score",
                    count(*) FILTER (sub_grade IS NULL)               AS "Grade"
             FROM loans_in_scope)
    ON COLUMNS(* EXCLUDE (loans)) INTO NAME field VALUE missing
), treatment(field, treatment) AS (VALUES
    ('Years in job', 'Kept as its own group: these borrowers default more often (20.5%)'),
    ('Credit limit used', 'Kept as "Unknown"'),
    ('Last payment date', 'Never made a payment: counted as a default in month 1'),
    ('Final outcome', 'Still open in March 2019: left out of default and loss rates'),
    ('Debt-to-income', 'Kept. They pass the debt-to-income limit on the What-if page'),
    ('Income', 'Kept as "Unknown"'),
    ('Credit score', 'Complete'),
    ('Grade', 'Complete'))
SELECT c.field, c.missing, c.missing / c.loans AS missing_share, t.treatment
FROM counts c JOIN treatment t USING (field);

CREATE VIEW dashboard_definitions AS
SELECT * FROM (VALUES
    (1, 'Default', 'The lender gave up on collecting the loan (status Charged Off or Default).'),
    (2, 'Default rate', 'Defaults divided by loans with a known outcome, over the whole life of the loan. Not a yearly rate.'),
    (3, 'Principal lost', 'What was still owed at default, minus what was recovered after collection fees. Unpaid interest is left out.'),
    (4, 'Loss rate', 'Principal lost divided by dollars lent, on loans with a known outcome.'),
    (5, 'Interest minus losses', 'Interest received minus principal lost, as a share of dollars lent. Before fees, funding costs and the time value of money.'),
    (6, 'Expected loss', 'Chance of default x share still owed at default x share not recovered x dollars lent. Uses past loans with a correction for each grade.'),
    (7, 'Extra defaults', 'Defaults above what the group would have at the portfolio average rate.'),
    (8, 'Shortlist', 'The 3 groups with the most extra defaults: one per factor, at least 500 loans, 95% range above average, and riskier with other factors held equal.'),
    (9, 'Debt-to-income', 'Monthly debt payments, without the mortgage and this loan, divided by monthly income.'),
    (10, 'Risk level', 'Chance of default by grade, credit score and debt-to-income, from 2012 to 2014 loans.')
) AS t(place, metric, definition);
