import json
import math
import unittest

import numpy as np
import pandas as pd

from ranking import export, features, models, train
from ranking import data as datamod


def synthetic_frame(n_scen=300, n_cand=6, seed=0):
    rng = np.random.default_rng(seed)
    rows = []
    names = ["duration_min", "distance_km", "capacity", "height_gain_m", "summit_km"]
    for s in range(n_scen):
        x = rng.normal(0, 1, size=(n_cand, len(names))) * np.array([20, 10, 200, 100, 5]) + np.array([30, 15, 300, 0, 12])
        true = -0.05 * x[:, 0] + 0.2 * x[:, 4] + 0.001 * x[:, 2] + rng.normal(0, 0.05, n_cand)
        rank = np.argsort(np.argsort(-true)) + 1
        for k in range(n_cand):
            rec = dict(zip(names, x[k]))
            rec["scenario_id"] = "s%04d" % s
            rec["sim_utility"] = true[k]
            rec["sim_rank"] = int(rank[k])
            rows.append(rec)
    return pd.DataFrame(rows), names


class LinearModelTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.df, cls.names = synthetic_frame()
        cls.starts = np.arange(0, len(cls.df), 6)
        cls.ends = cls.starts + 6
        cls.impute = models.column_medians(cls.df, cls.names)
        cls.x = models.feature_matrix(cls.df, cls.names, cls.impute)
        cls.model = models.fit_linear(
            cls.x, cls.df["sim_utility"].to_numpy(), cls.starts, cls.ends, cls.names, 1.0, 0.0, 1, cls.impute
        )

    def test_recovers_signs(self):
        w = dict(zip(self.names, self.model.weights))
        self.assertLess(w["duration_min"], 0)
        self.assertGreater(w["summit_km"], 0)
        self.assertGreater(w["capacity"], 0)

    def test_orders_most_scenarios_correctly(self):
        scores = self.model.score_matrix(self.x)
        util = self.df["sim_utility"].to_numpy()
        hits = sum(int(np.argmax(scores[s:e]) == np.argmax(util[s:e])) for s, e in zip(self.starts, self.ends))
        self.assertGreater(hits / len(self.starts), 0.8)

    def test_plain_and_folded_agree_with_numpy(self):
        scores = self.model.score_matrix(self.x[:50])
        coef, intercept = self.model.folded()
        for i in range(50):
            plain = self.model.score_plain([float(v) for v in self.x[i]])
            self.assertAlmostEqual(plain, scores[i], places=9)
            folded = intercept + sum(float(c) * float(v) for c, v in zip(coef, self.x[i]))
            self.assertAlmostEqual(folded, scores[i], places=9)

    def test_missing_value_uses_impute(self):
        values = [float(v) for v in self.x[0]]
        values[2] = None
        filled = list(values)
        filled[2] = self.impute[2]
        self.assertEqual(self.model.score_plain(values), self.model.score_plain(filled))
        values[2] = float("nan")
        self.assertEqual(self.model.score_plain(values), self.model.score_plain(filled))

    def test_constant_feature_gets_zero_weight(self):
        df = self.df.copy()
        df["const"] = 1.0
        names = self.names + ["const"]
        impute = models.column_medians(df, names)
        x = models.feature_matrix(df, names, impute)
        m = models.fit_linear(x, df["sim_utility"].to_numpy(), self.starts, self.ends, names, 1.0, 0.0, 1, impute)
        self.assertEqual(m.weights[-1], 0.0)
        self.assertEqual(m.scale[-1], 1.0)

    def test_dict_round_trip(self):
        back = models.linear_from_dict(json.loads(json.dumps(models.linear_to_dict(self.model))))
        self.assertTrue(np.array_equal(back.weights, self.model.weights))
        self.assertTrue(np.array_equal(back.mean, self.model.mean))

    def test_expert_pairs_move_the_weights(self):
        win = np.array([[10.0, 5.0, 100.0, 0.0, 30.0]] * 4)
        lose = np.array([[10.0, 5.0, 100.0, 0.0, 2.0]] * 4)
        base = self.model
        m = models.fit_linear(
            self.x,
            self.df["sim_utility"].to_numpy(),
            self.starts,
            self.ends,
            self.names,
            1.0,
            0.0,
            1,
            self.impute,
            win - lose,
            np.ones(4),
            0.3,
        )
        self.assertGreater(m.weights[4], base.weights[4])

    def test_pair_builder_drops_small_gaps(self):
        util = np.array([0.0, 0.1, 5.0, 0.0, 0.0, 0.0])
        a, b = models.better_worse_pairs(util, np.array([0]), np.array([6]), 0.5)
        self.assertTrue(all(util[i] - util[j] >= 0.5 for i, j in zip(a, b)))
        self.assertEqual(len(a), 5)


class ExportRoundTripTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        names = list(features.CORE_FEATURE_NAMES)
        rng = np.random.default_rng(4)
        n_scen, n_cand = 120, 5
        n = n_scen * n_cand
        x = rng.normal(0, 1, size=(n, len(names))) * rng.uniform(1, 50, len(names)) + rng.uniform(-5, 20, len(names))
        x[:, names.index("type_posko")] = 0.0
        df = pd.DataFrame(x, columns=names)
        df["scenario_id"] = np.repeat(np.arange(n_scen), n_cand)
        util = -0.04 * df["duration_min"] + 0.01 * df["capacity"] + rng.normal(0, 0.1, n)
        starts = np.arange(0, n, n_cand)
        ends = starts + n_cand
        impute = models.column_medians(df, names)
        xm = models.feature_matrix(df, names, impute)
        cls.model = models.fit_linear(xm, util.to_numpy(), starts, ends, names, 0.1, 0.0, 3, impute)
        cls.df = df
        cls.names = names
        report = {
            "expert": {"usable_pairs": 0},
            "config": {"n_scenarios_generated": n_scen},
            "split": {"n_scenarios": 1, "n_clusters": 1, "n_test_clusters": 1, "n_train": 1, "n_test": 1, "n_dropped_by_buffer": 0, "buffer_km": 1.0},
            "input_sha256": {"a": "x"},
        }
        cls.doc = json.loads(json.dumps(export.linear_document(cls.model, "core", report, None)))

    def test_round_trip_within_1e9(self):
        x = self.df[self.names].to_numpy()[:200]
        expected = self.model.score_matrix(x)
        for i in range(len(x)):
            values = [float(v) for v in x[i]]
            self.assertLess(abs(export.apply_document(self.doc, values) - expected[i]), 1e-9)
            self.assertLess(abs(export.apply_folded(self.doc, values) - expected[i]), 1e-9)

    def test_document_fields(self):
        d = self.doc
        for key in ("feature_names", "mean", "scale", "weights", "bias", "version", "training", "input_sha256", "label_source", "direction", "arithmetic"):
            self.assertIn(key, d)
        self.assertEqual(d["label_source"], "simulated exposure score; expert pairs: 0")
        self.assertEqual(d["feature_names"], list(features.CORE_FEATURE_NAMES))
        self.assertEqual(len(d["weights"]), len(d["feature_names"]))
        self.assertEqual(d["bias"], 0.0)

    def test_feature_order_matches_features_py(self):
        order = [f.name for f in features.FEATURES if f.name in set(self.doc["feature_names"])]
        self.assertEqual(self.doc["feature_names"], order)
        bad = models.LinearModel(list(reversed(self.model.names)), self.model.mean, self.model.scale, self.model.weights, 0.0, self.model.impute, 1.0)
        with self.assertRaises(ValueError):
            export.linear_document(bad, "core", {"expert": {"usable_pairs": 0}, "config": {}, "split": {k: 0 for k in ("n_scenarios", "n_clusters", "n_test_clusters", "n_train", "n_test", "n_dropped_by_buffer", "buffer_km")}, "input_sha256": {}}, None)

    def test_expert_count_in_label_source(self):
        self.assertEqual(train.label_source(12), "simulated exposure score; expert pairs: 12")


