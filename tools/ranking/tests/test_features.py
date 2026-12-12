import math
import unittest

from ranking import features as feat
from ranking import geo, hazard

from .fixtures import make_candidate, square_ring


def make_input(cand, needs=(), heading=None, people=10, alert=None, rings=None, origin=(-7.7, 110.4), origin_elev=500.0):
    ahead = feat.hazard_ahead_km(rings or [], origin[0], origin[1], heading)
    return feat.FeatureInput(
        origin_lat=origin[0],
        origin_lng=origin[1],
        origin_elevation_m=origin_elev,
        mode="auto",
        people=people,
        needs=tuple(needs),
        heading=heading,
        candidate=cand,
        route=feat.RouteFacts(15.0, 7.0, True),
        hazard_ahead=ahead,
        alert=alert,
    )


class FeatureTests(unittest.TestCase):
    def test_every_spec_is_produced_by_build_row(self):
        row = feat.build_row(make_input(make_candidate("a", -7.65, 110.42)))
        self.assertEqual(set(feat.FEATURE_NAMES), set(row))

    def test_extra_features_are_flagged_and_listed(self):
        extras = [f for f in feat.FEATURES if f.group == feat.EXTRA]
        core = [f for f in feat.FEATURES if f.group == feat.CORE]
        self.assertTrue(extras and core)
        for f in extras:
            self.assertIn(f.name, feat.EXTRA_FEATURE_NAMES)
            self.assertNotIn(f.name, feat.CORE_FEATURE_NAMES)
        self.assertEqual(len(feat.feature_names(False)), len(core))
        self.assertEqual(len(feat.feature_names(True)), len(feat.FEATURES))
        alert_features = [f for f in extras if "alert_feed" in f.requires]
        self.assertGreaterEqual(len(alert_features), 4)

    def test_feature_names_unique(self):
        self.assertEqual(len(set(feat.FEATURE_NAMES)), len(feat.FEATURE_NAMES))

    def test_core_rows_have_no_nan_without_alert(self):
        row = feat.build_row(make_input(make_candidate("a", -7.65, 110.42)))
        for name in feat.CORE_FEATURE_NAMES:
            self.assertFalse(math.isnan(row[name]), name)

    def test_extras_need_alert(self):
        row = feat.build_row(make_input(make_candidate("a", -7.65, 110.42)))
        self.assertTrue(math.isnan(row["shelter_margin_km"]))
        alert = hazard.AlertState("siaga", 5.0, 10.0, 160.0, 0.0)
        row = feat.build_row(make_input(make_candidate("a", -7.65, 110.42), alert=alert))
        self.assertAlmostEqual(row["shelter_margin_km"], row["summit_km"] - 5.0)
        self.assertAlmostEqual(row["shelter_next_margin_km"], row["summit_km"] - 10.0)
        self.assertEqual(row["alert_level"], 1.0)

    def test_match_needs_critical_split(self):
        met, missing, critical, other = feat.match_needs(["water", "Toilet "], ["water", "medical", "accessible", "kitchen", "toilet"])
        self.assertEqual(met, ["water", "toilet"])
        self.assertEqual(missing, ["medical", "accessible", "kitchen"])
        self.assertEqual((critical, other), (2, 1))

    def test_facilities_unknown_when_needs_and_no_facilities(self):
        cand = make_candidate("a", -7.65, 110.42, facilities=())
        row = feat.build_row(make_input(cand, needs=("water",)))
        self.assertEqual(row["facilities_unknown"], 1.0)
        self.assertEqual(row["missing_critical"], 0.0)
        row = feat.build_row(make_input(cand, needs=()))
        self.assertEqual(row["facilities_unknown"], 0.0)

    def test_missing_critical_counts(self):
        cand = make_candidate("a", -7.65, 110.42, facilities=("water",), known=True)
        row = feat.build_row(make_input(cand, needs=("water", "medical", "power")))
        self.assertEqual(row["needs_met"], 1.0)
        self.assertEqual(row["missing_critical"], 1.0)
        self.assertEqual(row["missing_other"], 1.0)

    def test_capacity_features(self):
        cand = make_candidate("a", -7.65, 110.42, capacity=20)
        row = feat.build_row(make_input(cand, people=40))
        self.assertAlmostEqual(row["capacity_over_people"], 0.5)
        self.assertAlmostEqual(row["capacity_shortfall"], 0.5)
        unknown = feat.build_row(make_input(make_candidate("b", -7.65, 110.42, capacity=0), people=40))
        self.assertEqual(unknown["capacity_over_people"], -1.0)
        self.assertEqual(unknown["capacity_shortfall"], 0.0)
        self.assertEqual(unknown["capacity_known"], 0.0)

    def test_heading_difference(self):
        cand = make_candidate("a", -7.60, 110.40)
        row = feat.build_row(make_input(cand, heading=0.0, origin=(-7.70, 110.40)))
        self.assertEqual(row["has_heading"], 1.0)
        self.assertAlmostEqual(row["heading_diff_deg"], 0.0, places=2)
        row = feat.build_row(make_input(cand, heading=180.0, origin=(-7.70, 110.40)))
        self.assertAlmostEqual(row["heading_diff_deg"], 180.0, places=2)
        row = feat.build_row(make_input(cand, heading=None))
        self.assertEqual((row["has_heading"], row["heading_diff_deg"]), (0.0, 0.0))

    def test_heading_ignored_when_destination_is_under_30m(self):
        has, diff = feat.heading_features(-7.7, 110.4, -7.70001, 110.4, 90.0)
        self.assertFalse(has)

    def test_height_gain(self):
        cand = make_candidate("a", -7.65, 110.42, elev=620.0)
        row = feat.build_row(make_input(cand, origin_elev=500.0))
        self.assertEqual(row["has_height"], 1.0)
        self.assertAlmostEqual(row["height_gain_m"], 120.0)
        row = feat.build_row(make_input(cand, origin_elev=None))
        self.assertEqual((row["has_height"], row["height_gain_m"]), (0.0, 0.0))

    def test_hazard_ahead_cone(self):
        ring = square_ring(-7.70 + 0.02, 110.40, 0.005)
        km, found = feat.hazard_ahead_km([ring], -7.70, 110.40, 0.0)
        self.assertTrue(found)
        self.assertAlmostEqual(km, geo.haversine_m(-7.70, 110.40, -7.70 + 0.015, 110.40) / 1000.0, delta=0.15)
        km, found = feat.hazard_ahead_km([ring], -7.70, 110.40, 180.0)
        self.assertFalse(found)
        self.assertEqual(km, feat.HEADING_HAZARD_KM)
        km, found = feat.hazard_ahead_km([ring], -7.70, 110.40, None)
        self.assertFalse(found)

    def test_hazard_ahead_beyond_limit(self):
        ring = square_ring(-7.70 + 0.1, 110.40, 0.005)
        km, found = feat.hazard_ahead_km([ring], -7.70, 110.40, 0.0)
        self.assertFalse(found)

    def test_type_one_hot(self):
        for kind in ("posko", "shelter", "assembly_point"):
            row = feat.build_row(make_input(make_candidate("a", -7.65, 110.42, kind=kind)))
            self.assertEqual(row["type_posko"] + row["type_shelter"] + row["type_assembly_point"], 1.0)
            self.assertEqual(row["type_" + kind], 1.0)

    def test_features_are_pure(self):
        alert = hazard.AlertState("siaga", 5.0, 10.0, 160.0, 0.0)
        inp = make_input(make_candidate("a", -7.65, 110.42, capacity=300, facilities=("water",), known=True), needs=("water",), alert=alert)
        self.assertEqual(feat.build_row(inp), feat.build_row(inp))
        self.assertEqual(feat.build_row(inp)["capacity_suspect_default"], 1.0)


if __name__ == "__main__":
    unittest.main()
