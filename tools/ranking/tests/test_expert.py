import csv
import tempfile
import unittest
from pathlib import Path

from ranking import expert_labels as el
from ranking import expert_pairs as ep

SHIPPED = ep.data.PACKAGE_ROOT / "expert" / "pairs.csv"

TEMPLATE_ROWS = [
    {"pair_id": "P001", "scenario_id": "s1-000001", "scenario_text": "teks satu", "a_cand_id": "p1", "b_cand_id": "p2", "choice": "", "confidence": "", "rater_id": ""},
    {"pair_id": "P002", "scenario_id": "s1-000002", "scenario_text": "teks dua", "a_cand_id": "p3", "b_cand_id": "p4", "choice": "", "confidence": "", "rater_id": ""},
    {"pair_id": "P003", "scenario_id": "s1-000003", "scenario_text": "teks tiga", "a_cand_id": "p5", "b_cand_id": "p6", "choice": "", "confidence": "", "rater_id": ""},
]
COLUMNS = ["pair_id", "scenario_id", "scenario_text", "a_cand_id", "b_cand_id", "choice", "confidence", "rater_id"]


class LoaderTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)
        self.template = self.dir / "template.csv"
        ep.write_csv(self.template, TEMPLATE_ROWS, COLUMNS)

    def tearDown(self):
        self.tmp.cleanup()

    def write(self, edits, name="filled.csv"):
        rows = [dict(r) for r in TEMPLATE_ROWS]
        for idx, patch in edits.items():
            rows[idx].update(patch)
        path = self.dir / name
        ep.write_csv(path, rows, COLUMNS)
        return path

    def test_blank_template_has_zero_labels(self):
        result = el.load_filled(self.template, self.template)
        self.assertTrue(result.valid)
        self.assertEqual((result.n_rows, result.n_blank, result.n_filled), (3, 3, 0))
        self.assertIn("zero expert supervision", el.describe(result))

    def test_valid_rows_become_preferences(self):
        path = self.write(
            {
                0: {"choice": "a", "confidence": "4", "rater_id": "R01"},
                1: {"choice": "B", "confidence": "5", "rater_id": "R01"},
                2: {"choice": "equal", "confidence": "1", "rater_id": "R01"},
            }
        )
        result = el.load_filled(path, self.template)
        self.assertTrue(result.valid, result.errors)
        self.assertEqual(result.n_filled, 3)
        prefs = {p["pair_id"]: p for p in result.preferences()}
        self.assertEqual((prefs["P001"]["winner"], prefs["P001"]["loser"]), ("p1", "p2"))
        self.assertEqual((prefs["P002"]["winner"], prefs["P002"]["loser"]), ("p4", "p3"))
        self.assertTrue(prefs["P003"]["equal"])
        self.assertAlmostEqual(prefs["P002"]["weight"], 1.0)
        self.assertEqual(result.raters(), ["R01"])

    def test_partial_fill_keeps_blank_rows_out(self):
        path = self.write({1: {"choice": "A", "confidence": "3", "rater_id": "R02"}})
        result = el.load_filled(path, self.template)
        self.assertTrue(result.valid)
        self.assertEqual((result.n_filled, result.n_blank), (1, 2))

    def test_rejects_bad_choice(self):
        path = self.write({0: {"choice": "C", "confidence": "3", "rater_id": "R01"}})
        result = el.load_filled(path)
        self.assertFalse(result.valid)
        self.assertEqual(result.n_filled, 0)

    def test_rejects_bad_confidence(self):
        for bad in ("0", "6", "x", ""):
            path = self.write({0: {"choice": "A", "confidence": bad, "rater_id": "R01"}})
            self.assertFalse(el.load_filled(path).valid, bad)

    def test_requires_rater_id_and_rejects_emails(self):
        self.assertFalse(el.load_filled(self.write({0: {"choice": "A", "confidence": "3", "rater_id": ""}})).valid)
        self.assertFalse(el.load_filled(self.write({0: {"choice": "A", "confidence": "3", "rater_id": "budi@contoh.id"}})).valid)
        self.assertFalse(el.load_filled(self.write({0: {"choice": "A", "confidence": "3", "rater_id": "Budi Santoso"}})).valid)

    def test_choice_empty_with_other_fields_is_error(self):
        path = self.write({0: {"choice": "", "confidence": "3", "rater_id": "R01"}})
        self.assertFalse(el.load_filled(path).valid)

    def test_duplicate_rater_rows(self):
        rows = [dict(TEMPLATE_ROWS[0]), dict(TEMPLATE_ROWS[0])]
        for r in rows:
            r.update({"choice": "A", "confidence": "3", "rater_id": "R01"})
        path = self.dir / "dup.csv"
        ep.write_csv(path, rows, COLUMNS)
        result = el.load_filled(path, self.template)
        self.assertFalse(result.valid)
        self.assertEqual(result.n_filled, 1)

    def test_two_raters_same_pair_allowed(self):
        rows = [dict(TEMPLATE_ROWS[0]), dict(TEMPLATE_ROWS[0])]
        rows[0].update({"choice": "A", "confidence": "3", "rater_id": "R01"})
        rows[1].update({"choice": "B", "confidence": "4", "rater_id": "R02"})
        path = self.dir / "two.csv"
        ep.write_csv(path, rows, COLUMNS)
        result = el.load_filled(path, self.template)
        self.assertTrue(result.valid, result.errors)
        self.assertEqual(result.raters(), ["R01", "R02"])

    def test_locked_columns_must_match_template(self):
        path = self.write({0: {"choice": "A", "confidence": "3", "rater_id": "R01", "a_cand_id": "p9"}})
        self.assertFalse(el.load_filled(path, self.template).valid)
        path = self.write({0: {"choice": "A", "confidence": "3", "rater_id": "R01", "pair_id": "P999"}})
        self.assertFalse(el.load_filled(path, self.template).valid)

    def test_missing_columns(self):
        path = self.dir / "short.csv"
        with open(path, "w", newline="", encoding="utf-8") as handle:
            writer = csv.writer(handle)
            writer.writerow(["pair_id", "choice"])
            writer.writerow(["P001", "A"])
        self.assertFalse(el.load_filled(path).valid)

    def test_strict_raises(self):
        path = self.write({0: {"choice": "Z", "confidence": "3", "rater_id": "R01"}})
        with self.assertRaises(el.ExpertFileError):
            el.load_filled(path, strict=True)

    def test_excel_bom_is_accepted(self):
        result = el.load_filled(self.template)
        self.assertEqual(result.n_rows, 3)


