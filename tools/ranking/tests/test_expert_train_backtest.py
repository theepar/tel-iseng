import csv
import tempfile
import unittest
from pathlib import Path

import numpy as np

from ranking import backtest, data, expert_train, train

SNAPSHOT = data.DEFAULT_DATA_DIR / data.SNAPSHOT_NAME
TEMPLATE = data.PACKAGE_ROOT / "expert" / "pairs.csv"


def filled_copy(directory, n_fill=6):
    with open(TEMPLATE, newline="", encoding="utf-8-sig") as handle:
        reader = csv.DictReader(handle)
        fields = reader.fieldnames
        rows = list(reader)
    for i, r in enumerate(rows[:n_fill]):
        r["choice"] = "A" if i % 2 == 0 else "B"
        r["confidence"] = "4"
        r["rater_id"] = "T1"
    path = Path(directory) / "filled.csv"
    with open(path, "w", newline="", encoding="utf-8-sig") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields)
        writer.writeheader()
        writer.writerows(rows)
    return path


class ExpertTrainTests(unittest.TestCase):
    def test_shipped_template_gives_zero(self):
        result = expert_train.load_expert(TEMPLATE, TEMPLATE)
        self.assertEqual(result.n_filled, 0)
        self.assertEqual(result.preferences(), [])

    def test_missing_file_gives_zero(self):
        result = expert_train.load_expert(Path(tempfile.gettempdir()) / "no-such-expert-file.csv")
        self.assertEqual(result.n_filled, 0)

    @unittest.skipUnless(SNAPSHOT.exists(), "snapshot missing")
    def test_filled_rows_become_training_pairs(self):
        ctx = data.load_context(open_only=False)
        with tempfile.TemporaryDirectory() as tmp:
            path = filled_copy(tmp)
            result = expert_train.load_expert(path, TEMPLATE)
        self.assertEqual(result.n_filled, 6)
        rows = expert_train.expert_feature_rows(ctx, result.preferences())
        self.assertEqual(len(rows), 6)
        names = train.feature_sets()["core"]
        win, lose, weights = expert_train.expert_matrices(rows, names)
        self.assertEqual(win.shape, (6, len(names)))
        self.assertTrue(np.allclose(weights, 0.8))
        self.assertGreater(np.abs(win - lose).sum(), 0.0)
        self.assertEqual(train.label_source(len(rows)), "simulated exposure score; expert pairs: 6")


class BacktestDefinitionTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.facts = backtest.load_facts()
        cls.stages = backtest.stage_definitions(cls.facts)

    def test_stage_dates_and_radii_come_from_the_facts_file(self):
        ids = {s["id"]: s for s in self.stages}
        self.assertEqual(ids["awas_2010-10-25"]["headline_km"], 10.0)
        self.assertEqual(ids["awas_2010-11-03"]["headline_km"], 15.0)
        self.assertEqual(ids["awas_2010-11-04"]["headline_km"], 20.0)
        self.assertIn("awas_relaxed_2010-11-14", ids)
        self.assertIn("siaga_2010-10-21", ids)

    def test_siaga_stage_is_flagged_as_not_2010_specific(self):
        siaga = [s for s in self.stages if s["level"] == "siaga"][0]
        self.assertIn("2020-2024", siaga["radius_note"])

    def test_published_radius_sectors(self):
        ids = {s["id"]: s for s in self.stages}
        s3 = ids["awas_2010-11-03"]
        self.assertEqual(backtest.published_radius_km(s3, 200.0), 15.0)
        self.assertEqual(backtest.published_radius_km(s3, 30.0), 10.0)
        s4 = ids["awas_2010-11-04"]
        self.assertEqual(backtest.published_radius_km(s4, 210.0), 20.0)
        self.assertEqual(backtest.published_radius_km(s4, 280.0), 15.0)
        self.assertEqual(backtest.published_radius_km(s4, 90.0), 10.0)
        relaxed = ids["awas_relaxed_2010-11-14"]
        self.assertEqual(backtest.published_radius_km(relaxed, 100.0), 10.0)
        self.assertEqual(backtest.published_radius_km(relaxed, 250.0), 15.0)

    def test_alert_state_uses_the_headline_radius(self):
        ids = {s["id"]: s for s in self.stages}
        state = backtest.alert_state(ids["awas_2010-11-04"])
        self.assertEqual((state.level, state.current_km, state.next_km, state.sector_ext), ("awas", 20.0, 25.0, 0.0))

    def test_every_2010_shelter_name_is_in_the_facts_file(self):
        text = backtest.facts_text(self.facts)
        for label, needle, _ in backtest.SHELTERS_2010:
            self.assertIn(needle.lower(), text, label)

    @unittest.skipUnless(SNAPSHOT.exists(), "snapshot missing")
    def test_shelters_without_a_dataset_match_are_reported_as_missing(self):
        ctx = data.load_context(open_only=False)
        found = backtest.shelters_2010(ctx, backtest.facts_text(self.facts))
        by_label = {s["label"]: s for s in found}
        self.assertFalse(by_label["Maguwoharjo stadium (GOR)"]["in_candidate_set"])
        self.assertTrue(by_label["Kepuharjo barrack"]["in_candidate_set"])

    @unittest.skipUnless(SNAPSHOT.exists(), "snapshot missing")
    def test_sirens_are_real_dataset_places(self):
        sirens = backtest.load_sirens(SNAPSHOT)
        self.assertGreater(len(sirens), 30)
        text = backtest.facts_text(self.facts)
        named = [s for s in sirens if backtest.named_in_facts(s, text)]
        self.assertTrue(any("Bronggang" in s["name"] for s in named))


if __name__ == "__main__":
    unittest.main()
