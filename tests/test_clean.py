"""Tests for the cleaning rules, on small made-up loans.

Usage: python -m unittest discover tests
"""
import sys
import unittest
from pathlib import Path

import duckdb

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))
import columns  # noqa: E402
import db  # noqa: E402

BASE = {
    "id": "1", "loan_amnt": 10000, "funded_amnt": 10000, "term": " 36 months", "int_rate": 12.0,
    "grade": "B", "issue_d": "Jan-2013", "last_pymnt_d": "Jan-2016", "earliest_cr_line": "Jan-2003",
    "loan_status": "Fully Paid", "total_rec_prncp": 10000, "recoveries": 0,
    "collection_recovery_fee": 0, "out_prncp": 0, "dti": 15.0, "annual_inc": 50000,
    "fico_range_low": 675, "fico_range_high": 679, "emp_length": "3 years",
    "home_ownership": "RENT", "purpose": "car", "application_type": "Individual",
}


def clean(view="loans_clean", **changes):
    """Run one made-up loan through the cleaning SQL; return it as a dict, or None."""
    con = duckdb.connect()
    db.set_variables(con)
    row = {**BASE, **changes}
    numeric = {n for n, t in columns.TAGS.items() if t["type"] == "number"} - {"id"}
    definition = ", ".join(f'"{n}" {"DOUBLE" if n in numeric else "VARCHAR"}' for n in columns.TAGS)
    con.execute(f"CREATE TABLE loans_raw ({definition})")
    names = ", ".join(f'"{n}"' for n in row)
    con.execute(f"INSERT INTO loans_raw ({names}) VALUES ({', '.join('?' * len(row))})", list(row.values()))
    con.execute((db.SQL_DIR / "00_clean_loans.sql").read_text(encoding="utf-8"))
    cursor = con.execute(f"SELECT * FROM {view}")
    found = cursor.fetchone()
    return dict(zip([d[0] for d in cursor.description], found)) if found else None


class Outcomes(unittest.TestCase):
    def test_paid(self):
        loan = clean()
        self.assertEqual((loan["outcome"], loan["default_flag"], loan["censored_flag"]), ("paid", False, False))
        self.assertEqual(loan["months_on_book"], 36)
        self.assertEqual(loan["realised_loss"], 0)
        self.assertIsNone(loan["ead"])
        self.assertIsNone(loan["lgd"])
        self.assertIsNone(loan["time_to_default_months"])

    def test_open_is_followed_to_the_end_of_the_data(self):
        loan = clean(loan_status="Current", issue_d="Dec-2015", last_pymnt_d="Mar-2019", total_rec_prncp=9000)
        self.assertTrue(loan["censored_flag"])
        self.assertFalse(loan["default_flag"])
        self.assertEqual(loan["months_on_book"], 39)
        self.assertIsNone(loan["realised_loss"])

    def test_unknown_status_gets_no_outcome(self):
        self.assertIsNone(clean(loan_status="Something new")["outcome"])

    def test_title_rows_are_dropped(self):
        self.assertIsNone(clean(loan_amnt=None))


class Losses(unittest.TestCase):
    def default(self, **changes):
        return clean(**{"loan_status": "Charged Off", "last_pymnt_d": "Nov-2013", "total_rec_prncp": 4000,
                        "recoveries": 1000, "collection_recovery_fee": 100, **changes})

    def test_loss_arithmetic(self):
        loan = self.default()
        self.assertEqual(loan["ead"], 6000)
        self.assertEqual(loan["net_recovery"], 900)
        self.assertAlmostEqual(loan["lgd"], 0.85)
        self.assertEqual(loan["realised_loss"], 5100)
        self.assertEqual(loan["time_to_default_months"], 11)

    def test_never_paid_defaults_on_first_instalment(self):
        loan = self.default(last_pymnt_d=None, total_rec_prncp=0)
        self.assertTrue(loan["never_paid_flag"])
        self.assertEqual((loan["time_to_default_months"], loan["months_on_book"]), (1, 1))

    def test_default_after_the_term_is_kept(self):
        self.assertEqual(self.default(last_pymnt_d="Aug-2016")["time_to_default_months"], 44)

    def test_lgd_is_capped_but_the_raw_value_is_kept(self):
        loan = self.default(total_rec_prncp=9500)
        self.assertEqual(loan["lgd"], 0)
        self.assertAlmostEqual(loan["lgd_raw"], -0.8)

    def test_nothing_owed_gives_no_lgd(self):
        loan = self.default(total_rec_prncp=10000)
        self.assertEqual(loan["ead"], 0)
        self.assertIsNone(loan["lgd"])


