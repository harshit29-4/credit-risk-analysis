"""Tests for the database schema and the FRED download, on made-up data.

Usage: python -m unittest discover tests
"""
import sys
import unittest
from pathlib import Path
from unittest import mock

import duckdb

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))
import build_db  # noqa: E402
import columns  # noqa: E402
import config  # noqa: E402
import db  # noqa: E402
import download  # noqa: E402
from test_clean import BASE  # noqa: E402

GOOD = {**BASE, "sub_grade": "B2", "addr_state": "CA", "verification_status": "Verified",
        "installment": 332.0, "total_rec_int": 1900.0}


def build(*loans, min_segment_loans=config.MIN_SEGMENT_LOANS):
    """Clean made-up loans and load them into the schema."""
    con = duckdb.connect()
    db.set_variables(con)
    con.execute(f"SET VARIABLE min_segment_loans = {min_segment_loans}")
    numeric = {n for n, t in columns.TAGS.items() if t["type"] == "number"} - {"id"}
    con.execute("CREATE TABLE loans_raw ("
                + ", ".join(f'"{n}" {"DOUBLE" if n in numeric else "VARCHAR"}' for n in columns.TAGS) + ")")
    for changes in loans:
        row = {**GOOD, **changes}
        con.execute(f"INSERT INTO loans_raw ({', '.join(row)}) VALUES ({', '.join('?' * len(row))})",
                    list(row.values()))
    con.execute((db.SQL_DIR / "00_clean_loans.sql").read_text(encoding="utf-8"))
    months = "generate_series(DATE '2006-01-01', DATE '2021-12-01', INTERVAL 1 MONTH) AS months(m)"
    con.execute(f"""CREATE VIEW fred_national AS SELECT m::DATE AS month, 5.0 AS UNRATE, 1.0 AS FEDFUNDS,
                    200.0 AS CPIAUCSL, 150.0 AS HPIPONM226S, 0 AS USREC FROM {months}""")
    states = ", ".join(f"'{s}'" for s in config.STATES)
    con.execute(f"""CREATE VIEW fred_state AS SELECT m::DATE AS month, state_code, 5.0 AS unemployment_rate
                    FROM {months}, unnest([{states}]) AS states(state_code)""")
    build_db.create_schema(con)
    return con


