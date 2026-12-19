-- The risk table: how often each kind of borrower defaulted, from loans issued 2012 to 2014.
-- Run by src/build_db.py after 06_segments.sql. The years and the minimum size are set in src/config.py.
--
-- It is a lookup, not a model: find the row for a loan's grade, credit score and debt-to-income, and
-- read off the share of similar loans that defaulted (the probability of default, or PD).
-- There are two versions, because the meaning of a grade changed over time:
--   With grade      grade x credit score x debt-to-income
--   Without grade   credit score x debt-to-income
--
-- Rows with too few loans are merged with their neighbours. The rule looks only at how many loans a row
-- has, never at how many defaulted, and only at 2012 to 2014:
--   1. Grades F and G share their rows.
--   2. Credit score: the highest bands are merged, from the top down, until they hold enough loans.
--   3. Debt-to-income: walk from the highest band down and close a row each time it holds enough loans.
--      What is left at the low end joins the row above it.

CREATE TABLE score_bands AS
SELECT * FROM (VALUES
    ('Credit score', '2. 660-679', 2, 660, 679), ('Credit score', '3. 680-699', 3, 680, 699),
    ('Credit score', '4. 700-719', 4, 700, 719), ('Credit score', '5. 720-739', 5, 720, 739),
    ('Credit score', '6. 740 and over', 6, 740, NULL),
    ('Debt-to-income', '1. Under 10', 1, NULL, 10), ('Debt-to-income', '2. 10 to under 15', 2, 10, 15),
    ('Debt-to-income', '3. 15 to under 20', 3, 15, 20), ('Debt-to-income', '4. 20 to under 25', 4, 20, 25),
    ('Debt-to-income', '5. 25 to under 30', 5, 25, 30), ('Debt-to-income', '6. 30 and over', 6, 30, NULL)
) AS bands(dimension, band, place, low, high);

-- Which row of the risk table each combination of grade, credit score and debt-to-income belongs to
CREATE TABLE risk_lookup AS
WITH RECURSIVE grid AS (  -- every combination, also those with no loans in 2012 to 2014
    SELECT v.version, g.grade, CASE WHEN v.version = 'Without grade' THEN 'All'
                                    WHEN g.grade IN ('F', 'G') THEN 'F-G' ELSE g.grade END AS grade_group,
           f.band AS fico_band, f.place AS fico_place, d.band AS dti_band, d.place AS dti_place
    FROM (VALUES ('With grade'), ('Without grade')) AS v(version),
         (SELECT DISTINCT grade FROM dim_grade) g, score_bands f, score_bands d
    WHERE f.dimension = 'Credit score' AND d.dimension = 'Debt-to-income'
), base AS (
    SELECT grade, fico_band, dti_band, count(*) AS loans
    FROM loan_details
    WHERE NOT censored_flag AND list_contains(getvariable('base_years'), issue_year)
    GROUP BY ALL
), counted AS (
    SELECT version, grade_group, fico_place, dti_place, coalesce(sum(loans), 0) AS loans
    FROM grid LEFT JOIN base USING (grade, fico_band, dti_band)
    GROUP BY ALL
), from_top AS (
    SELECT version, grade_group, fico_place,
           sum(sum(loans)) OVER (PARTITION BY version, grade_group ORDER BY fico_place DESC) AS loans_from_here_up
    FROM counted GROUP BY version, grade_group, fico_place
), top_row AS (  -- the highest credit score band that is enough on its own or with all bands above it
    SELECT version, grade_group,
           coalesce(max(fico_place) FILTER (loans_from_here_up >= getvariable('min_segment_loans')), min(fico_place)) AS top_place
    FROM from_top GROUP BY ALL
), cells AS (
    SELECT version, grade_group, least(fico_place, top_place) AS fico_row, dti_place, sum(loans) AS loans
    FROM counted JOIN top_row USING (version, grade_group)
    GROUP BY ALL
), walk AS (
    SELECT *, loans AS running, 1 AS dti_row
    FROM cells WHERE dti_place = 6
    UNION ALL
    SELECT c.*, CASE WHEN w.running >= getvariable('min_segment_loans') THEN c.loans ELSE w.running + c.loans END,
           CASE WHEN w.running >= getvariable('min_segment_loans') THEN w.dti_row + 1 ELSE w.dti_row END
    FROM walk w
    JOIN cells c ON c.version = w.version AND c.grade_group = w.grade_group AND c.fico_row = w.fico_row
                AND c.dti_place = w.dti_place - 1
), merged AS (
    SELECT version, grade_group, fico_row, dti_place,
           CASE WHEN sum(loans) OVER (PARTITION BY version, grade_group, fico_row, dti_row)
                     < getvariable('min_segment_loans')
                THEN greatest(dti_row - 1, 1) ELSE dti_row END        AS dti_row
    FROM walk
)
SELECT g.version, g.grade, g.fico_band, g.dti_band, g.grade_group,
       -- readable names for the merged bands
       min(f.low) OVER s::INT || CASE WHEN bool_or(f.high IS NULL) OVER s THEN ' and over'
                                      ELSE '-' || max(f.high) OVER s::INT END AS fico_group,
       CASE WHEN bool_or(d.low IS NULL) OVER s AND bool_or(d.high IS NULL) OVER s THEN 'Any'
            WHEN bool_or(d.low IS NULL) OVER s THEN 'Under ' || max(d.high) OVER s::INT
            WHEN bool_or(d.high IS NULL) OVER s THEN min(d.low) OVER s::INT || ' and over'
            ELSE min(d.low) OVER s::INT || ' to under ' || max(d.high) OVER s::INT END AS dti_group,
       m.fico_row, min(g.dti_place) OVER s                            AS dti_start
