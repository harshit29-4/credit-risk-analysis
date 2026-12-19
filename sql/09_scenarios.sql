-- Economic context and stress scenarios. Run by src/build_db.py after 08_expected_loss.sql.
--
-- The scenarios raise the chance of default by a stated amount. The amounts are assumptions, not
-- estimates: the loans in scope never saw a recession, and unemployment fell while defaults rose.
-- The share still owed and the share not recovered stay as they are.

CREATE TABLE scenarios (
    place            INTEGER PRIMARY KEY,
    scenario         VARCHAR NOT NULL UNIQUE,
    pd_increase_pct  DOUBLE NOT NULL  -- how many more borrowers default than in the baseline
);
INSERT INTO scenarios VALUES (1, 'Baseline', 0), (2, 'Adverse', 25), (3, 'Severe', 50);

-- The scenario table: loans issued in 2015, with the corrected rates of 08_expected_loss.sql as the
-- baseline. One row per scenario and segment. The actual loss is there for reference
CREATE TABLE scenario_losses AS
WITH groups AS (
    UNPIVOT (SELECT funded_amnt, pd, ead_share, lgd, realised_loss, 'All' AS "All", grade_group AS "Grade",
                    fico_band AS "Credit score", dti_band AS "Debt-to-income", risk_level AS "Risk level"
             FROM loan_losses WHERE issue_year = getvariable('backtest_year'))
    ON "All", "Grade", "Credit score", "Debt-to-income", "Risk level" INTO NAME dimension VALUE segment
), stressed AS (
    SELECT g.*, s.place, s.scenario, s.pd_increase_pct, least(g.pd * (1 + s.pd_increase_pct / 100), 1) AS stressed_pd
    FROM groups g CROSS JOIN scenarios s
)
SELECT dimension, segment, place, scenario, pd_increase_pct, count(*) AS loans, sum(funded_amnt) AS lent,
       100 * avg(stressed_pd)                                         AS pd_pct,
       sum(stressed_pd * funded_amnt * ead_share * lgd)               AS expected_loss,
       100 * sum(stressed_pd * funded_amnt * ead_share * lgd) / sum(funded_amnt) AS expected_loss_rate_pct,
       sum(realised_loss)                                             AS actual_loss
FROM stressed
GROUP BY ALL
ORDER BY dimension, segment, place;

-- One row per state and issue year: how many loans defaulted, how many would have if they had defaulted
-- like all US loans of the same sub-grade and year, and unemployment in the state
CREATE VIEW state_economy AS
WITH unemployment AS (
    SELECT state_code, month, unemployment_rate AS at_issue,
           avg(unemployment_rate) OVER (PARTITION BY state_code ORDER BY month ROWS BETWEEN 1 FOLLOWING AND 36 FOLLOWING) AS during_loan
    FROM econ_state_monthly
), same_grade AS (
    SELECT issue_year, sub_grade, avg(default_flag::INT) AS us_rate
    FROM loan_details WHERE NOT censored_flag GROUP BY ALL
)
SELECT l.issue_year, l.state_code, l.state_name, count(*) AS resolved, count(*) FILTER (l.default_flag) AS defaults,
       sum(g.us_rate)                                                 AS same_grade_defaults,
       avg(u.at_issue)                                                AS unemployment_at_issue,
       avg(u.during_loan)                                             AS unemployment_during_loan
FROM loan_details l
JOIN same_grade g ON g.issue_year = l.issue_year AND g.sub_grade = l.sub_grade
JOIN unemployment u ON u.state_code = l.state_code AND u.month = l.issue_month
WHERE NOT l.censored_flag
GROUP BY ALL;
