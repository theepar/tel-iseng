import unittest

import numpy as np

from ranking import metrics, split


def synthetic_origins(n, seed):
    rng = np.random.default_rng(seed)
    centres = rng.uniform(-0.2, 0.2, size=(12, 2))
    pick = rng.integers(0, len(centres), size=n)
    lat = -7.54 + centres[pick, 0] + rng.normal(0, 0.01, n)
    lng = 110.44 + centres[pick, 1] + rng.normal(0, 0.01, n)
    states = rng.choice(["waspada_3", "siaga_5", "awas_10", "awas_15", "awas_20"], size=n)
    return lat, lng, states


class SplitTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.lat, cls.lng, cls.states = synthetic_origins(1500, 3)
        cls.sp = split.make_split(cls.lat, cls.lng, cls.states, n_clusters=40, fraction=0.25, buffer_km=1.0)

    def test_no_cluster_shared(self):
        train_clusters = set(self.sp.clusters[self.sp.train_idx].tolist())
        test_clusters = set(self.sp.clusters[self.sp.test_idx].tolist())
        self.assertFalse(train_clusters & test_clusters)

    def test_buffer_respected(self):
        self.assertGreaterEqual(self.sp.summary["min_train_test_origin_distance_km"], 1.0)

    def test_partition_is_complete_and_disjoint(self):
        parts = [set(self.sp.train_idx.tolist()), set(self.sp.test_idx.tolist()), set(self.sp.dropped_idx.tolist())]
        self.assertEqual(sum(len(p) for p in parts), len(self.lat))
        self.assertEqual(len(parts[0] | parts[1] | parts[2]), len(self.lat))

    def test_every_hazard_state_appears_in_both_sides(self):
        for s, c in self.sp.summary["state_counts"].items():
            self.assertGreater(c["train"], 0, s)
            self.assertGreater(c["test"], 0, s)

    def test_deterministic(self):
        again = split.make_split(self.lat, self.lng, self.states, n_clusters=40, fraction=0.25, buffer_km=1.0)
        self.assertTrue(np.array_equal(again.test_idx, self.sp.test_idx))
        self.assertTrue(np.array_equal(again.train_idx, self.sp.train_idx))

    def test_hazard_state_label(self):
        self.assertEqual(split.hazard_state("awas", 15.0), "awas_15")


class MetricTests(unittest.TestCase):
    def setUp(self):
        self.ids = np.array(["a"] * 5 + ["b"] * 5)
        self.starts, self.ends = metrics.group_bounds(self.ids)
        self.util = np.array([-5.0, -1.0, -3.0, -2.0, -4.0, -10.0, -8.0, -9.0, -7.0, -6.0])
        self.inside = np.array([1, 0, 0, 0, 1, 1, 1, 0, 0, 0], dtype=float)

    def test_group_bounds(self):
        self.assertEqual(self.starts.tolist(), [0, 5])
        self.assertEqual(self.ends.tolist(), [5, 10])

    def test_perfect_order(self):
        keys = (-self.util,)
        orders = metrics.group_orders(keys, self.starts, self.ends)
        res = metrics.scenario_metrics(self.util, self.inside, orders, self.starts, self.ends)
        self.assertTrue(np.allclose(res["ndcg3"], 1.0))
        self.assertTrue(np.allclose(res["top1"], 1.0))
        self.assertTrue(np.allclose(res["regret"], 0.0))

    def test_worst_order_has_regret_and_low_ndcg(self):
        keys = (self.util,)
        orders = metrics.group_orders(keys, self.starts, self.ends)
        res = metrics.scenario_metrics(self.util, self.inside, orders, self.starts, self.ends)
        self.assertTrue(np.allclose(res["top1"], 0.0))
        self.assertAlmostEqual(res["regret"][0], 4.0)
        self.assertAlmostEqual(res["regret"][1], 4.0)
        self.assertLess(res["ndcg3"].max(), 0.3)

    def test_inside_rate_reads_the_top_pick(self):
        keys = (np.array([0, 1, 2, 3, 4, 0, 1, 2, 3, 4], dtype=float),)
        orders = metrics.group_orders(keys, self.starts, self.ends)
        res = metrics.scenario_metrics(self.util, self.inside, orders, self.starts, self.ends)
        self.assertEqual(res["inside1"].tolist(), [1.0, 1.0])
        self.assertAlmostEqual(res["inside3"][0], 1 / 3)

    def test_lexsort_keys_apply_in_order(self):
        keys = (np.array([1, 0, 0, 0, 0, 0, 0, 0, 0, 0], dtype=float), np.array([5.0, 4.0, 3.0, 2.0, 1.0, 1.0, 2.0, 3.0, 4.0, 5.0]))
        orders = metrics.group_orders(keys, self.starts, self.ends)
        self.assertEqual(orders[0].tolist(), [4, 3, 2, 1, 0])
        self.assertEqual(orders[1].tolist(), [0, 1, 2, 3, 4])

    def test_random_baseline_is_between(self):
        res = metrics.random_metrics(self.util, self.inside, self.starts, self.ends, 200, 1)
        self.assertTrue(0.2 < res["top1"].mean() < 0.2 + 0.1)

    def test_bootstrap(self):
        clusters = np.repeat(np.arange(20), 10)
        rng = np.random.default_rng(0)
        values = rng.normal(1.0, 1.0, size=200)
        boot = metrics.ClusterBootstrap(clusters, 500, 3)
        ci = boot.mean_ci(values)
        self.assertLessEqual(ci["lo"], ci["mean"])
        self.assertGreaterEqual(ci["hi"], ci["mean"])
        again = metrics.ClusterBootstrap(clusters, 500, 3).mean_ci(values)
        self.assertEqual(ci, again)
        same = boot.diff_ci(values, values)
        self.assertEqual(same["mean"], 0.0)
        self.assertEqual(same["lo"], 0.0)
        self.assertEqual(same["hi"], 0.0)
        shifted = boot.diff_ci(values + 1.0, values)
        self.assertAlmostEqual(shifted["mean"], 1.0)
        self.assertAlmostEqual(shifted["lo"], 1.0)

    def test_bootstrap_mask(self):
        clusters = np.repeat(np.arange(4), 5)
        values = np.arange(20, dtype=float)
        boot = metrics.ClusterBootstrap(clusters, 100, 1)
        mask = values >= 10
        self.assertAlmostEqual(boot.mean_ci(values, mask)["mean"], values[mask].mean())
        self.assertEqual(boot.mean_ci(values, values > 100)["n"], 0)

    def test_group_size_bins(self):
        people = np.array([1, 3, 7, 25])
        self.assertEqual(metrics.group_size_mask(people, "1").tolist(), [True, False, False, False])
        self.assertEqual(metrics.group_size_mask(people, "10+").tolist(), [False, False, False, True])


if __name__ == "__main__":
    unittest.main()
