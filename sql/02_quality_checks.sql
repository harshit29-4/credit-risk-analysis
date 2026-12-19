-- Data quality checks on the cleaned loans.
-- Run by src/clean.py, src/smoke_test.py and notebooks/02_data_quality.ipynb.
-- Each query starts with a "-- name:" line.

-- name: checks
-- One row per check: how many rows break the rule, and how many we accept.
WITH footer AS (
    SELECT sum(try_cast(regexp_extract(id, 'policy code 1: ([0-9]+)', 1) AS BIGINT)) AS total
    FROM loans_raw WHERE loan_amnt IS NULL
),
results AS (
    SELECT 1 AS n, 'Totals' AS area, 'Loans lost or added while cleaning' AS check_name,
           abs((SELECT count(*) FROM loans_raw WHERE loan_amnt IS NOT NULL)
               - (SELECT count(*) FROM loans_clean)) AS failing, 0 AS accepted
    UNION ALL SELECT 2, 'Totals', 'Dollars different from LendingClub''s own total',
           (SELECT abs(sum(funded_amnt) - (SELECT total FROM footer))::BIGINT FROM loans_clean), 0
    UNION ALL SELECT 3, 'Totals', 'Loans different from the expected scope',
           (SELECT abs(count(*) - getvariable('expected_scope_loans')) FROM loans_scope), 0
    UNION ALL SELECT 4, 'Totals', 'Repeated loan ids',
           (SELECT count(*) - count(DISTINCT id) FROM loans_clean), 0

    UNION ALL SELECT 5, 'Completeness', 'No outcome assigned',
           (SELECT count(*) FILTER (outcome IS NULL) FROM loans_clean), 0
    UNION ALL SELECT 6, 'Completeness', 'Blank in a key field (scope)',
           (SELECT count(*) FILTER (issue_date IS NULL OR grade IS NULL OR int_rate IS NULL
                OR fico_score IS NULL OR funded_amnt IS NULL OR purpose_clean IS NULL
                OR addr_state IS NULL OR months_on_book IS NULL) FROM loans_scope), 0
    UNION ALL SELECT 7, 'Completeness', 'DTI unknown (scope)',
           (SELECT count(*) FILTER (dti_clean IS NULL) FROM loans_scope), 3
    UNION ALL SELECT 8, 'Completeness', 'Income unknown (scope)',
           (SELECT count(*) FILTER (annual_inc_clean IS NULL) FROM loans_scope), 2

    UNION ALL SELECT 9, 'Ranges', 'Interest rate outside 5% to 31%',
           (SELECT count(*) FILTER (int_rate NOT BETWEEN 5 AND 31) FROM loans_clean), 0
    UNION ALL SELECT 10, 'Ranges', 'FICO outside 300 to 850',
           (SELECT count(*) FILTER (fico_score NOT BETWEEN 300 AND 850) FROM loans_clean), 0
    UNION ALL SELECT 11, 'Ranges', 'DTI over 100 (scope)',
           (SELECT count(*) FILTER (dti_clean > 100) FROM loans_scope), 4
    UNION ALL SELECT 12, 'Ranges', 'Funded more than requested',
           (SELECT count(*) FILTER (funded_amnt > loan_amnt) FROM loans_clean), 0
    UNION ALL SELECT 13, 'Ranges', 'LGD outside 0 to 1',
           (SELECT count(*) FILTER (lgd NOT BETWEEN 0 AND 1) FROM loans_clean), 0
    UNION ALL SELECT 13.5, 'Ranges', 'Loss fields filled for a loan that did not default',
           (SELECT count(*) FILTER (outcome <> 'default' AND (lgd IS NOT NULL OR ead IS NOT NULL
                OR time_to_default_months IS NOT NULL)) FROM loans_clean), 0

    UNION ALL SELECT 14, 'Dates', 'Last payment before issue',
           (SELECT count(*) FILTER (last_payment_date < issue_date) FROM loans_clean), 0
    UNION ALL SELECT 15, 'Dates', 'Last payment after the data ends',
           (SELECT count(*) FILTER (last_payment_date > getvariable('last_payment_month')) FROM loans_clean), 0
    UNION ALL SELECT 16, 'Dates', 'Credit history starts after issue',
           (SELECT count(*) FILTER (first_credit_date > issue_date) FROM loans_clean), 0
    UNION ALL SELECT 17, 'Dates', 'Default month below 1',
           (SELECT count(*) FILTER (time_to_default_months < 1) FROM loans_clean), 0

    UNION ALL SELECT 18, 'Balances', 'Open loan: lent - repaid <> still owed (over $1)',
           (SELECT count(*) FILTER (outcome = 'open' AND abs(funded_amnt - total_rec_prncp - out_prncp) > 1)
            FROM loans_clean), 0
    UNION ALL SELECT 19, 'Balances', 'Paid loan not fully repaid (over $1)',
           (SELECT count(*) FILTER (outcome = 'paid' AND abs(funded_amnt - total_rec_prncp) > 1)
            FROM loans_clean), 4
    UNION ALL SELECT 20, 'Balances', 'Charged-off loan still shows a balance',
           (SELECT count(*) FILTER (status_clean = 'Charged Off' AND out_prncp > 0) FROM loans_clean), 0
    UNION ALL SELECT 21, 'Balances', 'Defaulted loan repaid more than was lent',
           (SELECT count(*) FILTER (ead < 0) FROM loans_clean), 0
    UNION ALL SELECT 22, 'Balances', 'Payments do not add up to their parts (over $1)',
           (SELECT count(*) FILTER (abs(total_pymnt - total_rec_prncp - total_rec_int
                - total_rec_late_fee - recoveries) > 1) FROM loans_clean), 0
)
SELECT area, check_name, failing, accepted,
       CASE WHEN failing <= accepted THEN 'PASS' ELSE 'FAIL' END AS result
