import csv
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import numpy as np
import pandas as pd

from ranking import backtest, data, evaluate, expert_train, metrics, train

SNAPSHOT = data.DEFAULT_DATA_DIR / data.SNAPSHOT_NAME
ARTIFACTS_READY = train.artifact_path("linear", "core").exists() and train.artifact_path("lgbm", "alert").exists()


def ci(mean, lo, hi):
    return {"mean": mean, "lo": lo, "hi": hi, "n": 10}


class WinRuleTests(unittest.TestCase):
    def test_clear_win(self):
        delta = {"ndcg3": ci(0.03, 0.01, 0.05), "top1": ci(0.02, -0.01, 0.05), "regret": ci(-0.2, -0.3, -0.1)}
        self.assertTrue(evaluate.lgbm_clearly_wins(delta))

    def test_interval_touching_zero_is_not_a_win(self):
        delta = {"ndcg3": ci(0.03, -0.001, 0.05), "top1": ci(0.02, 0.0, 0.05), "regret": ci(-0.2, -0.3, -0.1)}
        self.assertFalse(evaluate.lgbm_clearly_wins(delta))

    def test_small_gain_is_not_a_win(self):
        delta = {"ndcg3": ci(0.005, 0.001, 0.01), "top1": ci(0.02, 0.0, 0.05), "regret": ci(-0.2, -0.3, -0.1)}
        self.assertFalse(evaluate.lgbm_clearly_wins(delta))

    def test_worse_regret_blocks_a_win(self):
        delta = {"ndcg3": ci(0.03, 0.01, 0.05), "top1": ci(0.02, 0.0, 0.05), "regret": ci(0.1, -0.05, 0.2)}
        self.assertFalse(evaluate.lgbm_clearly_wins(delta))


class OrderKeyTests(unittest.TestCase):
    def test_backend_order_puts_hazard_free_then_posko_first(self):
        df = pd.DataFrame(
            {
                "avoids_hazards": [0.0, 1.0, 1.0, 1.0],
                "type_posko": [1.0, 0.0, 1.0, 0.0],
                "scenario_id": ["a"] * 4,
            }
        )
        score = np.array([9.0, 5.0, 1.0, 7.0])
        keys = evaluate.order_keys(df, score, True)
        orders = metrics.group_orders(keys, np.array([0]), np.array([4]))
        self.assertEqual(orders[0].tolist(), [2, 3, 1, 0])
        pure = metrics.group_orders(evaluate.order_keys(df, score, False), np.array([0]), np.array([4]))
        self.assertEqual(pure[0].tolist(), [0, 3, 1, 2])


class BacktestSummaryTests(unittest.TestCase):
    def record(self, inside, dist, order):
        n = len(inside)
        return {
            "inside_pub": np.array(inside, dtype=bool),
            "inside_head": np.array(inside, dtype=bool),
            "dist": np.array(dist, dtype=float),
            "minutes": np.arange(n, dtype=float) + 1.0,
            "ids": ["c%d" % i for i in range(n)],
            "orders": {m: np.array(order) for m in backtest.BACKTEST_METHODS if m != "random"},
        }

    def test_summary_counts(self):
        recs = [self.record([True, True, False, False], [5.0, 6.0, 12.0, 14.0], [0, 1, 2, 3]), self.record([True, False, False, False], [5.0, 12.0, 13.0, 14.0], [1, 2, 3, 0])]
        out = backtest.summarise_stage(recs, {"c2": "Shelter X"}, 20, np.random.default_rng(0))
        rule = out["methods"]["rule"]
        self.assertAlmostEqual(rule["top1_inside_published_pct"], 50.0)
        self.assertAlmostEqual(rule["top3_inside_published_pct"], 100.0 * (2 / 3) / 2)
        self.assertEqual(rule["distinct_2010_shelter_labels"], ["Shelter X"])
        self.assertAlmostEqual(rule["origins_with_2010_shelter_in_top3_pct"], 100.0)
        self.assertEqual(rule["top3_slots_2010_shelter_inside_published_pct"], 0.0)
        self.assertEqual(out["share_origins_with_outside_candidate"], 1.0)
        rand = out["methods"]["random"]
        self.assertGreater(rand["top1_inside_published_pct"], 0.0)

    def test_empty_stage(self):
        out = backtest.summarise_stage([], {}, 5, np.random.default_rng(0))
        self.assertEqual(out["n_origins"], 0)
        self.assertIsNone(out["methods"]["rule"]["top1_inside_published_pct"])


@unittest.skipUnless(ARTIFACTS_READY and SNAPSHOT.exists(), "trained artifacts missing")
class ExpertAgreementTests(unittest.TestCase):
    def test_zero_when_template_is_blank(self):
        self.assertEqual(evaluate.expert_agreement()["n_pairs"], 0)

    def test_agreement_with_a_filled_file(self):
        template = data.PACKAGE_ROOT / "expert" / "pairs.csv"
        with open(template, newline="", encoding="utf-8-sig") as handle:
            reader = csv.DictReader(handle)
            fields = reader.fieldnames
            rows = list(reader)
        for i, r in enumerate(rows[:10]):
            r["choice"] = "A"
            r["confidence"] = "5"
            r["rater_id"] = "T1"
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "filled.csv"
            with open(path, "w", newline="", encoding="utf-8-sig") as handle:
                writer = csv.DictWriter(handle, fieldnames=fields)
                writer.writeheader()
                writer.writerows(rows)
            with mock.patch.object(expert_train, "DEFAULT_EXPERT_FILE", path):
                out = evaluate.expert_agreement()
        self.assertEqual(out["n_pairs"], 10)
        for name, share in out["agreement_share"].items():
            self.assertTrue(0.0 <= share <= 1.0, name)
        self.assertIn("linear_core", out["agreement_share"])


if __name__ == "__main__":
    unittest.main()
