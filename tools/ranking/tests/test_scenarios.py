import unittest

from ranking import data, geo, hazard, scenarios
from ranking.constants import MODES, NEEDS, REGION_BBOX

from .fixtures import make_context

SNAPSHOT = data.DEFAULT_DATA_DIR / data.SNAPSHOT_NAME


class GeneratorTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.ctx = make_context()
        cls.scs = scenarios.generate_scenarios(cls.ctx, 300, 7)

    def test_determinism(self):
        again = scenarios.generate_scenarios(self.ctx, 300, 7)
        self.assertEqual(self.scs, again)

    def test_prefix_independence(self):
        short = scenarios.generate_scenarios(self.ctx, 20, 7)
        self.assertEqual(short, self.scs[:20])

    def test_seed_changes_output(self):
        other = scenarios.generate_scenarios(self.ctx, 20, 8)
        self.assertNotEqual(other[0].origin_lat, self.scs[0].origin_lat)

    def test_bounds(self):
        for sc in self.scs:
            self.assertTrue(geo.in_bbox(REGION_BBOX, sc.origin_lat, sc.origin_lng))
            self.assertTrue(1 <= sc.people <= 60)
            self.assertIn(sc.mode, MODES)
            self.assertTrue(set(sc.needs) <= set(NEEDS))
            self.assertEqual(len(set(sc.needs)), len(sc.needs))
            if sc.heading is not None:
                self.assertTrue(0.0 <= sc.heading < 360.0)
            self.assertTrue(scenarios.MIN_CANDIDATES <= len(sc.candidate_ids) <= scenarios.MAX_CANDIDATES)
            self.assertEqual(len(set(sc.candidate_ids)), len(sc.candidate_ids))
            self.assertIn(sc.alert.level, hazard.LEVELS)
            self.assertLess(sc.alert.current_km, sc.alert.next_km)
            for lat, lng in sc.closures:
                self.assertTrue(geo.in_bbox(REGION_BBOX, lat, lng))

    def test_no_candidate_outside_bbox(self):
        for sc in self.scs:
            for cand_id in sc.candidate_ids:
                c = self.ctx.candidate(cand_id)
                self.assertTrue(geo.in_bbox(REGION_BBOX, c["lat"], c["lng"]))

    def test_backend_like_mode_excludes_krb3(self):
        seen = 0
        for sc in self.scs:
            if sc.candidate_mode != "backend_like":
                continue
            for cand_id in sc.candidate_ids:
                seen += 1
                self.assertNotEqual(int(self.ctx.candidate(cand_id)["krb_zone"]), 3)
        self.assertGreater(seen, 0)

    def test_group_size_skews_small(self):
        sizes = sorted(sc.people for sc in self.scs)
        self.assertLessEqual(sizes[len(sizes) // 2], 4)
        self.assertGreater(sizes[-1], 8)

    def test_mixture_properties(self):
        self.assertTrue(any(sc.heading is None for sc in self.scs))
        self.assertTrue(any(sc.heading is not None for sc in self.scs))
        self.assertEqual({sc.mode for sc in self.scs}, set(MODES))
        self.assertEqual({sc.alert.level for sc in self.scs}, set(hazard.LEVELS))
        self.assertTrue(any(sc.needs for sc in self.scs))
        self.assertTrue(any(not sc.needs for sc in self.scs))
        self.assertTrue(any(sc.closures for sc in self.scs))

    def test_origins_biased_to_flanks(self):
        near = sum(1 for sc in self.scs if hazard.summit_polar(sc.origin_lat, sc.origin_lng)[0] <= 15.0)
        self.assertGreater(near / len(self.scs), 0.5)

    def test_routes_deterministic_and_sane(self):
        sc = self.scs[0]
        a = scenarios.scenario_routes(self.ctx, sc)
        b = scenarios.scenario_routes(self.ctx, sc)
        self.assertEqual(a, b)
        for r in a.values():
            self.assertGreater(r.duration_min, 0.0)
            self.assertGreaterEqual(r.distance_km, r.straight_km * 0.99)

    def test_feature_rows_cover_candidates(self):
        sc = self.scs[1]
        rows = scenarios.scenario_feature_rows(self.ctx, sc)
        self.assertEqual([r["cand_id"] for r in rows], list(sc.candidate_ids))

    def test_alert_radii_match_configured_levels(self):
        radii, _ = hazard.load_radii()
        allowed = {lvl: {c for c, _ in radii[lvl]["current"]} for lvl in hazard.LEVELS}
        for sc in self.scs:
            self.assertIn(sc.alert.current_km, allowed[sc.alert.level])


@unittest.skipUnless(SNAPSHOT.exists(), "dataset snapshot not present")
class RealContextTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.ctx = data.load_context()

    def test_candidates_inside_bbox_and_typed(self):
        c = self.ctx.candidates
        self.assertGreater(len(c), 200)
        self.assertTrue(((c["lng"] >= REGION_BBOX[0]) & (c["lng"] <= REGION_BBOX[2])).all())
        self.assertTrue(((c["lat"] >= REGION_BBOX[1]) & (c["lat"] <= REGION_BBOX[3])).all())
        self.assertTrue(set(c["type"]) <= {"posko", "shelter", "assembly_point"})
        self.assertTrue(c["cand_id"].is_unique)

    def test_provenance_kept(self):
        c = self.ctx.candidates
        self.assertTrue(c["source"].str.startswith(("dataset:", "backend_pack")).all())
        self.assertTrue((c["source_id"].str.len() > 0).all())

    def test_real_generator_is_deterministic_and_bounded(self):
        a = scenarios.generate_scenarios(self.ctx, 40, 11)
        b = scenarios.generate_scenarios(self.ctx, 40, 11)
        self.assertEqual(a, b)
        for sc in a:
            self.assertTrue(geo.in_bbox(self.ctx.bbox, sc.origin_lat, sc.origin_lng))
            for cid in sc.candidate_ids:
                c = self.ctx.candidate(cid)
                self.assertTrue(geo.in_bbox(self.ctx.bbox, c["lat"], c["lng"]))

    def test_krb_rings_loaded(self):
        self.assertTrue(self.ctx.krb3_rings)

    def test_dem_available(self):
        self.assertIsNotNone(self.ctx.dem)
        elev = self.ctx.dem.elevation(-7.6, 110.4)
        self.assertTrue(200.0 < elev < 2000.0)


if __name__ == "__main__":
    unittest.main()