FROM grid g
JOIN top_row t USING (version, grade_group)
JOIN merged m ON m.version = g.version AND m.grade_group = g.grade_group
             AND m.fico_row = least(g.fico_place, t.top_place) AND m.dti_place = g.dti_place
JOIN score_bands f ON f.dimension = 'Credit score' AND f.band = g.fico_band
JOIN score_bands d ON d.dimension = 'Debt-to-income' AND d.band = g.dti_band
WINDOW s AS (PARTITION BY g.version, g.grade_group, m.fico_row, m.dti_row);

-- The risk table itself: one row per group of borrowers, with the PD and its 95% confidence interval
CREATE TABLE risk_table AS
SELECT version, grade_group, fico_group, dti_group, fico_row, dti_start,
       count(*) AS base_loans, count(*) FILTER (default_flag) AS base_defaults,
       100.0 * avg(default_flag::INT)                                 AS pd_pct,
       ci_low(count(*) FILTER (default_flag), count(*))               AS pd_low_pct,
       ci_high(count(*) FILTER (default_flag), count(*))              AS pd_high_pct,
       CASE WHEN avg(default_flag::INT) < 0.05 THEN '1. Under 5%'
            WHEN avg(default_flag::INT) < 0.10 THEN '2. 5% to under 10%'
            WHEN avg(default_flag::INT) < 0.15 THEN '3. 10% to under 15%'
            WHEN avg(default_flag::INT) < 0.20 THEN '4. 15% to under 20%'
            WHEN avg(default_flag::INT) < 0.25 THEN '5. 20% to under 25%'
            ELSE '6. 25% and over' END                                AS risk_level
FROM loan_details
JOIN risk_lookup USING (grade, fico_band, dti_band)
WHERE NOT censored_flag AND list_contains(getvariable('base_years'), issue_year)
GROUP BY ALL
ORDER BY version, grade_group, fico_row, dti_start;

-- Every loan with a known outcome, with the PD the table gives it, once per version. Loans with an
-- unknown debt-to-income have no row in the table and are left out.
CREATE VIEW scored_loans AS
SELECT r.version, l.loan_id, l.issue_year, l.issue_month, l.grade, l.fico_band, l.dti_band, l.default_flag,
       r.grade_group, r.fico_group, r.dti_group, r.pd_pct, r.risk_level
FROM loan_details l
JOIN risk_lookup k USING (grade, fico_band, dti_band)
JOIN risk_table r USING (version, grade_group, fico_group, dti_group)
WHERE NOT l.censored_flag;
