import unittest

from assembly import config, scoring

from .support import base_candidate, base_features, params


class ScoreMonotonicityTests(unittest.TestCase):
    def setUp(self):
        self.p = params()

    def total(self, **kw):
        cand = kw.pop("cand", None) or base_candidate()
        s, _ = scoring.score_candidate(self.p, cand, base_features(**kw))
        return s

    def test_weights_sum_to_one(self):
        self.assertAlmostEqual(sum(self.p["weights"].values()), 1.0)

    def test_bad_weights_rejected(self):
        with self.assertRaises(ValueError):
            config.Params({"weights": {"kind": 0.5, "area": 0.1}})

    def test_unknown_override_rejected(self):
        with self.assertRaises(KeyError):
            config.Params({"nope": 1})

    def test_larger_area_scores_higher(self):
        values = [self.total(area_m2=a) for a in (1000.0, 2000.0, 5000.0, 15000.0, 60000.0)]
        self.assertEqual(values, sorted(values))
        self.assertLess(values[0], values[-1])

    def test_unknown_area_is_penalised_not_fabricated(self):
        unknown = self.total(area_m2=None)
        self.assertLess(unknown, self.total(area_m2=15000.0))
        self.assertEqual(scoring.area_score(None, self.p), self.p["area_unknown_score"])

    def test_farther_from_river_scores_higher(self):
        values = [self.total(river_dist_m=d) for d in (30.0, 60.0, 100.0, 150.0, 400.0)]
        self.assertEqual(values, sorted(values))
        self.assertLess(values[0], values[-1])

    def test_lahar_river_penalised_more_than_plain_river(self):
        plain = self.total(river_dist_m=200.0)
        lahar = self.total(river_dist_m=200.0, lahar_river_dist_m=200.0, lahar_river_token="gendol")
        self.assertLess(lahar, plain)

    def test_gentler_slope_scores_higher(self):
        values = [self.total(slope_deg=s) for s in (0.5, 4.0, 8.0, 12.0, 14.9)]
        self.assertEqual(values, sorted(values, reverse=True))
        self.assertGreater(values[0], values[-1])

    def test_farther_from_summit_scores_higher(self):
        values = [self.total(summit_dist_m=d) for d in (5000.0, 8000.0, 12000.0, 17000.0, 25000.0)]
        self.assertEqual(values, sorted(values))
        self.assertLess(values[0], values[-1])

    def test_summit_score_matches_tier_points(self):
        pts = self.p["summit_margin_score_points"]
        self.assertEqual(scoring.summit_score(0.0, pts), 0.3)
        self.assertEqual(scoring.summit_score(5000.0, pts), 0.6)
        self.assertEqual(scoring.summit_score(10000.0, pts), 0.85)
        self.assertEqual(scoring.summit_score(20000.0, pts), 1.0)
        self.assertEqual(scoring.summit_score(90000.0, pts), 1.0)
        self.assertAlmostEqual(scoring.summit_score(7500.0, pts), 0.725)

    def test_summit_uses_margin_from_sector_boundary(self):
        north = self.total(summit_dist_m=16000.0, summit_bearing_deg=0.0)
        south = self.total(summit_dist_m=16000.0, summit_bearing_deg=180.0)
        self.assertGreater(north, south)

    def test_closer_to_road_scores_higher(self):
        values = [self.total(road_dist_m=d) for d in (20.0, 200.0, 500.0, 900.0)]
        self.assertEqual(values, sorted(values, reverse=True))
        self.assertGreater(values[0], values[-1])

    def test_tall_buildings_nearby_score_lower(self):
        near = self.total(tall_building_dist_m=5.0)
        far = self.total(tall_building_dist_m=60.0)
        self.assertLess(near, far)
        self.assertEqual(far, self.total(tall_building_dist_m=None))

    def test_more_demand_scores_higher(self):
        values = [self.total(buildings_near=n) for n in (5, 30, 100, 400)]
        self.assertEqual(values, sorted(values))
        self.assertLess(values[0], values[-1])

    def test_kind_suitability_orders_kinds(self):
        pitch = self.total(cand=base_candidate(kind="pitch"))
        worship = self.total(cand=base_candidate(kind="place_of_worship"))
        osm = self.total(cand=base_candidate(kind="assembly_point"))
        self.assertGreater(osm, pitch)
        self.assertGreater(pitch, worship)

    def test_footprint_area_is_capped_below_ground_area(self):
        ground = scoring.area_score(self.p["area_full_score_m2"], self.p, footprint=False)
        footprint = scoring.area_score(self.p["footprint_full_score_m2"], self.p, footprint=True)
        self.assertAlmostEqual(ground, 1.0)
        self.assertAlmostEqual(footprint, self.p["footprint_score_factor"])
        self.assertLess(footprint, ground)

    def test_score_stays_in_unit_interval(self):
        for kw in ({}, {"area_m2": None, "slope_deg": None, "road_dist_m": None}, {"summit_dist_m": 1.0, "buildings_near": 0}):
            self.assertTrue(0.0 <= self.total(**kw) <= 1.0)

    def test_parameters_are_tagged(self):
        for name, row in self.p.describe().items():
            self.assertTrue(row["basis"] == "assumption" or row["basis"].startswith("sourced:"), name)