@unittest.skipUnless(SHIPPED.exists(), "pairs.csv not generated")
class ShippedTemplateTests(unittest.TestCase):
    def test_template_shape(self):
        header, rows = el.read_csv_rows(SHIPPED)
        self.assertEqual(header, ep.COLUMNS)
        self.assertEqual(len(rows), 80)
        self.assertEqual(len({r["pair_id"] for r in rows}), 80)

    def test_template_is_unfilled(self):
        result = el.load_filled(SHIPPED, SHIPPED)
        self.assertTrue(result.valid)
        self.assertEqual(result.n_filled, 0)
        self.assertEqual(result.n_blank, 80)

    def test_pairs_are_distinct_candidates_in_own_scenario(self):
        header, rows = el.read_csv_rows(SHIPPED)
        for r in rows:
            self.assertNotEqual(r["a_cand_id"], r["b_cand_id"])
            self.assertTrue(r["scenario_text"].startswith("Merapi berstatus"))
            self.assertTrue(r["a_name"] and r["b_name"])

    def test_template_has_no_simulator_hints(self):
        text = SHIPPED.read_text(encoding="utf-8-sig").lower()
        for word in ("sim_", "utility", "rule_", "simulator"):
            self.assertNotIn(word, text)

    def test_ab_positions_are_balanced(self):
        key = ep.data.DEFAULT_DATA_DIR / "pairs_key.csv"
        if not key.exists():
            self.skipTest("pairs_key.csv not present")
        _, rows = el.read_csv_rows(key)
        a = sum(1 for r in rows if r["sim_prefers"] == "A")
        self.assertTrue(30 <= a <= 50)


if __name__ == "__main__":
    unittest.main()
