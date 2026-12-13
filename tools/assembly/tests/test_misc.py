import io
import json
import os
import shutil
import tempfile
import unittest
from contextlib import redirect_stdout

from assembly import cli, config, coverage, evaluate, facts, naming, pbfscan, terrain
from assembly.geo import PointIndex, Projection

from . import world
from .support import base_candidate, base_features, params


class TerrainTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="assembly_terrain_")

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def test_extract_and_sample(self):
        db = os.path.join(self.tmp, "cache.db")
        world.write_dem_cache_db(db, world.dem_bytes())
        out = os.path.join(self.tmp, "data", "S08E110.hgt")
        size = terrain.extract_dem(db, out)
        self.assertEqual(size, world.DEM_SIDE * world.DEM_SIDE * 2)
        t = terrain.Terrain.load(out)
        self.assertAlmostEqual(t.elevation(-7.79, 110.32), 100.0)
        self.assertGreater(t.elevation(-7.85, 110.32), 400.0)
        self.assertGreater(t.slope_deg(-7.845, 110.32), 15.0)
        self.assertLess(t.slope_deg(-7.79, 110.32), 0.01)
        self.assertIsNone(t.elevation(-6.0, 110.32))

    def test_missing_tile_raises(self):
        db = os.path.join(self.tmp, "empty.db")
        world.write_dem_cache_db(db, b"\x00\x00" * 4, url="https://x.invalid/other.gz")
        with self.assertRaises(FileNotFoundError):
            terrain.extract_dem(db, os.path.join(self.tmp, "x.hgt"))

    def test_extract_does_not_modify_source(self):
        db = os.path.join(self.tmp, "cache.db")
        world.write_dem_cache_db(db, world.dem_bytes())
        before = os.path.getsize(db)
        terrain.extract_dem(db, os.path.join(self.tmp, "x.hgt"))
        self.assertEqual(os.path.getsize(db), before)


class EvaluateTests(unittest.TestCase):
    def test_share_and_median(self):
        reference = [(-7.7, 110.3), (-7.7, 110.4)]
        near = world.at(200, 0, -7.7, 110.3)
        selected = [near, (-7.6, 110.5)]
        out = evaluate.evaluate_points(reference, selected, (300.0, 1000.0))
        self.assertEqual(out["reference_count"], 2)
        self.assertEqual(out["share_within_300m"], 0.5)
        self.assertEqual(out["count_within_300m"], 1)
        self.assertEqual(out["share_within_1000m"], 0.5)
        self.assertGreater(out["median_distance_m"], 1000.0)
        self.assertNotIn("lat", json.dumps(out))

    def test_empty_inputs(self):
        self.assertEqual(evaluate.evaluate_points([], [(0, 0)]), {"reference_count": 0})
        self.assertEqual(evaluate.evaluate_points([(0, 0)], [])["selected_count"], 0)

    def test_reference_filtered_to_bbox(self):
        tmp = tempfile.mkdtemp(prefix="assembly_ref_")
        try:
            db = os.path.join(tmp, "ref.db")
            world.write_reference_db(db, [(-7.7, 110.3, "in"), (0.0, 0.0, "out")])
            self.assertEqual(len(evaluate.load_reference(db)), 1)
        finally:
            shutil.rmtree(tmp, ignore_errors=True)


class NamingTests(unittest.TestCase):
    def make_ctx(self, named_features=()):
        class Ctx:
            pass

        ctx = Ctx()
        ctx.params = params()
        ctx.named = PointIndex(250.0)
        for x, y, payload in named_features:
            ctx.named.add(x, y, payload)
        return ctx

    def test_osm_name_wins(self):
        ctx = self.make_ctx()
        name, source = naming.resolve_name(ctx, PointIndex(500.0), base_candidate(name="Lapangan Asli"), base_features())
        self.assertEqual((name, source), ("Lapangan Asli", "osm"))

    def test_place_phrase_and_prefix(self):
        index = PointIndex(500.0)
        index.add(100.0, 0.0, ("Kinahrejo", "hamlet"))
        ctx = self.make_ctx()
        name, source = naming.resolve_name(ctx, index, base_candidate(), base_features())
        self.assertEqual((name, source), ("Lapangan dekat Dusun Kinahrejo", "derived:place"))
        index2 = PointIndex(500.0)
        index2.add(100.0, 0.0, ("Dusun Bodeh", "hamlet"))
        name, _ = naming.resolve_name(ctx, index2, base_candidate(), base_features())
        self.assertEqual(name, "Lapangan dekat Dusun Bodeh")

    def test_falls_back_to_named_feature_then_id(self):
        ctx = self.make_ctx([(300.0, 0.0, ("node/9", "SD Contoh", "school"))])
        name, source = naming.resolve_name(ctx, PointIndex(500.0), base_candidate(), base_features())
        self.assertEqual((name, source), ("Lapangan dekat SD Contoh", "derived:feature"))
        bare = self.make_ctx()
        name, source = naming.resolve_name(bare, PointIndex(500.0), base_candidate(id="way/77"), base_features())
        self.assertEqual(source, "derived:id")
        self.assertIn("way/77", name)

    def test_worship_label_by_religion(self):
        cand = base_candidate(kind="place_of_worship", tags={"religion": "muslim"})
        self.assertEqual(naming.kind_label(cand), "Halaman masjid")


