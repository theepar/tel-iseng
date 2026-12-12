import math
import unittest

from ranking import features, scenarios

from .fixtures import make_context


class HingeFeatureTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        ctx = make_context()
        cls.rows = []
        for sc in scenarios.generate_scenarios(ctx, 60, 9):
            cls.rows.extend(scenarios.scenario_feature_rows(ctx, sc))

    def test_hinge_consistent_with_margins(self):
        for r in self.rows:
            self.assertEqual(r["shelter_inside_zone"], 1.0 if r["shelter_margin_km"] < 0 else 0.0)
            self.assertAlmostEqual(r["shelter_depth_km"], max(0.0, -r["shelter_margin_km"]), places=9)
            self.assertAlmostEqual(r["shelter_next_depth_km"], max(0.0, -r["shelter_next_margin_km"]), places=9)
            self.assertGreaterEqual(r["shelter_next_depth_km"], r["shelter_depth_km"])

    def test_both_sides_occur(self):
        flags = {r["shelter_inside_zone"] for r in self.rows}
        self.assertEqual(flags, {0.0, 1.0})

    def test_new_features_need_the_alert_feed(self):
        for name in ("shelter_inside_zone", "shelter_depth_km", "shelter_next_depth_km"):
            spec = [f for f in features.FEATURES if f.name == name][0]
            self.assertEqual(spec.group, features.EXTRA)
            self.assertIn("alert_feed", spec.requires)

    def test_missing_alert_gives_nan(self):
        ctx = make_context()
        sc = scenarios.generate_scenarios(ctx, 1, 9)[0]
        routes = scenarios.scenario_routes(ctx, sc)
        cand = ctx.candidate(sc.candidate_ids[0])
        r = routes[cand["cand_id"]]
        inp = features.FeatureInput(
            origin_lat=sc.origin_lat,
            origin_lng=sc.origin_lng,
            origin_elevation_m=sc.origin_elevation_m,
            mode=sc.mode,
            people=sc.people,
            needs=sc.needs,
            heading=sc.heading,
            candidate=cand,
            route=features.RouteFacts(r.duration_min, r.distance_km, r.avoids_hazards),
            hazard_ahead=(3.0, False),
            alert=None,
        )
        row = features.build_row(inp)
        for name in ("shelter_inside_zone", "shelter_depth_km", "shelter_next_depth_km"):
            self.assertTrue(math.isnan(row[name]))


if __name__ == "__main__":
    unittest.main()
