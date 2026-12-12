import gzip
import json
import math
import struct
import unittest

from dataset import dem, sources
from dataset.errors import SourceLimitExceeded
from dataset.sources import elevation

from .test_sources import BBOX, SourceTestCase


def grid_bytes(values):
    return struct.pack(">%dh" % len(values), *values)


GRID = [
    100, 110, 120,
    200, 210, 220,
    300, 310, 320,
]


class TestHgtTile(unittest.TestCase):
    def setUp(self):
        self.tile = dem.HgtTile(grid_bytes(GRID), -8, 110)

    def test_node_values(self):
        self.assertEqual(self.tile.elevation(-7.5, 110.5), 210)
        self.assertEqual(self.tile.elevation(-7.0, 110.0), 100)
        self.assertEqual(self.tile.elevation(-8.0, 111.0), 320)

    def test_bilinear_midpoint(self):
        self.assertAlmostEqual(self.tile.elevation(-7.25, 110.25), 155.0)

    def test_outside_tile_is_none(self):
        self.assertIsNone(self.tile.elevation(-6.9, 110.5))
        self.assertIsNone(self.tile.elevation(-7.5, 111.2))

    def test_void_corner_gives_none(self):
        values = list(GRID)
        values[4] = dem.VOID
        tile = dem.HgtTile(grid_bytes(values), -8, 110)
        self.assertIsNone(tile.elevation(-7.5, 110.5))
        self.assertIsNone(tile.elevation(-7.25, 110.25))

    def test_void_elsewhere_keeps_other_cells(self):
        values = list(GRID)
        values[8] = dem.VOID
        tile = dem.HgtTile(grid_bytes(values), -8, 110)
        self.assertAlmostEqual(tile.elevation(-7.25, 110.25), 155.0)
        self.assertIsNone(tile.elevation(-7.75, 110.75))

    def test_slope_matches_gradient(self):
        lat = -7.5
        dy = 2 * 0.5 * dem.METERS_PER_DEG_LAT
        dx = dy * math.cos(math.radians(lat))
        expected = math.degrees(math.atan(math.hypot(20 / dx, 200 / dy)))
        self.assertAlmostEqual(self.tile.slope_deg(lat, 110.5), expected, places=6)

    def test_slope_none_at_edge(self):
        self.assertIsNone(self.tile.slope_deg(-7.0, 110.0))

    def test_rejects_bad_sizes(self):
        with self.assertRaises(dem.DemError):
            dem.HgtTile(b"\x00\x00\x00", -8, 110)
        with self.assertRaises(dem.DemError):
            dem.HgtTile(grid_bytes([1, 2, 3, 4, 5]), -8, 110)
        with self.assertRaises(dem.DemError):
            dem.HgtTile(grid_bytes([1]), -8, 110)


class TestTileNames(unittest.TestCase):
    def test_name_for_point(self):
        self.assertEqual(dem.tile_name(-7.5, 110.3), "S08E110")
        self.assertEqual(dem.tile_name(7.5, -110.3), "N07W111")

    def test_origin_round_trip(self):
        self.assertEqual(dem.tile_origin("S08E110"), (-8, 110))
        self.assertEqual(dem.tile_origin("N07W111"), (7, -111))
        with self.assertRaises(dem.DemError):
            dem.tile_origin("X08E110")

    def test_bbox_tiles(self):
        self.assertEqual(dem.tiles_for_bbox(BBOX), ["S08E110"])
        self.assertEqual(dem.tiles_for_bbox((109.9, -7.85, 110.6, -7.35)), ["S08E109", "S08E110"])


class TestElevationSource(SourceTestCase):
    def serve(self, values=None):
        body = gzip.compress(grid_bytes(values or GRID))
        self.server.add("/skadi/S08/S08E110.hgt.gz", (200, {"Content-Type": "application/x-gzip"}, body))

    def add_place(self, source_id, lat, lng, elevation_m=None, tags=None):
        self.store.upsert_place("t", source_id, "school", source_id, lat, lng, elevation_m=elevation_m, tags=tags)

    def run_source(self):
        limits = sources.source_limits("elevation", {"base_urls": {"elevation": self.server.base + "/skadi/"}})
        return elevation.collect(self.client, self.store, BBOX, limits)

    def test_fills_missing_elevation_and_records_slope(self):
        self.serve()
        self.add_place("a", -7.5, 110.5)
        result = self.run_source()
        row = self.rows("SELECT elevation_m, tags_json FROM places WHERE source_id = 'a'")[0]
        tags = json.loads(row["tags_json"])
        self.assertEqual(row["elevation_m"], 210.0)
        self.assertEqual(tags["dem_elevation_m"], 210.0)
        self.assertGreater(tags["dem_slope_deg"], 0)
        self.assertEqual(result, {"tiles": 1, "places_updated": 1, "places_without_dem": 0})

    def test_keeps_existing_elevation_but_records_dem_value(self):
        self.serve()
        self.add_place("b", -7.5, 110.5, elevation_m=50.0, tags={"keep": "me"})
        self.run_source()
        row = self.rows("SELECT elevation_m, tags_json FROM places WHERE source_id = 'b'")[0]
        tags = json.loads(row["tags_json"])
        self.assertEqual(row["elevation_m"], 50.0)
        self.assertEqual(tags["dem_elevation_m"], 210.0)
        self.assertEqual(tags["keep"], "me")

    def test_place_outside_tile_is_untouched(self):
        self.serve()
        self.add_place("c", -6.5, 110.5)
        result = self.run_source()
        row = self.rows("SELECT elevation_m, tags_json FROM places WHERE source_id = 'c'")[0]
        self.assertIsNone(row["elevation_m"])
        self.assertIsNone(row["tags_json"])
        self.assertEqual(result["places_without_dem"], 1)

    def test_second_run_uses_cache(self):
        self.serve()
        self.add_place("a", -7.5, 110.5)
        self.run_source()
        self.run_source()
        self.assertEqual(len(self.server.hits("/skadi/S08/S08E110.hgt.gz")), 1)

    def test_tile_url(self):
        self.assertEqual(
            elevation.tile_url("https://h/skadi/", "S08E110"),
            "https://h/skadi/S08/S08E110.hgt.gz",
        )

    def test_inflate_refuses_bomb(self):
        original = elevation.MAX_TILE_BYTES
        elevation.MAX_TILE_BYTES = 1000
        self.addCleanup(setattr, elevation, "MAX_TILE_BYTES", original)
        with self.assertRaises(SourceLimitExceeded):
            elevation.inflate(gzip.compress(b"\x00" * 5000))

    def test_registered_and_not_restricted(self):
        self.assertIn("elevation", sources.NAMES)
        self.assertFalse(elevation.META["restricted"])


if __name__ == "__main__":
    unittest.main()
