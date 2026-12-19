-- Views that compare groups of borrowers and loans. Run by src/build_db.py after 03_views.sql,
-- which defines the default rate and the confidence limits used here.
--
-- Open loans are left out, as in every default rate.

-- One row per loan and factor: which group the loan falls in. Bands come from sql/00_clean_loans.sql,
-- and the ones that are only needed here are made below.
CREATE VIEW loan_segments AS
WITH labelled AS (
    SELECT loan_id, issue_year, grade AS loan_grade, default_flag,
           fico_band                                                  AS "Credit score",
           income_band                                                AS "Income",
           dti_band                                                   AS "Debt-to-income",
           home_ownership                                             AS "Home",
           CASE WHEN emp_length_years IS NULL THEN 'Unknown'
                WHEN emp_length_years < 1 THEN '1. Under 1 year'
                WHEN emp_length_years < 5 THEN '2. 1 to 4 years'
                WHEN emp_length_years < 10 THEN '3. 5 to 9 years'
                ELSE '4. 10 years or more' END                        AS "Years in job",
           CASE WHEN revol_util IS NULL THEN 'Unknown'
                WHEN revol_util < 20 THEN '1. Under 20%'
                WHEN revol_util < 40 THEN '2. 20% to under 40%'
                WHEN revol_util < 60 THEN '3. 40% to under 60%'
                WHEN revol_util < 80 THEN '4. 60% to under 80%'
                ELSE '5. 80% and over' END                            AS "Credit limit used",
           CASE WHEN inq_last_6mths IS NULL THEN 'Unknown'
                WHEN inq_last_6mths = 0 THEN '1. None'
                WHEN inq_last_6mths = 1 THEN '2. One'
                WHEN inq_last_6mths = 2 THEN '3. Two'
                ELSE '4. Three or more' END                           AS "Recent credit checks",
           CASE WHEN delinq_2yrs IS NULL THEN 'Unknown'
                WHEN delinq_2yrs = 0 THEN '1. None'
                WHEN delinq_2yrs = 1 THEN '2. One'
                ELSE '3. Two or more' END                             AS "Past late payments",
           CASE WHEN pub_rec IS NULL THEN 'Unknown'
                WHEN pub_rec = 0 THEN '1. None'
                ELSE '2. One or more' END                             AS "Public records",
           purpose_name                                               AS "Purpose",
           CASE WHEN funded_amnt < 5000 THEN '1. Under $5k'
                WHEN funded_amnt < 10000 THEN '2. $5k to under $10k'
                WHEN funded_amnt < 15000 THEN '3. $10k to under $15k'
                WHEN funded_amnt < 25000 THEN '4. $15k to under $25k'
                ELSE '5. $25k and over' END                           AS "Loan size",
           verification_status                                        AS "Income check",
           grade                                                      AS "Grade",
           rate_band                                                  AS "Interest rate",
           region                                                     AS "Region"
    FROM loan_details
    WHERE NOT censored_flag
)
UNPIVOT labelled ON COLUMNS(* EXCLUDE (loan_id, issue_year, loan_grade, default_flag))
INTO NAME dimension VALUE segment;

-- What kind of factor each one is. Only the first two kinds can enter the shortlist:
-- LendingClub sets the grade, the rate and whose income to check, and a region is not a borrower.
CREATE VIEW segment_kinds AS
SELECT dimension, CASE WHEN dimension IN ('Grade', 'Interest rate', 'Income check') THEN 'Set by LendingClub'
                       WHEN dimension = 'Region' THEN 'Place'
                       WHEN dimension IN ('Purpose', 'Loan size') THEN 'Loan request'
                       ELSE 'Borrower' END                            AS kind
FROM (SELECT DISTINCT dimension FROM loan_segments);

-- One row per group, compared with the portfolio, with everyone else, and with loans of the
-- same grade and issue year
CREATE VIEW segment_comparison AS
WITH same_year AS (
    SELECT issue_year, avg(default_flag::INT) AS rate FROM loan_details WHERE NOT censored_flag GROUP BY ALL
), same_grade AS (
    SELECT issue_year, grade AS loan_grade, avg(default_flag::INT) AS rate FROM loan_details WHERE NOT censored_flag GROUP BY ALL
), added AS (
    SELECT dimension, segment, count(*) AS resolved, count(*) FILTER (default_flag) AS defaults,
           sum(y.rate) AS expected_same_year, sum(g.rate) AS expected_same_grade
    FROM loan_segments s
    JOIN same_year y USING (issue_year)
    JOIN same_grade g USING (issue_year, loan_grade)
    GROUP BY ALL
), totals AS (
    SELECT *, sum(resolved) OVER (PARTITION BY dimension) AS all_resolved,
           sum(defaults) OVER (PARTITION BY dimension)    AS all_defaults
    FROM added
)
SELECT kind, dimension, segment, resolved, defaults,
       100.0 * defaults / resolved                                    AS default_rate_pct,
       ci_low(defaults, resolved)                                     AS ci_low_pct,
       ci_high(defaults, resolved)                                    AS ci_high_pct,
       resolved < 500                                                 AS small_sample,
       100.0 * all_defaults / all_resolved                            AS portfolio_rate_pct,
       100.0 * resolved / all_resolved                                AS loan_share_pct,
       100.0 * defaults / all_defaults                                AS default_share_pct,
       -- risk ratio: this group's rate divided by the rate of everyone else
       (defaults / resolved) / nullif((all_defaults - defaults) / nullif(all_resolved - resolved, 0), 0) AS risk_ratio,
       -- defaults above what the group would have at the portfolio rate, and at the rate of its issue years
       defaults - resolved * all_defaults / all_resolved              AS excess_defaults,
       defaults - expected_same_year                                  AS excess_same_year,
       -- above 1: riskier than loans with the same grade and issue year
       defaults / nullif(expected_same_grade, 0)                      AS same_grade_ratio
FROM totals
JOIN segment_kinds USING (dimension);
