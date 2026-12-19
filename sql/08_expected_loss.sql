-- Expected loss: how many dollars of a group of loans will probably be lost.
-- Run by src/build_db.py after 07_risk_scoring.sql. The years and dates are set in src/config.py.
--
--   expected loss = chance of default x dollars lent x share still owed at default x share of that not recovered
--                   (PD)                               (EAD share)                  (LGD)
--
-- All three rates are looked up from past loans, never from the loans they are tested on:
--   PD            the risk table (loans issued 2012 to 2014), times a correction for each grade from
--                 loans issued January to June 2015
--   EAD share     dollars still owed / dollars lent, on 2012 to 2014 loans that defaulted, by grade
--   LGD           dollars lost / dollars still owed, on the same loans, by grade
--
-- The test is on loans issued July to December 2015, which played no part in any of the three.

-- How much is lost when a loan defaults, by grade. Shares of dollars, so large loans count for more
CREATE TABLE loss_rates AS
SELECT CASE WHEN grade IN ('F', 'G') THEN 'F-G' ELSE grade END        AS grade_group,
       count(*)                                                       AS base_defaults,
       sum(ead) / sum(funded_amnt)                                    AS ead_share,
       sum(realised_loss) / sum(ead)                                  AS lgd
FROM loan_details
WHERE default_flag AND list_contains(getvariable('base_years'), issue_year)
GROUP BY ALL
ORDER BY grade_group;

-- The correction for drift: observed defaults / predicted defaults of the early 2015 loans. one_factor is
-- the same for every loan, grade_factor differs by grade. Same method as the adjustment in 07_risk_scoring.sql
CREATE TABLE pd_factors AS
SELECT grade_group, count(*) AS early_loans, count(*) FILTER (default_flag) AS early_defaults,
       100.0 * sum(count(*) FILTER (default_flag)) OVER () / sum(sum(pd_pct)) OVER () AS one_factor,
       100.0 * count(*) FILTER (default_flag) / sum(pd_pct)           AS grade_factor
FROM scored_loans
WHERE version = 'With grade' AND issue_year = getvariable('backtest_year') AND issue_month <= getvariable('adjust_end')
GROUP BY grade_group
ORDER BY grade_group;

-- One row per loan with a known outcome: what it was expected to lose and what it did lose.
-- expected_loss is the version to use. The other two show what the correction changes.
CREATE VIEW loan_losses AS
SELECT s.loan_id, s.issue_year, s.issue_month,
       CASE WHEN list_contains(getvariable('base_years'), s.issue_year) THEN '1. 2012 to 2014 (sets the rates)'
            WHEN s.issue_month <= getvariable('adjust_end') THEN '2. Early 2015 (sets the correction)'
            ELSE '3. Late 2015 (the test)' END                        AS period,
       s.grade_group, s.fico_group, s.dti_group, s.fico_band, s.dti_band, s.risk_level, l.funded_amnt, l.int_rate, s.default_flag,
       s.pd_pct / 100                                                 AS pd_uncorrected,
       least(s.pd_pct / 100 * f.grade_factor, 1)                      AS pd,
       r.ead_share, r.lgd,
       s.pd_pct / 100 * l.funded_amnt * r.ead_share * r.lgd           AS expected_loss_uncorrected,
       least(s.pd_pct / 100 * f.one_factor, 1) * l.funded_amnt * r.ead_share * r.lgd   AS expected_loss_one_factor,
       least(s.pd_pct / 100 * f.grade_factor, 1) * l.funded_amnt * r.ead_share * r.lgd AS expected_loss,
       coalesce(l.ead, 0)                                             AS owed_at_default,
       l.realised_loss
FROM scored_loans s
JOIN loan_details l USING (loan_id)
JOIN loss_rates r USING (grade_group)
JOIN pd_factors f USING (grade_group)
WHERE s.version = 'With grade';
