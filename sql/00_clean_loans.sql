-- Cleans the LendingClub loans.
-- Input:  loans_raw   (one row per line of the source file, typed)
-- Output: loans_clean (one row per loan, all years)
--         loans_scope (the 36-month loans issued 2012 to 2015)
--
-- Source columns keep their names and values. Cleaned versions get a new name,
-- such as dti_clean next to dti. src/clean.py sets the variables from
-- src/config.py.

CREATE OR REPLACE VIEW loans_clean AS
WITH parsed AS (
    SELECT
        -- Free text and identifiers stay in loans_raw only
        * EXCLUDE (url, member_id, emp_title, "desc", title),
        strptime(issue_d, '%b-%Y')::DATE          AS issue_date,
        strptime(last_pymnt_d, '%b-%Y')::DATE     AS last_payment_date,
        strptime(earliest_cr_line, '%b-%Y')::DATE AS first_credit_date,
        regexp_extract(term, '[0-9]+')::INTEGER   AS term_months,
        -- Older loans carry a prefix on their status; keep the part that matters
        loan_status LIKE 'Does not meet the credit policy%' AS outside_credit_policy,
        replace(loan_status, 'Does not meet the credit policy. Status:', '') AS status_clean
    FROM loans_raw
    WHERE loan_amnt IS NOT NULL          -- drops the 33 title and total rows
),
outcomes AS (
    SELECT
        *,
        CASE WHEN list_contains(getvariable('default_statuses'), status_clean) THEN 'default'
             WHEN list_contains(getvariable('good_statuses'), status_clean) THEN 'paid'
             WHEN list_contains(getvariable('censored_statuses'), status_clean) THEN 'open'
        END AS outcome
    FROM parsed
),
derived AS (
    SELECT
        *,
        year(issue_date)                                       AS issue_year,
        year(issue_date) || '-Q' || quarter(issue_date)        AS issue_quarter,
        outcome = 'default'                                    AS default_flag,
        outcome = 'open'                                       AS censored_flag,
        application_type = 'Joint App'                         AS joint_flag,
        date_diff('month', issue_date, last_payment_date)      AS months_to_last_payment,
        outcome = 'default' AND last_payment_date IS NULL      AS never_paid_flag,

        -- Borrower fields
        CASE emp_length WHEN '< 1 year' THEN 0
                        ELSE regexp_extract(emp_length, '[0-9]+')::INTEGER
        END                                                    AS emp_length_years,
        (fico_range_low + fico_range_high) / 2                 AS fico_score,
        date_diff('month', first_credit_date, issue_date)      AS credit_history_months,
        CASE WHEN home_ownership IN ('ANY', 'NONE', 'OTHER') THEN 'OTHER'
             ELSE home_ownership END                           AS home_ownership_clean,
        CASE WHEN purpose = 'educational' THEN 'other'
             ELSE purpose END                                  AS purpose_clean,

        -- DTI: -1 and 999 are placeholders for "unknown"
        CASE WHEN dti IS NULL THEN 'missing'
             WHEN dti < 0 OR dti = 999 THEN 'placeholder'
             WHEN dti > 100 THEN 'over 100'
             ELSE 'ok' END                                     AS dti_check,
        CASE WHEN dti >= 0 AND dti <> 999 THEN dti END         AS dti_clean,

        -- Income: zero means unknown; very high values are capped for averages
        CASE WHEN annual_inc IS NULL THEN 'missing'
             WHEN annual_inc = 0 THEN 'zero'
             WHEN annual_inc > getvariable('income_cap') THEN 'over cap'
             ELSE 'ok' END                                     AS income_check,
        CASE WHEN annual_inc > 0
             THEN least(annual_inc, getvariable('income_cap')) END AS annual_inc_clean,

        -- Loss fields, for defaulted loans only
        CASE WHEN outcome = 'default'
             THEN funded_amnt - total_rec_prncp END            AS ead,
        CASE WHEN outcome = 'default'
             THEN recoveries - collection_recovery_fee END     AS net_recovery
    FROM outcomes
),
measures AS (
    SELECT
        *,
        -- Instalment on which payments stopped. Never paid = the first one.
        CASE WHEN default_flag
             THEN coalesce(months_to_last_payment, 0) + 1 END  AS time_to_default_months,
        -- Months the loan was followed. Can exceed the term.
        CASE outcome
             WHEN 'default' THEN coalesce(months_to_last_payment, 0) + 1
             WHEN 'paid' THEN months_to_last_payment
             WHEN 'open' THEN date_diff('month', issue_date, getvariable('last_payment_month'))
        END                                                    AS months_on_book,
        1 - net_recovery / nullif(ead, 0)                      AS lgd_raw,
        -- Principal lost after recoveries. Below zero if more came back than was owed.
        CASE outcome WHEN 'default' THEN ead - net_recovery
                     WHEN 'paid' THEN 0 END                    AS realised_loss
    FROM derived
)
SELECT
    *,
    -- The test for blanks matters: least() and greatest() skip them
    CASE WHEN lgd_raw IS NOT NULL
         THEN greatest(0, least(1, lgd_raw)) END               AS lgd,
    -- Bands include their lower edge. The number in front keeps them in order.
    CASE WHEN fico_score < 660 THEN '1. Under 660'
         WHEN fico_score < 680 THEN '2. 660-679'
         WHEN fico_score < 700 THEN '3. 680-699'
         WHEN fico_score < 720 THEN '4. 700-719'
         WHEN fico_score < 740 THEN '5. 720-739'
         WHEN fico_score >= 740 THEN '6. 740 and over'
         ELSE 'Unknown' END                                    AS fico_band,
    CASE WHEN dti_clean < 10 THEN '1. Under 10'
         WHEN dti_clean < 15 THEN '2. 10 to under 15'
         WHEN dti_clean < 20 THEN '3. 15 to under 20'
         WHEN dti_clean < 25 THEN '4. 20 to under 25'
         WHEN dti_clean < 30 THEN '5. 25 to under 30'
         WHEN dti_clean >= 30 THEN '6. 30 and over'
         ELSE 'Unknown' END                                    AS dti_band,
    CASE WHEN annual_inc_clean < 40000 THEN '1. Under $40k'
         WHEN annual_inc_clean < 60000 THEN '2. $40k to under $60k'
         WHEN annual_inc_clean < 80000 THEN '3. $60k to under $80k'
         WHEN annual_inc_clean < 120000 THEN '4. $80k to under $120k'
         WHEN annual_inc_clean >= 120000 THEN '5. $120k and over'
         ELSE 'Unknown' END                                    AS income_band,
    CASE WHEN int_rate < 8 THEN '1. Under 8%'
         WHEN int_rate < 11 THEN '2. 8% to under 11%'
         WHEN int_rate < 14 THEN '3. 11% to under 14%'
         WHEN int_rate < 17 THEN '4. 14% to under 17%'
         WHEN int_rate >= 17 THEN '5. 17% and over'
         ELSE 'Unknown' END                                    AS rate_band,
    term_months = getvariable('term_months')
        AND issue_date BETWEEN getvariable('issue_start') AND getvariable('issue_end')
        AND NOT outside_credit_policy                          AS in_scope
FROM measures;

CREATE OR REPLACE VIEW loans_scope AS
SELECT * FROM loans_clean WHERE in_scope;