class Borrowers(unittest.TestCase):
    def test_dti(self):
        for value, cleaned, check, band in [
            (0, 0, "ok", "1. Under 10"), (9.99, 9.99, "ok", "1. Under 10"),
            (10, 10, "ok", "2. 10 to under 15"), (30, 30, "ok", "6. 30 and over"),
            (120, 120, "over 100", "6. 30 and over"), (999, None, "placeholder", "Unknown"),
            (-1, None, "placeholder", "Unknown"), (None, None, "missing", "Unknown"),
        ]:
            with self.subTest(dti=value):
                loan = clean(dti=value)
                self.assertEqual((loan["dti_clean"], loan["dti_check"], loan["dti_band"]), (cleaned, check, band))
                self.assertEqual(loan["dti"], value)

    def test_income(self):
        for value, cleaned, check, band in [
            (39999, 39999, "ok", "1. Under $40k"), (40000, 40000, "ok", "2. $40k to under $60k"),
            (120000, 120000, "ok", "5. $120k and over"), (9e6, 1e6, "over cap", "5. $120k and over"),
            (0, None, "zero", "Unknown"), (None, None, "missing", "Unknown"),
        ]:
            with self.subTest(income=value):
                loan = clean(annual_inc=value)
                self.assertEqual((loan["annual_inc_clean"], loan["income_check"], loan["income_band"]),
                                 (cleaned, check, band))

    def test_employment_length(self):
        for text, years in [("< 1 year", 0), ("1 year", 1), ("10+ years", 10), (None, None)]:
            with self.subTest(text=text):
                self.assertEqual(clean(emp_length=text)["emp_length_years"], years)

    def test_fico_and_rate_bands(self):
        self.assertEqual(clean()["fico_score"], 677)
        self.assertEqual(clean()["fico_band"], "2. 660-679")
        self.assertEqual(clean(fico_range_low=680, fico_range_high=684)["fico_band"], "3. 680-699")
        self.assertEqual(clean(int_rate=7.99)["rate_band"], "1. Under 8%")
        self.assertEqual(clean(int_rate=17)["rate_band"], "5. 17% and over")

    def test_merged_categories(self):
        self.assertEqual(clean(home_ownership="ANY")["home_ownership_clean"], "OTHER")
        self.assertEqual(clean(home_ownership="OWN")["home_ownership_clean"], "OWN")
        self.assertEqual(clean(purpose="educational")["purpose_clean"], "other")


class Scope(unittest.TestCase):
    def test_edges(self):
        for changes, expected in [
            ({"issue_d": "Jan-2012"}, True), ({"issue_d": "Dec-2015", "last_pymnt_d": "Dec-2018"}, True),
            ({"issue_d": "Dec-2011"}, False), ({"issue_d": "Jan-2016", "last_pymnt_d": "Dec-2018"}, False),
            ({"term": " 60 months"}, False),
            ({"loan_status": "Does not meet the credit policy. Status:Fully Paid"}, False),
        ]:
            with self.subTest(**changes):
                self.assertEqual(clean("loans_scope", **changes) is not None, expected)


if __name__ == "__main__":
    unittest.main()
