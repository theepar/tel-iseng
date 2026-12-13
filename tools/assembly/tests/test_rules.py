import unittest

from assembly import rules

from .support import base_candidate, base_features, params


class RejectRuleTests(unittest.TestCase):
    def setUp(self):
        self.p = params()

    def reasons(self, cand=None, **kw):
        return rules.reject_reasons(self.p, cand or base_candidate(), base_features(**kw))

    def test_clean_candidate_passes(self):
        self.assertEqual(self.reasons(), [])

    def test_summit_exclusion(self):
        self.assertIn("summit_exclusion", self.reasons(summit_dist_m=9999.0))
        self.assertNotIn("summit_exclusion", self.reasons(summit_dist_m=10000.0))
        self.assertIn("summit_exclusion", self.reasons(summit_dist_m=14999.0, summit_bearing_deg=180.0))
        self.assertNotIn("summit_exclusion", self.reasons(summit_dist_m=15000.0, summit_bearing_deg=180.0))

    def test_exclusion_radius_cites_facts(self):
        self.assertEqual(self.p.describe()["summit_exclusion_m"]["basis"], "sourced:z1,z4")
        self.assertEqual(self.p.describe()["summit_exclusion_sector_m"]["basis"], "sourced:z4")

    def test_pdc_corridor_depends_on_river_reach(self):
        near = dict(lahar_river_dist_m=200.0, lahar_river_token="boyong", summit_dist_m=7000.0)
        self.assertIn("pdc_river_corridor", self.reasons(**near))
        far = dict(lahar_river_dist_m=200.0, lahar_river_token="boyong", summit_dist_m=9000.0)
        self.assertNotIn("pdc_river_corridor", self.reasons(**far))
        gendol = dict(lahar_river_dist_m=200.0, lahar_river_token="gendol", summit_dist_m=14000.0)
        self.assertIn("pdc_river_corridor", self.reasons(**gendol))

    def test_lahar_and_plain_river_buffers(self):
        self.assertIn("in_lahar_river_buffer", self.reasons(lahar_river_dist_m=80.0, lahar_river_token="code", summit_dist_m=30000.0))
        self.assertNotIn("in_lahar_river_buffer", self.reasons(lahar_river_dist_m=120.0, lahar_river_token="code", summit_dist_m=30000.0))
        self.assertIn("in_river_buffer", self.reasons(river_dist_m=20.0))
        self.assertNotIn("in_river_buffer", self.reasons(river_dist_m=30.0))

    def test_slope_reject(self):
        self.assertIn("slope_too_steep", self.reasons(slope_deg=15.0))
        self.assertNotIn("slope_too_steep", self.reasons(slope_deg=14.0))
        self.assertNotIn("slope_too_steep", self.reasons(slope_deg=None))

    def test_area_floor_for_ground_and_footprint(self):
        self.assertIn("area_below_min", self.reasons(area_m2=999.0))
        self.assertNotIn("area_below_min", self.reasons(area_m2=1000.0))
        footprint = base_candidate(covered=True, kind="school")
        self.assertNotIn("area_below_min", rules.reject_reasons(self.p, footprint, base_features(area_m2=200.0)))
        self.assertIn("area_below_min", rules.reject_reasons(self.p, footprint, base_features(area_m2=100.0)))

    def test_unknown_area_is_not_rejected_for_open_kinds(self):
        self.assertEqual(self.reasons(area_m2=None), [])

    def test_kinds_that_need_area(self):
        worship = base_candidate(kind="place_of_worship", area_m2=None)
        self.assertIn("kind_area_required", rules.reject_reasons(self.p, worship, base_features(area_m2=None)))
        small = base_candidate(kind="place_of_worship", covered=True)
        self.assertIn("kind_area_required", rules.reject_reasons(self.p, small, base_features(area_m2=200.0)))
        self.assertNotIn("kind_area_required", rules.reject_reasons(self.p, small, base_features(area_m2=400.0)))

    def test_kindergarten_needs_known_area(self):
        kg = base_candidate(kind="kindergarten", area_m2=None)
        self.assertIn("kind_area_required", rules.reject_reasons(self.p, kg, base_features(area_m2=None)))
        self.assertNotIn("kind_area_required", rules.reject_reasons(self.p, kg, base_features(area_m2=2000.0)))

    def test_area_above_max(self):
        self.assertIn("area_above_max", self.reasons(area_m2=300000.0))

    def test_centroid_outside_polygon(self):
        self.assertIn("centroid_outside_polygon", rules.reject_reasons(self.p, base_candidate(centroid_inside=False), base_features()))

    def test_no_demand_and_no_road(self):
        self.assertIn("no_demand_nearby", self.reasons(buildings_near=4))
        self.assertIn("no_road_access", self.reasons(road_dist_m=None))
        self.assertIn("no_road_access", self.reasons(road_dist_m=1200.0))

    def test_osm_assembly_point_exempt_from_soft_filters_but_not_hazards(self):
        ap = base_candidate(kind="assembly_point", source_tag=True, area_m2=None)
        soft = base_features(area_m2=None, buildings_near=0, road_dist_m=None)
        self.assertEqual(rules.reject_reasons(self.p, ap, soft), [])
        hazard = base_features(area_m2=None, summit_dist_m=1000.0, slope_deg=30.0)
        got = rules.reject_reasons(self.p, ap, hazard)
        self.assertIn("summit_exclusion", got)
        self.assertIn("slope_too_steep", got)

    def test_primary_reason_priority(self):
        self.assertEqual(rules.primary_reason(["no_road_access", "slope_too_steep"]), "slope_too_steep")
        self.assertIsNone(rules.primary_reason([]))