class Schema(unittest.TestCase):
    def test_good_loans_load_and_pass_the_checks(self):
        con = build({"id": "1"}, {"id": "2", "term": " 60 months"})
        self.assertEqual(con.execute("SELECT count(*) FROM fact_loans").fetchone()[0], 2)
        self.assertEqual(con.execute("SELECT loan_id FROM loans_in_scope").fetchall(), [(1,)])
        con.execute("SET VARIABLE expected_scope_loans = 1")
        checks = con.execute(db.load_queries("01_schema_checks.sql")["checks"]).fetchall()
        self.assertEqual([c for c in checks if c[-1] != "PASS"], [])

    def test_bad_links_and_repeats_are_rejected(self):
        for name, loans in [("state", [{"addr_state": "ZZ"}]), ("sub-grade", [{"sub_grade": "H1"}]),
                            ("purpose", [{"purpose": "boat"}]), ("repeated id", [{"id": "1"}, {"id": "1"}]),
                            ("unknown status", [{"loan_status": "Something new"}])]:
            with self.subTest(name), self.assertRaises(duckdb.ConstraintException):
                build(*loans)

    def test_late_is_an_open_loan_past_its_grace_period(self):
        for status, late, default in [("Current", False, False), ("In Grace Period", False, False),
                                      ("Late (16-30 days)", True, False), ("Late (31-120 days)", True, False),
                                      ("Default", False, True), ("Charged Off", False, True),
                                      ("Fully Paid", False, False)]:
            with self.subTest(status):
                con = build({"loan_status": status})
                self.assertEqual(con.execute("SELECT loan_status, late_flag, default_flag FROM fact_loans")
                                 .fetchone(), (status, late, default))

    def test_definition_checks(self):
        checks = db.load_queries("02_risk_definitions.sql")["checks"]
        con = build({"id": "1"}, {"id": "2", "loan_status": "Charged Off", "total_rec_prncp": 4000,
                                  "recoveries": 1000, "collection_recovery_fee": 180})
        self.assertEqual([c for c in con.execute(checks).fetchall() if c[-1] != "PASS"], [])
        self.assertEqual(con.execute("SELECT ead, net_recovery, realised_loss FROM fact_loans WHERE default_flag")
                         .fetchone(), (6000, 820, 5180))
        con.execute("UPDATE fact_loans SET realised_loss = 5000, late_flag = true WHERE default_flag")
        self.assertEqual({c[0] for c in con.execute(checks).fetchall() if c[-1] != "PASS"},
                         {"Late loan that is not open", "Default where lent <> repaid + recovered + lost (over 1 cent)"})

    def test_segment_metrics(self):
        con = build({"id": "1"}, {"id": "2"}, {"id": "3"},
                    {"id": "4", "loan_status": "Charged Off", "total_rec_prncp": 4000, "total_rec_int": 900,
                     "recoveries": 1000, "collection_recovery_fee": 180},
                    {"id": "5", "loan_status": "Current", "out_prncp": 500})
        # The open loan counts as a loan but is left out of every rate
        self.assertEqual(con.execute("""SELECT loans, resolved, defaults, default_rate_pct, loss_rate_pct,
                                               interest_pct, margin_pct
                                        FROM segment_metrics WHERE dimension = 'Grade' AND issue_year IS NULL""")
                         .fetchall(), [(5, 4, 1, 25.0, 12.95, 16.5, 3.55)])
        checks = con.execute(db.load_queries("04_metrics.sql")["checks"]).fetchall()
        self.assertEqual(len(checks), 14)
        self.assertEqual([c for c in checks if c[-1] != "PASS"], [])

    def test_segment_comparison(self):
        lost = {"loan_status": "Charged Off", "total_rec_prncp": 4000}
        con = build({"id": "1", "home_ownership": "RENT", **lost}, {"id": "2", "home_ownership": "RENT"},
                    {"id": "3", "home_ownership": "OWN", **lost}, {"id": "4", "home_ownership": "OWN"},
                    {"id": "5", "home_ownership": "OWN"}, {"id": "6", "home_ownership": "OWN"},
                    {"id": "7", "home_ownership": "OWN", "loan_status": "Current", "out_prncp": 500})
        # Rent: 1 of 2. Own: 1 of 4, because the open loan is left out. Portfolio: 2 of 6
        rows = con.execute("""SELECT segment, resolved, defaults, risk_ratio, round(excess_defaults, 4),
                                     round(same_grade_ratio, 4), small_sample
                              FROM segment_comparison WHERE dimension = 'Home' ORDER BY segment""").fetchall()
        self.assertEqual(rows, [("OWN", 4, 1, 0.5, -0.3333, 0.75, True), ("RENT", 2, 1, 2.0, 0.3333, 1.5, True)])
        queries = db.load_queries("06_segment_metrics.sql")
        self.assertEqual(con.execute(queries["shortlist"]).fetchall(), [])  # too few loans to qualify
        self.assertEqual(len(con.execute(queries["model_loans"]).fetchall()), 6)
        checks = con.execute(queries["checks"]).fetchall()
        self.assertEqual(len(checks), 16)
        self.assertEqual([c for c in checks if c[-1] != "PASS"], [])

    def test_risk_table(self):
        lost = {"loan_status": "Charged Off", "total_rec_prncp": 4000}
        high_score = {"fico_range_high": 749, "dti": 5.0}
        test = {"dti": 35.0}
        con = build({"id": "1", "dti": 35.0}, {"id": "2", "dti": 27.0, **lost},
                    {"id": "3", "dti": 12.0}, {"id": "4", "dti": 12.0},
                    {"id": "5", **high_score, "fico_range_low": 745},
                    {"id": "6", **high_score, "fico_range_low": 725, "fico_range_high": 729},
                    {"id": "7", "dti": 12.0, "loan_status": "Current", "out_prncp": 500},
                    {"id": "8", "issue_d": "Feb-2015", **test, **lost}, {"id": "9", "issue_d": "Jun-2015", **test, **lost},
                    {"id": "10", "issue_d": "Jul-2015", **test}, {"id": "11", "issue_d": "Jul-2015", "dti": None},
                    min_segment_loans=2)
        # Small bands are merged until each row has two loans. The open loan and 2015 stay out
        rows = con.execute("""SELECT grade_group, fico_group, dti_group, base_loans, pd_pct FROM risk_table
                              ORDER BY version, fico_row, dti_start""").fetchall()
        expected = [("660-679", "Under 25", 2, 0.0), ("660-679", "25 and over", 2, 50.0), ("720 and over", "Any", 2, 0.0)]
        self.assertEqual(rows, [("B", *r) for r in expected] + [("All", *r) for r in expected])
        queries = db.load_queries("07_risk_metrics.sql")
        # The loan with no debt-to-income cannot be scored
        self.assertEqual([r[1:3] for r in con.execute(queries["overall"]).fetchall()], [(3, 50.0)] * 2)
        # Both early loans defaulted against a PD of 50%, so the factor is 2. Only the July loan is checked
        late = con.execute(f"SELECT loans, one_factor, one_factor_pct, observed_pct FROM ({queries['adjustment']}) "
                           "WHERE grade_group = 'Total'").fetchall()
        self.assertEqual(late, [(1, 2.0, 100.0, 0.0)] * 2)
        checks = con.execute(queries["checks"]).fetchall()
        self.assertEqual(len(checks), 8)
        self.assertEqual([c for c in checks if c[-1] != "PASS"], [])

    def test_expected_loss(self):
        lost = {"loan_status": "Charged Off", "total_rec_prncp": 4000, "recoveries": 1000, "collection_recovery_fee": 180}
        con = build({"id": "1"}, {"id": "2"}, {"id": "3"}, {"id": "4", **lost},
                    {"id": "5", "issue_d": "Feb-2015", **lost}, {"id": "6", "issue_d": "Jun-2015"},
                    {"id": "7", "issue_d": "Jul-2015"}, {"id": "8", "issue_d": "Jul-2015", **lost, "recoveries": 0,
                                                         "collection_recovery_fee": 0},
                    {"id": "9", "issue_d": "Jul-2015", "loan_status": "Current", "out_prncp": 500},
                    min_segment_loans=2)
        # One default in four: 6,000 of 10,000 was still owed, and 5,180 of that was lost
        rates = con.execute("SELECT base_defaults, ead_share, round(lgd, 4) FROM loss_rates").fetchall()
        self.assertEqual(rates, [(1, 0.6, 0.8633)])
        # Early 2015: half defaulted against a PD of 25%, so the factor is 2
        self.assertEqual(con.execute("SELECT one_factor, grade_factor FROM pd_factors").fetchall(), [(2.0, 2.0)])
        # 25% of 5,180 without the correction, 50% with it. The open loan is left out
        rows = con.execute("""SELECT loan_id, round(expected_loss_uncorrected, 2), round(expected_loss, 2), realised_loss
                              FROM loan_losses WHERE period LIKE '3%' ORDER BY loan_id""").fetchall()
        self.assertEqual(rows, [(7, 1295.0, 2590.0, 0.0), (8, 1295.0, 2590.0, 6000.0)])
        queries = db.load_queries("08_loss_metrics.sql")
        bridge = [round(r[2] * 1e6, 2) for r in con.execute(queries["bridge"]).fetchall()]
        self.assertEqual(bridge, [2590.0, 2590.0, 0.0, 0.0, 820.0, 6000.0])
        checks = con.execute(queries["checks"]).fetchall()
        self.assertEqual(len(checks), 5)
        self.assertEqual([c for c in checks if c[-1] != "PASS"], [])

    def test_scenarios(self):
        lost = {"loan_status": "Charged Off", "total_rec_prncp": 4000, "total_rec_int": 900}
        con = build({"id": "1"}, {"id": "2"}, {"id": "3"}, {"id": "4", "addr_state": "TX", **lost},
                    {"id": "5", "issue_d": "Feb-2015", **lost}, {"id": "6", "issue_d": "Jun-2015"}, {"id": "7", "issue_d": "Jun-2015"},
                    {"id": "8", "issue_d": "Jul-2015"}, {"id": "9", "issue_d": "Jul-2015", **lost},
                    {"id": "10", "issue_d": "May-2009", **lost}, {"id": "11", "issue_d": "May-2009"},
                    {"id": "12", "issue_d": "Jul-2015", "loan_status": "Current", "out_prncp": 500},
                    min_segment_loans=2)
        # PD is 25%, times 4/3 for early 2015 (1 of 3 defaulted). Each default costs 6,000. Five loans can be scored
        rows = con.execute("""SELECT scenario, loans, round(pd_pct, 2), round(expected_loss), actual_loss
                              FROM scenario_losses WHERE dimension = 'All' ORDER BY place""").fetchall()
        self.assertEqual(rows, [("Baseline", 5, 33.33, 10000, 12000), ("Adverse", 5, 41.67, 12500, 12000),
                                ("Severe", 5, 50.0, 15000, 12000)])
        queries = db.load_queries("09_scenario_metrics.sql")
        # On the two late loans 4,000 was expected and 6,000 lost, so the raised version is 1.5 times as high
        raised = [round(r[0] * 1e6) for r in con.execute(
            f"SELECT if_test_gap_repeats_millions FROM ({queries['scenario_table']})").fetchall()]
        self.assertEqual(raised, [15000, 18750, 22500])
        # Texas had the only default of its year, against 1 in 4 for the same sub-grade. Unemployment is 5% everywhere
        state = con.execute("""SELECT resolved, defaults, same_grade_defaults, unemployment_during_loan
                               FROM state_economy WHERE state_code = 'TX'""").fetchall()
        self.assertEqual(state, [(1, 1, 0.25, 5.0)])
        # The 2009 loans defaulted twice as often as similar 2012 to 2014 loans
        old = con.execute(f"SELECT resolved, more_defaults_pct FROM ({queries['old_loans']}) WHERE issue_year = 2009").fetchall()
        self.assertEqual(old, [(2, 100.0)])
        # Two of five loans defaulted. A paid loan earns 19%, a default costs 60% - 9% = 51%
        margin = con.execute(f"""SELECT round(margin_pct, 6), round(severe_margin_pct, 6), round(break_even_pct, 2)
                                 FROM ({queries['margin']}) WHERE grade_group = 'Total'""").fetchone()
        self.assertEqual(margin, (-9.0, -23.0, -32.14))
        checks = con.execute(queries["checks"]).fetchall()
        self.assertEqual(len(checks), 5)
        self.assertEqual([c for c in checks if c[-1] != "PASS"], [])

    def test_vintage_curves(self):
        lost = {"loan_status": "Charged Off", "issue_d": "Jan-2013", "total_rec_prncp": 1000.0, "total_rec_int": 300.0}
        con = build({"id": "1", "issue_d": "Jan-2013"},
                    {"id": "2", **lost, "last_pymnt_d": "May-2013"},
                    {"id": "3", **lost, "last_pymnt_d": "Dec-2014", "debt_settlement_flag": "Y"},
                    {"id": "4", **lost, "last_pymnt_d": None, "total_rec_prncp": 0.0, "total_rec_int": 0.0})
        curve = dict(con.execute("""SELECT month, defaults_to_date FROM vintage_curves
                                    WHERE cohort_type = 'Year' AND term_months = 36""").fetchall())
        self.assertEqual([curve[m] for m in (1, 4, 5, 23, 24, 44)], [1, 1, 2, 2, 3, 3])
        share = con.execute("SELECT max(default_pct) FROM vintage_curves WHERE cohort = '2013-Q1'").fetchone()[0]
        self.assertEqual(share, 75.0)  # the repaid loan stays in the count
        # 1,300 received covers three instalments of 332, so the settled loan moves to month 4
        dates = con.execute("""SELECT loan_id, default_month, default_month_redated FROM cohort_loans
                               WHERE default_flag ORDER BY loan_id""").fetchall()
        self.assertEqual(dates, [(2, 5, 5), (3, 24, 4), (4, 1, 1)])
        checks = con.execute(db.load_queries("05_cohort_metrics.sql")["checks"]).fetchall()
        self.assertEqual([c for c in checks if c[-1] != "PASS" and not c[0].startswith("Curves by")], [])

    def test_confidence_limits(self):
        con = build({})
        low, high = con.execute("SELECT ci_low(10, 100), ci_high(10, 100)").fetchone()
        self.assertAlmostEqual(low, 5.52, 2)   # Wilson interval for 10 in 100
        self.assertAlmostEqual(high, 17.44, 2)

    def test_dimensions(self):
        con = build({})
        regions = dict(con.execute("SELECT region, count(*) FROM dim_state GROUP BY 1").fetchall())
        self.assertEqual(regions, {"Northeast": 9, "Midwest": 12, "South": 17, "West": 13})
        codes = {r[0] for r in con.execute("SELECT state_code FROM dim_state").fetchall()}
        self.assertEqual(codes, set(config.STATES))
        ranks = con.execute("SELECT sub_grade, grade, sub_grade_rank FROM dim_grade ORDER BY 3").fetchall()
        self.assertEqual((ranks[0], ranks[5], ranks[-1]), (("A1", "A", 1), ("B1", "B", 6), ("G5", "G", 35)))
        self.assertEqual(con.execute("SELECT year_quarter, year_month FROM dim_date WHERE month = '2013-04-01'")
                         .fetchone(), ("2013-Q2", "2013-04"))


class FredDownload(unittest.TestCase):
    def reply(self, url, params, timeout, limit=None):
        names = params["id"].split(",")[:limit]
        text = "\n".join([",".join(["observation_date", *names]), ",".join(["2020-01-01", *names])])
        return mock.Mock(text=text, raise_for_status=lambda: None)

    def test_long_lists_are_split_and_kept_in_order(self):
        series = [f"S{i}" for i in range(26)]
        with mock.patch.object(download.requests, "get", side_effect=self.reply) as get:
            self.assertEqual(download.fetch_fred(series), {"2020-01-01": series})
        self.assertEqual(get.call_count, 3)

    def test_missing_series_raise_an_error(self):
        def short(url, params, timeout):
            return self.reply(url, params, timeout, limit=1)
        with mock.patch.object(download.requests, "get", side_effect=short), self.assertRaises(RuntimeError):
            download.fetch_fred(["A", "B"])


if __name__ == "__main__":
    unittest.main()