class CapacityTests(unittest.TestCase):
    def setUp(self):
        self.p = params()

    def test_osm_capacity_wins(self):
        result = scoring.estimate_capacity(self.p, base_candidate(osm_capacity=250), base_features(area_m2=100000.0))
        self.assertEqual(result, (250, "osm:capacity", None))

    def test_open_area_formula(self):
        cap, source, flag = scoring.estimate_capacity(self.p, base_candidate(), base_features(area_m2=7000.0))
        self.assertIsNone(flag)
        self.assertEqual(source, "derived:area")
        self.assertEqual(cap, int(7000 * self.p["usable_fraction_open"] / self.p["m2_per_person"]))

    def test_covered_uses_larger_usable_fraction(self):
        open_cap, _, _ = scoring.estimate_capacity(self.p, base_candidate(), base_features(area_m2=700.0))
        covered_cap, _, _ = scoring.estimate_capacity(self.p, base_candidate(covered=True), base_features(area_m2=700.0))
        self.assertGreater(covered_cap, open_cap)

    def test_cap_applies(self):
        cap, _, _ = scoring.estimate_capacity(self.p, base_candidate(), base_features(area_m2=10 ** 7))
        self.assertEqual(cap, self.p["capacity_cap"])

    def test_unknown_area_gives_zero_and_no_source(self):
        self.assertEqual(scoring.estimate_capacity(self.p, base_candidate(), base_features(area_m2=None)), (0, None, None))

    def test_rejected_tags_record_reason(self):
        school = base_candidate(kind="school", osm_capacity=250)
        pitch = base_candidate(osm_capacity=5000)
        self.assertEqual(scoring.estimate_capacity(self.p, school, base_features())[-1], "ignored_kind")
        self.assertEqual(scoring.estimate_capacity(self.p, pitch, base_features())[-1], "ignored_implausible")


class ExplainTests(unittest.TestCase):
    def test_warnings_are_indonesian_and_specific(self):
        p = params()
        cand = base_candidate(area_m2=None)
        f = base_features(area_m2=None, river_dist_m=120.0, summit_dist_m=17000.0, summit_bearing_deg=180.0, slope_deg=9.0, road_dist_m=700.0, tall_building_dist_m=12.0)
        reasons, warnings = scoring.explain(p, cand, f, "derived:id", None)
        self.assertIn("Luas lapangan tidak diketahui", warnings)
        self.assertIn("Dekat sungai (120 m)", warnings)
        self.assertIn("Lereng curam (9 derajat)", warnings)
        self.assertIn("Jauh dari jalan (700 m)", warnings)
        self.assertIn("Dekat bangunan bertingkat (12 m)", warnings)
        self.assertTrue(any(w.startswith("Dalam zona puncak Awas 2010") for w in warnings))
        self.assertIn("Kapasitas tidak diketahui", warnings)
        self.assertTrue(any("bukan nama OSM" in w for w in warnings))

    def test_good_site_has_reasons_and_few_warnings(self):
        reasons, warnings = scoring.explain(params(), base_candidate(), base_features(), "osm", "derived:area")
        self.assertTrue(any(r.startswith("Luas lahan") for r in reasons))
        self.assertTrue(any(r.startswith("Jarak ke puncak Merapi") for r in reasons))
        self.assertEqual(warnings, [scoring.PROXY_WARNING, "Kapasitas perkiraan dari luas, belum diverifikasi"])

    def test_source_tag_reason(self):
        reasons, _ = scoring.explain(params(), base_candidate(source_tag=True), base_features(), "osm", None)
        self.assertTrue(any("emergency=assembly_point" in r for r in reasons))
