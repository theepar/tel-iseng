import math
import random
import unittest

from assembly import selection

from .support import params


def cand(i, x, y, score, source_tag=False):
    return {"id": "node/%d" % i, "x": float(x), "y": float(y), "score": score, "source_tag": source_tag}


class SelectionTests(unittest.TestCase):
    def test_spacing_enforced_between_non_osm_points(self):
        rng = random.Random(3)
        items = [cand(i, rng.uniform(0, 6000), rng.uniform(0, 6000), rng.uniform(0.5, 1.0)) for i in range(400)]
        p = params(min_spacing_m=800.0, min_new_buildings=0)
        chosen, stats, _ = selection.select(p, items, {})
        for i, a in enumerate(chosen):
            for b in chosen[i + 1:]:
                self.assertGreaterEqual(math.hypot(a["x"] - b["x"], a["y"] - b["y"]), 800.0)
        self.assertEqual(stats["selected"], len(chosen))
        self.assertGreater(len(chosen), 10)

    def test_higher_score_wins_inside_spacing(self):
        items = [cand(1, 0, 0, 0.7), cand(2, 300, 0, 0.9), cand(3, 5000, 0, 0.6)]
        chosen, _, dropped = selection.select(params(min_spacing_m=1000.0, min_new_buildings=0), items, {})
        self.assertEqual(sorted(c["id"] for c in chosen), ["node/2", "node/3"])
        self.assertIn(("node/1", "spacing"), dropped)

    def test_osm_assembly_points_exempt_from_spacing(self):
        items = [cand(1, 0, 0, 0.9, True), cand(2, 100, 0, 0.8, True), cand(3, 200, 0, 0.95)]
        chosen, stats, _ = selection.select(params(min_spacing_m=1000.0, min_new_buildings=0), items, {})
        self.assertEqual(sorted(c["id"] for c in chosen), ["node/1", "node/2"])
        self.assertEqual(stats["source_tag_kept"], 2)

    def test_min_score_filter(self):
        items = [cand(1, 0, 0, 0.3), cand(2, 5000, 0, 0.8)]
        chosen, stats, _ = selection.select(params(min_score=0.45, min_spacing_m=500.0, min_new_buildings=0), items, {})
        self.assertEqual([c["id"] for c in chosen], ["node/2"])
        self.assertEqual(stats["below_min_score"], 1)

    def test_no_new_coverage_skips_redundant_point(self):
        cells = {(0, 0): 100, (1, 0): 100, (2, 0): 100}
        items = [cand(1, 125, 125, 0.9), cand(2, 1200, 125, 0.8), cand(3, 5000, 125, 0.7)]
        chosen, stats, dropped = selection.select(params(min_spacing_m=500.0, min_new_buildings=50, coverage_radius_m=1000.0), items, cells)
        ids = [c["id"] for c in chosen]
        self.assertIn("node/1", ids)
        self.assertNotIn("node/2", ids)
        self.assertIn(("node/2", "no_new_coverage"), dropped)

    def test_deterministic_under_input_order(self):
        rng = random.Random(5)
        items = [cand(i, rng.uniform(0, 4000), rng.uniform(0, 4000), round(rng.uniform(0.5, 1.0), 2)) for i in range(150)]
        p = params(min_spacing_m=700.0, min_new_buildings=0)
        a, _, _ = selection.select(p, list(items), {})
        shuffled = list(items)
        rng.shuffle(shuffled)
        b, _, _ = selection.select(p, shuffled, {})
        self.assertEqual([c["id"] for c in a], [c["id"] for c in b])