class CoverageTests(unittest.TestCase):
    def test_shares_and_clusters(self):
        class Scan:
            demand_cells = {(0, 0): 10, (1, 0): 10, (40, 0): 30, (41, 0): 20}

        p = params()
        proj = Projection(-7.6, 110.4)
        summit_x, summit_y = 1.0e6, 1.0e6
        lat, lng = proj.inverse(summit_x, summit_y)
        summit = {"x": summit_x, "y": summit_y, "lat": lat, "lng": lng}
        selected = [{"id": "a", "x": 125.0, "y": 125.0}]
        index = PointIndex(500.0)
        index.add(10000.0, 0.0, ("Desa Jauh", "village"))
        cov = coverage.coverage_report(p, Scan, proj, selected, summit, index)
        self.assertEqual(cov["total_cells"], 4)
        self.assertEqual(cov["all_cells"]["within_1000m"]["cell_share"], 0.5)
        self.assertAlmostEqual(cov["all_cells"]["within_1000m"]["building_share"], 20 / 70.0, places=4)
        self.assertEqual(cov["uncovered"]["clusters_total"], 1)
        top = cov["uncovered"]["top_clusters"][0]
        self.assertEqual(top["buildings"], 50)
        self.assertEqual(top["nearest_named_place"], "Desa Jauh")
        self.assertFalse(top["inside_summit_exclusion"])


class FactsTests(unittest.TestCase):
    def test_real_facts_file_has_all_cited_ids(self):
        path = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "ranking", "backtest", "merapi_facts.json")
        if not os.path.isfile(path):
            self.skipTest("facts file not present")
        _, index = facts.load_facts(path)
        cited = facts.cited_facts(index, facts.facts_cited_by_params(config.Params()))
        self.assertTrue(cited)
        for fid, row in cited.items():
            self.assertTrue(row["found"], fid)
            self.assertTrue(row["source_url"], fid)


class RefineKindTests(unittest.TestCase):
    def test_kindergarten_split_from_school(self):
        from assembly import candidates

        self.assertEqual(candidates.refine_kind("school", {"amenity": "kindergarten"}), "kindergarten")
        self.assertEqual(candidates.refine_kind("school", {"amenity": "school"}), "school")
        self.assertEqual(candidates.refine_kind("pitch", {"amenity": "kindergarten"}), "pitch")


class PbfScanHelperTests(unittest.TestCase):
    def test_lahar_token_matching(self):
        self.assertEqual(pbfscan.lahar_token("Kali Gendol"), "gendol")
        self.assertEqual(pbfscan.lahar_token("Sungai Code"), "code")
        self.assertIsNone(pbfscan.lahar_token("Kali Biasa"))
        self.assertIsNone(pbfscan.lahar_token(None))
        self.assertIsNone(pbfscan.lahar_token("Codeine Creek"))


class CliTests(unittest.TestCase):
    def test_build_report_evaluate(self):
        tmp = tempfile.mkdtemp(prefix="assembly_cli_")
        try:
            paths = world.build_world(tmp)
            ref = os.path.join(tmp, "ref.db")
            world.write_reference_db(ref, [(-7.7, 110.3, "x")])
            argv = ["build", "--pbf", paths["pbf"], "--osm-db", paths["osm_db"], "--dem", paths["dem"], "--facts", paths["facts"], "--out", paths["out"], "--min-spacing", "700", "--quiet"]
            buf = io.StringIO()
            with redirect_stdout(buf):
                self.assertEqual(cli.main(argv), 0)
            self.assertIn("selected:", buf.getvalue())
            buf = io.StringIO()
            with redirect_stdout(buf):
                self.assertEqual(cli.main(["report", "--out", paths["out"]]), 0)
            self.assertIn(config.ATTRIBUTION, buf.getvalue())
            buf = io.StringIO()
            with redirect_stdout(buf):
                self.assertEqual(cli.main(["evaluate", "--reference-db", ref, "--out", paths["out"]]), 0)
            result = json.loads(buf.getvalue())
            self.assertEqual(result["reference_count"], 1)
            self.assertNotIn("-7.7", buf.getvalue())
        finally:
            shutil.rmtree(tmp, ignore_errors=True)

    def test_report_without_build_fails_cleanly(self):
        tmp = tempfile.mkdtemp(prefix="assembly_cli_")
        try:
            self.assertEqual(cli.main(["report", "--out", tmp]), 2)
        finally:
            shutil.rmtree(tmp, ignore_errors=True)

    def test_extract_dem_command(self):
        tmp = tempfile.mkdtemp(prefix="assembly_cli_")
        try:
            db = os.path.join(tmp, "cache.db")
            world.write_dem_cache_db(db, world.dem_bytes())
            target = os.path.join(tmp, "dem", "S08E110.hgt")
            buf = io.StringIO()
            with redirect_stdout(buf):
                self.assertEqual(cli.main(["extract-dem", "--source-db", db, "--dem", target]), 0)
            self.assertTrue(os.path.isfile(target))
        finally:
            shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    unittest.main()
