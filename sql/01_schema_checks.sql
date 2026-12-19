-- Checks on the star schema. Run by src/build_db.py and src/smoke_test.py.
-- DuckDB already enforces the keys; the link checks here confirm it independently.

-- name: checks
WITH results AS (
    SELECT 1 AS n, 'Unique keys' AS area, 'Repeated loan_id' AS check_name,
           (SELECT count(*) - count(DISTINCT loan_id) FROM fact_loans) AS failing
    UNION ALL SELECT 2, 'Unique keys', 'Repeated state and month',
           (SELECT count(*) - count(DISTINCT (state_code, month)) FROM econ_state_monthly)

    UNION ALL SELECT 3, 'Links', 'Loans without a matching issue month',
           (SELECT count(*) FROM fact_loans f ANTI JOIN dim_date d ON f.issue_month = d.month)
    UNION ALL SELECT 4, 'Links', 'Loans with an unknown last payment month',
           (SELECT count(*) FROM (SELECT * FROM fact_loans WHERE last_payment_month IS NOT NULL) f
            ANTI JOIN dim_date d ON f.last_payment_month = d.month)
    UNION ALL SELECT 5, 'Links', 'Loans without a matching sub-grade',
           (SELECT count(*) FROM fact_loans ANTI JOIN dim_grade USING (sub_grade))
    UNION ALL SELECT 6, 'Links', 'Loans without a matching state',
           (SELECT count(*) FROM fact_loans ANTI JOIN dim_state USING (state_code))
    UNION ALL SELECT 7, 'Links', 'Loans without a matching purpose',
           (SELECT count(*) FROM fact_loans ANTI JOIN dim_purpose USING (purpose))
    UNION ALL SELECT 8, 'Links', 'Loans without state unemployment at issue',
           (SELECT count(*) FROM fact_loans f ANTI JOIN econ_state_monthly e
            ON f.state_code = e.state_code AND f.issue_month = e.month)

    UNION ALL SELECT 9, 'Completeness', 'Months missing from econ_monthly',
           (SELECT count(*) FROM dim_date ANTI JOIN econ_monthly USING (month))
    UNION ALL SELECT 10, 'Completeness', 'State months missing from econ_state_monthly',
           (SELECT (SELECT count(*) FROM dim_date) * (SELECT count(*) FROM dim_state)
                   - (SELECT count(*) FROM econ_state_monthly))

    UNION ALL SELECT 11, 'Totals', 'Loans in scope different from expected',
           (SELECT abs(count(*) - getvariable('expected_scope_loans')) FROM loans_in_scope)
    UNION ALL SELECT 12, 'Totals', 'Loans added or lost when joining every table',
           (SELECT abs(count(*) - (SELECT count(*) FROM fact_loans))
            FROM fact_loans f
            JOIN dim_date d ON f.issue_month = d.month
            JOIN dim_grade USING (sub_grade)
            JOIN dim_state s ON f.state_code = s.state_code
            JOIN dim_purpose USING (purpose)
            JOIN econ_monthly m ON f.issue_month = m.month
            JOIN econ_state_monthly e ON f.state_code = e.state_code AND f.issue_month = e.month)
)
SELECT area, check_name, failing, CASE WHEN failing = 0 THEN 'PASS' ELSE 'FAIL' END AS result
FROM results
ORDER BY n;