FROM results
ORDER BY n;

-- name: flagged_rows
-- Rows that were kept but marked, in the whole file and in scope.
SELECT reason, count(*) AS all_loans, count(*) FILTER (in_scope) AS in_scope
FROM (
    SELECT in_scope, unnest(list_filter([
        CASE WHEN dti_check = 'missing' THEN 'DTI missing' END,
        CASE WHEN dti_check = 'placeholder' THEN 'DTI placeholder (-1 or 999), set to unknown' END,
        CASE WHEN dti_check = 'over 100' THEN 'DTI over 100, kept' END,
        CASE WHEN income_check = 'missing' THEN 'Income missing' END,
        CASE WHEN income_check = 'zero' THEN 'Income zero, set to unknown' END,
        CASE WHEN income_check = 'over cap' THEN 'Income over $1 million, capped' END,
        CASE WHEN joint_flag THEN 'Joint application' END,
        CASE WHEN outside_credit_policy THEN 'Outside the credit policy' END,
        CASE WHEN never_paid_flag THEN 'Defaulted without any payment' END,
        CASE WHEN time_to_default_months > term_months THEN 'Defaulted after the planned term' END,
        CASE WHEN lgd_raw < 0 THEN 'LGD below 0, capped' END,
        CASE WHEN ead = 0 THEN 'Defaulted with nothing owed, no LGD' END,
        CASE WHEN outcome = 'open' AND out_prncp = 0 THEN 'Open but nothing owed' END,
        CASE WHEN emp_length_years IS NULL THEN 'Employment length unknown' END,
        CASE WHEN revol_util > 100 THEN 'Card use over 100% of limit, kept' END
    ], lambda x: x IS NOT NULL)) AS reason
    FROM loans_clean
)
GROUP BY reason
ORDER BY in_scope DESC, all_loans DESC;

-- name: outcomes_by_year
SELECT issue_year, count(*) AS loans,
       count(*) FILTER (default_flag) AS defaults,
       count(*) FILTER (censored_flag) AS open_loans,
       round(100 * avg(default_flag::INT) FILTER (NOT censored_flag), 2) AS default_rate_pct,
       round(sum(ead) / 1e6, 1) AS ead_millions,
       round(sum(realised_loss) / 1e6, 1) AS loss_millions,
       round(100 * sum(realised_loss) FILTER (default_flag) / sum(ead), 1) AS lgd_dollar_weighted_pct
FROM loans_scope
GROUP BY issue_year
ORDER BY issue_year;

-- name: missing_columns
-- Source and cleaned columns in the scope file with blanks, most blank first.
SELECT column_name, null_percentage::DOUBLE AS missing_pct
FROM (SUMMARIZE loans_scope)
WHERE null_percentage > 0
ORDER BY missing_pct DESC, column_name;

-- name: missing_by_quarter
-- Share of loans with a blank, for one column from each group that starts late.
SELECT issue_quarter,
       round(100 * avg((tot_cur_bal IS NULL)::INT), 1) AS tot_cur_bal,
       round(100 * avg((bc_util IS NULL)::INT), 1) AS bc_util,
       round(100 * avg((num_sats IS NULL)::INT), 1) AS num_sats
FROM loans_scope
GROUP BY issue_quarter
ORDER BY issue_quarter;

-- name: band_counts
SELECT band_type, band, count(*) AS loans,
       round(100.0 * count(*) / sum(count(*)) OVER (PARTITION BY band_type), 1) AS share_pct
FROM (
    UNPIVOT (SELECT fico_band, dti_band, income_band, rate_band FROM loans_scope)
    ON fico_band, dti_band, income_band, rate_band INTO NAME band_type VALUE band
)
GROUP BY band_type, band
ORDER BY band_type, band;

-- name: distributions
-- Loan counts by value, ready for histograms.
SELECT 'FICO score' AS measure, floor(fico_score / 10) * 10 AS bin, count(*) AS loans
FROM loans_scope GROUP BY ALL
UNION ALL
SELECT 'DTI', floor(dti_clean / 2) * 2, count(*)
FROM loans_scope WHERE dti_clean <= 50 GROUP BY ALL
UNION ALL
SELECT 'Yearly income ($ thousand)', floor(annual_inc_clean / 10000) * 10, count(*)
FROM loans_scope WHERE annual_inc_clean <= 250000 GROUP BY ALL
UNION ALL
SELECT 'Interest rate (%)', floor(int_rate), count(*)
FROM loans_scope GROUP BY ALL
ORDER BY measure, bin;
