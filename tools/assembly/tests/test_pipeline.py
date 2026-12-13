import json
import os
import shutil
import tempfile
import unittest

from assembly import config, evaluate, pbfscan, pipeline
from assembly.geo import Projection

from . import world

FAST = {"min_spacing_m": 700.0, "min_new_buildings": 0}
OUTPUT_FILES = ("titik_kumpul.geojson", "titik_kumpul_pack.json", "coverage.json", "run_report.json")


class PipelineBase(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.mkdtemp(prefix="assembly_test_")
        cls.paths = world.build_world(cls.tmp)
        cls.result = pipeline.run_pipeline(cls.paths, FAST, verbose=False)
        cls.report = cls.result["run_report"]
        cls.stages = cls.report["stages"]
        cls.features = {f["properties"]["osm_id"]: f for f in cls.result["geojson"]["features"]}
        cls.by_name = {f["properties"]["name"]: f["properties"] for f in cls.result["geojson"]["features"]}

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def read_out(self, name):
        with open(os.path.join(self.paths["out"], name), "rb") as handle:
            return handle.read()


class ScanTests(PipelineBase):
    def test_scan_counts(self):
        counts = self.report["pbf_scan"]
        self.assertEqual(counts["waterway_ways_river"], 1)
        self.assertEqual(counts["lahar_waterway_ways"], 1)
        self.assertEqual(counts["tall_buildings"], 1)
        self.assertEqual(counts["place_nodes"], 1)
        self.assertGreater(counts["building_ways"], 800)
        self.assertEqual(counts["ways_unresolved"], 0)

    def test_polygon_area_from_pbf(self):
        areas = [c["area_m2"] for c in self.fake_candidates() if c["name"] == "Lapangan Utama"]
        self.assertEqual(len(areas), 1)
        self.assertAlmostEqual(areas[0], 10000.0, delta=60.0)

    def fake_candidates(self):
        from assembly import candidates, osmdb

        b = config.BBOX
        proj = Projection((b[1] + b[3]) / 2.0, (b[0] + b[2]) / 2.0)
        scan = pbfscan.scan_pbf(self.paths["pbf"], b, config.Params(), proj)
        cands, _ = candidates.build_candidates(osmdb.load_places(self.paths["osm_db"]), scan, b)
        return cands

    def test_extra_kind_comes_from_pbf_not_db(self):
        grass = [c for c in self.fake_candidates() if c["kind"] == "grass"]
        self.assertEqual(len(grass), 1)
        self.assertEqual(grass[0]["origin"], "pbf")
        self.assertAlmostEqual(grass[0]["area_m2"], 900.0, delta=10.0)

    def test_point_candidates_have_no_area(self):
        nodes = [c for c in self.fake_candidates() if c["id"].startswith("node/")]
        self.assertTrue(nodes)
        self.assertTrue(all(c["area_m2"] is None for c in nodes))


class HazardFilterTests(PipelineBase):
    def test_rejections_recorded_per_reason(self):
        any_reason = self.stages["rejected_hard_by_any_reason"]
        for code in ("summit_exclusion", "in_river_buffer", "slope_too_steep", "area_below_min", "area_above_max", "kind_area_required", "pdc_river_corridor", "in_lahar_river_buffer"):
            self.assertGreaterEqual(any_reason.get(code, 0), 1, code)

    def test_rejected_candidates_are_not_selected(self):
        names = set(self.by_name)
        for bad in ("Lapangan Dekat Puncak", "Lapangan Di Sungai", "Lapangan Lereng", "Lapangan Kecil", "Taman Raksasa", "Lapangan Tepi Boyong"):
            self.assertNotIn(bad, names)

    def test_no_selected_point_violates_hard_limits(self):
        p = config.Params()
        for f in self.result["geojson"]["features"]:
            feat = f["properties"]["features"]
            self.assertGreaterEqual(feat["summit_dist_m"], feat["summit_exclusion_m"])
            if feat["slope_deg"] is not None:
                self.assertLess(feat["slope_deg"], p["slope_reject_deg"])
            if feat["river_dist_m"] is not None:
                self.assertGreaterEqual(feat["river_dist_m"], p["river_buffer_hard_m"])

    def test_river_proximity_is_warned(self):
        props = self.by_name["Lapangan Tepi Sungai"]
        self.assertTrue(any(w.startswith("Dekat sungai") for w in props["warnings"]))

    def test_summit_found_and_checked(self):
        self.assertEqual(self.report["summit"]["name"], "Gunung Merapi")
        self.assertLess(self.report["summit"]["check_offset_m"], 1000.0)

    def test_facts_cited_with_urls(self):
        self.assertIn("z4", self.report["facts_cited"])
        self.assertTrue(all(row["found"] and row["source_url"] for row in self.report["facts_cited"].values()))


class SelectionOutputTests(PipelineBase):
    def test_spacing_between_non_osm_selected(self):
        import math

        pts = [(f["properties"]["osm_id"], f["geometry"]["coordinates"], f["properties"]["source_tag"]) for f in self.result["geojson"]["features"]]
        proj = Projection(-7.6, 110.4)
        xy = [(o, proj.forward(c[1], c[0]), tag) for o, c, tag in pts]
        for i, (o1, a, t1) in enumerate(xy):
            for o2, b, t2 in xy[i + 1:]:
                if t1 or t2:
                    continue
                self.assertGreaterEqual(math.hypot(a[0] - b[0], a[1] - b[1]), 700.0 - 1.0, (o1, o2))

    def test_osm_assembly_point_is_kept(self):
        self.assertEqual(self.stages["source_tag_kept"], 1)
        self.assertIn("TK Warga", self.by_name)
        self.assertTrue(self.by_name["TK Warga"]["source_tag"])

    def test_unknown_area_point_is_flagged_not_filled(self):
        props = self.by_name["TK Warga"]
        self.assertIsNone(props["features"]["area_m2"])
        self.assertEqual(props["capacity"], 0)
        self.assertEqual(props["capacity_source"], "unknown")
        self.assertIn("Luas lapangan tidak diketahui", props["warnings"])

    def test_capacity_derived_from_area(self):
        props = self.by_name["Lapangan Tepi Sungai"]
        self.assertEqual(props["capacity_source"], "derived:area")
        self.assertFalse(props["capacity_verified"])
        self.assertEqual(props["capacity"], int(props["features"]["area_m2"] * 0.5 / 3.5))

    def test_coverage_report_shape(self):
        cov = self.result["coverage"]
        self.assertGreater(cov["total_cells"], 0)
        self.assertLessEqual(cov["all_cells"]["within_500m"]["cell_share"], cov["all_cells"]["within_1000m"]["cell_share"])
        self.assertLessEqual(cov["all_cells"]["within_1000m"]["cell_share"], cov["all_cells"]["within_2000m"]["cell_share"])
        self.assertIn("top_clusters", cov["uncovered"])


class NamingTests(PipelineBase):
    def test_unnamed_feature_gets_descriptive_name_without_inventing(self):
        derived = [p for p in self.by_name.values() if p["name_source"] != "osm"]
        self.assertTrue(derived)
        self.assertTrue(any(p["name"] == "Lapangan dekat Dusun Kasihan" for p in derived))
        for p in derived:
            self.assertTrue(p["osm_id"])
            self.assertTrue(any("bukan nama OSM" in w for w in p["warnings"]))

    def test_osm_name_is_kept(self):
        self.assertEqual(self.by_name["Lapangan Tepi Sungai"]["name_source"], "osm")


class AttributionTests(PipelineBase):
    def test_every_output_carries_attribution_and_odbl(self):
        for name in OUTPUT_FILES:
            text = self.read_out(name).decode("utf-8")
            self.assertIn(config.ATTRIBUTION, text, name)
            self.assertIn("ODbL 1.0", text, name)

    def test_geojson_each_feature_and_derived_notice(self):
        gj = json.loads(self.read_out("titik_kumpul.geojson"))
        self.assertEqual(gj["derived_database_licence"], "ODbL 1.0")
        self.assertTrue(any("Share-alike" in n for n in gj["notices"]))
        for f in gj["features"]:
            self.assertEqual(f["properties"]["attribution"], config.ATTRIBUTION)
            self.assertIs(f["properties"]["verified"], False)

    def test_pack_each_entry_carries_attribution(self):
        pack = json.loads(self.read_out("titik_kumpul_pack.json"))
        self.assertTrue(pack)
        for entry in pack:
            self.assertEqual(entry["source"], config.ATTRIBUTION)

    def test_run_report_states_limitations(self):
        text = " ".join(self.report["limitations"])
        self.assertIn("Tsunami", text)
        self.assertIn("Earthquake", text)
        self.assertFalse(self.report["reference_data_used"])


class DeterminismTests(PipelineBase):
    def test_same_inputs_same_bytes(self):
        before = {name: self.read_out(name) for name in OUTPUT_FILES}
        again = dict(self.paths)
        again["out"] = os.path.join(self.tmp, "out2")
        pipeline.run_pipeline(again, FAST, verbose=False)
        for name in OUTPUT_FILES:
            with open(os.path.join(again["out"], name), "rb") as handle:
                self.assertEqual(handle.read(), before[name], name)

    def test_timing_is_separate_from_deterministic_report(self):
        self.assertNotIn("seconds", self.read_out("run_report.json").decode("utf-8"))
        timing = json.loads(self.read_out("run_timing.json"))
        self.assertIn("total", timing["seconds"])

    def test_input_hashes_recorded(self):
        for key in ("pbf", "osm_db", "dem", "facts"):
            self.assertEqual(len(self.report["inputs"][key]["sha256"]), 64)


class NoReferenceLeakTests(unittest.TestCase):
    def test_reference_values_never_reach_outputs(self):
        tmp = tempfile.mkdtemp(prefix="assembly_leak_")
        try:
            paths = world.build_world(tmp)
            marker_lat, marker_lng, marker_name = -7.7777771, 110.3333339, "ZZ_REFERENCE_MARKER"
            ref_db = os.path.join(tmp, "dataset.db")
            world.write_reference_db(ref_db, [(marker_lat, marker_lng, marker_name), (-7.6123457, 110.4012349, "ZZ_REFERENCE_TWO")])
            pipeline.run_pipeline(paths, FAST, verbose=False)
            for name in os.listdir(paths["out"]):
                with open(os.path.join(paths["out"], name), "r", encoding="utf-8") as handle:
                    text = handle.read()
                for needle in ("ZZ_REFERENCE", "-7.7777771", "110.3333339", "-7.6123457", "110.4012349", "dataset.db"):
                    self.assertNotIn(needle, text, (name, needle))
            result = evaluate.run_evaluate(ref_db, paths["out"])
            blob = json.dumps(result)
            for needle in ("ZZ_REFERENCE", "7.7777771", "110.3333339"):
                self.assertNotIn(needle, blob)
            self.assertEqual(result["reference_count"], 2)
            self.assertIn("share_within_500m", result)
            self.assertIn("median_distance_m", result)
        finally:
            shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    unittest.main()
