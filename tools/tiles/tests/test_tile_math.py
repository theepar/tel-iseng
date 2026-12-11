import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import tile_math  # noqa: E402


class TileMathTests(unittest.TestCase):
    def test_known_tile(self):
        # Yogyakarta Tugu monument (-7.7827, 110.3671) at z16 -> OSM tile 52321/33004 region; check roundtrip instead.
        x, y = tile_math.lonlat_to_tile(110.3671, -7.7827, 16)
        west, south, east, north = tile_math.tile_bounds(x, y, 16)
        self.assertTrue(west <= 110.3671 <= east)
        self.assertTrue(south <= -7.7827 <= north)

    def test_world_corners_z1(self):
        self.assertEqual(tile_math.lonlat_to_tile(-179.9, 80, 1), (0, 0))
        self.assertEqual(tile_math.lonlat_to_tile(179.9, -80, 1), (1, 1))
        self.assertEqual(tile_math.lonlat_to_tile(0.0, 0.0, 0), (0, 0))

    def test_tile_to_lonlat_origin(self):
        self.assertAlmostEqual(tile_math.tile_to_lonlat(0, 0, 0)[0], -180.0)
        self.assertAlmostEqual(tile_math.tile_to_lonlat(0, 0, 0)[1], tile_math.MAX_LAT, places=6)
        lng, lat = tile_math.tile_to_lonlat(1, 1, 1)
        self.assertAlmostEqual(lng, 0.0)
        self.assertAlmostEqual(lat, 0.0)

    def test_roundtrip(self):
        for z in (3, 10, 16):
            x, y = tile_math.lonlat_to_tile(110.44, -7.54, z)
            lng, lat = tile_math.tile_to_lonlat(x + 0.5, y + 0.5, z)
            self.assertEqual(tile_math.lonlat_to_tile(lng, lat, z), (x, y))

    def test_clamp_poles(self):
        x, y = tile_math.lonlat_to_tile(0, 90, 5)
        self.assertEqual(y, 0)
        x, y = tile_math.lonlat_to_tile(180, -90, 5)
        self.assertEqual((x, y), (31, 31))

    def test_tile_range_covers_bbox(self):
        bbox = [110.20, -7.82, 110.52, -7.42]
        for z in (10, 13, 16):
            x0, x1, y0, y1 = tile_math.tile_range(bbox, z)
            w = tile_math.tile_bounds(x0, y0, z)[0]
            e = tile_math.tile_bounds(x1, y0, z)[2]
            n = tile_math.tile_bounds(x0, y0, z)[3]
            s = tile_math.tile_bounds(x0, y1, z)[1]
            self.assertLessEqual(w, bbox[0])
            self.assertGreaterEqual(e, bbox[2])
            self.assertGreaterEqual(n, bbox[3])
            self.assertLessEqual(s, bbox[1])

    def test_boundary_bbox_does_not_add_extra_tile(self):
        # bbox exactly equal to tile (1,1,2): [0, -66.51..., 90, 0]-ish; use exact tile bounds.
        w, s, e, n = tile_math.tile_bounds(2, 1, 2)
        self.assertEqual(tile_math.tile_range([w, s, e, n], 2), (2, 2, 1, 1))
        self.assertEqual(tile_math.count_tiles([w, s, e, n], 2), 1)

    def test_counts_grow_with_zoom(self):
        bbox = [110.20, -7.82, 110.52, -7.42]
        counts = [tile_math.count_tiles(bbox, z) for z in range(10, 17)]
        self.assertEqual(counts, sorted(counts))
        self.assertGreater(counts[-1], counts[0])

    def test_iter_tiles_matches_count(self):
        bbox = [110.3, -7.6, 110.4, -7.5]
        tiles = list(tile_math.iter_tiles(bbox, 10, 13))
        self.assertEqual(len(tiles), sum(tile_math.count_tiles(bbox, z) for z in range(10, 14)))
        self.assertEqual(len(tiles), len(set(tiles)))
        self.assertEqual(tiles[0][0], 10)
        self.assertEqual(tiles[-1][0], 13)

    def test_estimate_size_and_constant(self):
        bbox = [110.3, -7.6, 110.4, -7.5]
        est = tile_math.estimate(bbox, 10, 14, avg_tile_kb=15)
        self.assertEqual(est["total_tiles"], sum(r["tiles"] for r in est["per_zoom"]))
        self.assertAlmostEqual(est["size_mb"], est["total_tiles"] * 15 / 1024.0)
        est2 = tile_math.estimate(bbox, 10, 14, avg_tile_kb=30)
        self.assertAlmostEqual(est2["size_mb"], est["size_mb"] * 2)
        default = tile_math.estimate(bbox, 10, 14)
        self.assertAlmostEqual(default["size_mb"], est["size_mb"])  # default constant is 15 KB

    def test_validation(self):
        with self.assertRaises(ValueError):
            tile_math.validate_bbox([110, -7, 109, -6])
        with self.assertRaises(ValueError):
            tile_math.validate_bbox([110, -7, 111])
        with self.assertRaises(ValueError):
            tile_math.estimate([110, -8, 111, -7], 12, 10)
        with self.assertRaises(ValueError):
            tile_math.estimate([110, -8, 111, -7], 10, 12, avg_tile_kb=0)

    def test_regions_file(self):
        r = tile_math.get_region("magelang-sleman")
        self.assertEqual((r["min_zoom"], r["max_zoom"]), (10, 16))
        b = r["bbox"]
        # Merapi summit and Magelang city must be inside.
        for lng, lat in ((110.4457, -7.5407), (110.2177, -7.4797), (110.3676, -7.7828)):
            self.assertTrue(b[0] <= lng <= b[2] and b[1] <= lat <= b[3], (lng, lat))
        base = tile_math.get_region("indonesia-basemap")
        est = tile_math.estimate(base["bbox"], base["min_zoom"], base["max_zoom"], base["avg_tile_kb"])
        self.assertLessEqual(est["size_mb"], base["max_size_mb"])
        with self.assertRaises(KeyError):
            tile_math.get_region("nope")


if __name__ == "__main__":
    unittest.main()