class TreeExportTests(unittest.TestCase):
    def test_tree_round_trip(self):
        rng = np.random.default_rng(2)
        n_scen, n_cand = 200, 6
        x = rng.normal(0, 1, size=(n_scen * n_cand, 4))
        x[rng.random(x.shape) < 0.1] = np.nan
        x[:, 3] = np.where(rng.random(len(x)) < 0.4, 0.0, x[:, 3])
        score = np.nan_to_num(x[:, 0]) * 2 - np.nan_to_num(x[:, 1]) + rng.normal(0, 0.1, len(x))
        labels = np.zeros(len(x), dtype=int)
        for s in range(n_scen):
            sl = slice(s * n_cand, (s + 1) * n_cand)
            labels[sl] = np.argsort(np.argsort(score[sl]))
        params = models.lgbm_params(7, 40, 1)
        m = models.fit_lgbm(x, labels, [n_cand] * n_scen, params)
        trees = models.tree_dump(m.booster_)
        trees = json.loads(json.dumps(trees))
        expected = m.booster_.predict(x)
        for i in range(0, len(x), 7):
            values = [None if math.isnan(v) else float(v) for v in x[i]]
            got = models.tree_score(trees, [float("nan") if v is None else v for v in values])
            self.assertLess(abs(got - expected[i]), 1e-9)


SHIPPED = datamod.PACKAGE_ROOT / "model"


@unittest.skipUnless((SHIPPED / "ranker.json").exists() and (SHIPPED / "golden.json").exists(), "export has not been run")
class ShippedFilesTests(unittest.TestCase):
    def load(self, name):
        with open(SHIPPED / name, encoding="utf-8") as handle:
            return json.load(handle)

    def test_golden_reproduces_with_plain_python(self):
        for set_name, (ranker, golden) in export.SET_FILES.items():
            if not (SHIPPED / ranker).exists():
                continue
            doc, gold = self.load(ranker), self.load(golden)
            self.assertEqual(doc["feature_names"], gold["feature_names"])
            self.assertEqual(len(gold["cases"]), 20)
            scores = []
            for case in gold["cases"]:
                got = export.apply_document(doc, case["values"])
                self.assertLess(abs(got - case["expected_score"]), gold["tolerance"], case["id"])
                self.assertLess(abs(export.apply_folded(doc, case["values"]) - case["expected_score"]), gold["tolerance"], case["id"])
                scores.append(got)
            order = sorted(range(len(scores)), key=lambda i: (-scores[i], i))
            self.assertEqual(order, gold["expected_order_best_first"])

    def test_feature_names_are_a_subsequence_of_features_py(self):
        for set_name, (ranker, _) in export.SET_FILES.items():
            if not (SHIPPED / ranker).exists():
                continue
            doc = self.load(ranker)
            expected = [f.name for f in features.FEATURES if f.name in set(doc["feature_names"])]
            self.assertEqual(doc["feature_names"], expected)
        core = self.load("ranker.json")
        self.assertEqual(core["feature_names"], list(features.CORE_FEATURE_NAMES))

    def test_label_source_and_hashes(self):
        doc = self.load("ranker.json")
        self.assertRegex(doc["label_source"], r"^simulated exposure score; expert pairs: \d+$")
        for key in ("train_table_csv", "package_code", "dataset_snapshot_db", "merapi_facts_json"):
            self.assertRegex(doc["input_sha256"][key], r"^[0-9a-f]{64}$")
        self.assertEqual(doc["bias"], 0.0)
        self.assertEqual(doc["direction"], "higher_is_better")

    def test_exported_matches_trained_artifact(self):
        path = train.artifact_path("linear", "core")
        if not path.exists():
            self.skipTest("artifact missing")
        model = models.load_linear(path)
        doc = self.load("ranker.json")
        self.assertEqual(doc["weights"], [float(v) for v in model.weights])
        gold = self.load("golden.json")
        for case in gold["cases"]:
            self.assertLess(abs(model.score_plain(case["values"]) - case["expected_score"]), 1e-9)

    def test_tree_files_if_present(self):
        for path in SHIPPED.glob("ranker_trees_*.json"):
            doc = self.load(path.name)
            gold = self.load(path.name.replace("ranker_trees_", "golden_trees_"))
            for case in gold["cases"]:
                values = [float("nan") if v is None else v for v in case["values"]]
                self.assertLess(abs(models.tree_score(doc["trees"], values) - case["expected_score"]), gold["tolerance"])


if __name__ == "__main__":
    unittest.main()
