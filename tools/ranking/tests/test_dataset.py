import unittest

import numpy as np

from ranking import dataset, features, train

from .fixtures import make_context


class DatasetBuildTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.ctx = make_context()
        cls.scs, cls.sp = dataset.plan(cls.ctx, n=400, seed=5, n_clusters=24, buffer_km=1.0)
        cls.df = dataset.build_frame(cls.ctx, cls.scs, cls.sp)

    def test_columns(self):
        dataset.sanity(self.df)
        for col in ("split", "cluster", "world", "hazard_state", "inside_zone", "sim_utility", "sim_utility_clean", "sim_rank", "rule_score"):
            self.assertIn(col, self.df.columns)

    def test_no_cluster_in_both_splits(self):
        tr, te = dataset.split_views(self.df)
        self.assertFalse(set(tr["cluster"]) & set(te["cluster"]))
        self.assertGreater(len(tr), 0)
        self.assertGreater(len(te), 0)

    def test_test_world_differs_from_train_worlds(self):
        tr, te = dataset.split_views(self.df)
        self.assertEqual(set(te["world"]), {dataset.TEST_WORLD})
        self.assertTrue(set(tr["world"]) <= set(dataset.TRAIN_WORLDS))

    def test_scenarios_are_contiguous(self):
        ids = self.df["scenario_id"].to_numpy()
        starts, ends = train.metrics.group_bounds(ids)
        self.assertEqual(len(starts), len(set(ids.tolist())))

    def test_rule_score_matches_port(self):
        from ranking import rulebased

        rows = self.df.head(40).to_dict("records")
        for r in rows:
            self.assertAlmostEqual(r["rule_score"], rulebased.evaluate_row(r), places=9)

    def test_prep_and_subset(self):
        tr, _ = dataset.split_views(self.df)
        p = train.prep(tr)
        mask = np.zeros(len(p.starts), dtype=bool)
        mask[:5] = True
        sub = train.subset(p, mask)
        self.assertEqual(len(sub.starts), 5)
        self.assertEqual(len(sub.df), int(p.sizes[:5].sum()))

    def test_feature_sets_follow_features_py(self):
        sets = train.feature_sets()
        self.assertEqual(sets["core"], list(features.CORE_FEATURE_NAMES))
        self.assertEqual(sets["alert"], list(features.FEATURE_NAMES))
        for name in sets["static"]:
            spec = [f for f in features.FEATURES if f.name == name][0]
            self.assertNotIn("alert_feed", spec.requires)
        self.assertEqual(len(sets["static"]), 31)

    def test_fold_masks_never_share_a_cluster(self):
        tr, _ = dataset.split_views(self.df)
        p = train.prep(tr)
        for train_mask, val_mask in train.fold_masks(p):
            self.assertFalse(set(p.clusters[train_mask]) & set(p.clusters[val_mask]))


if __name__ == "__main__":
    unittest.main()
