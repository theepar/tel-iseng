import math
import random
import unittest

from assembly import geo


class GeometryTests(unittest.TestCase):
    def test_square_area_and_centroid(self):
        points = [(0, 0), (100, 0), (100, 50), (0, 50), (0, 0)]
        area, cx, cy = geo.polygon_area_centroid(points)
        self.assertAlmostEqual(area, 5000.0)
        self.assertAlmostEqual(cx, 50.0)
        self.assertAlmostEqual(cy, 25.0)

    def test_area_orientation_independent(self):
        ccw = [(0, 0), (10, 0), (10, 10), (0, 10)]
        cw = list(reversed(ccw))
        self.assertAlmostEqual(geo.polygon_area_centroid(ccw)[0], geo.polygon_area_centroid(cw)[0])

    def test_degenerate_polygon(self):
        self.assertIsNone(geo.polygon_area_centroid([(0, 0), (1, 1), (2, 2)]))
        self.assertIsNone(geo.polygon_area_centroid([(0, 0), (1, 1)]))

    def test_projection_roundtrip_and_scale(self):
        proj = geo.Projection(-7.6, 110.4)
        x, y = proj.forward(-7.6 + 0.001, 110.4)
        self.assertAlmostEqual(x, 0.0, places=6)
        self.assertAlmostEqual(y, 111.195, delta=0.01)
        lat, lng = proj.inverse(*proj.forward(-7.55, 110.45))
        self.assertAlmostEqual(lat, -7.55, places=9)
        self.assertAlmostEqual(lng, 110.45, places=9)

    def test_projected_area_matches_known_size(self):
        proj = geo.Projection(-7.6, 110.4)
        corners = [proj.forward(-7.6 + dy / 111195.0, 110.4 + dx / (111195.0 * math.cos(math.radians(-7.6)))) for dx, dy in ((0, 0), (200, 0), (200, 100), (0, 100))]
        area = geo.polygon_area_centroid(corners)[0]
        self.assertAlmostEqual(area, 20000.0, delta=50.0)

    def test_point_segment_distance(self):
        d, qx, qy = geo.point_segment_distance(5, 5, 0, 0, 10, 0)
        self.assertAlmostEqual(d, 5.0)
        self.assertEqual((qx, qy), (5.0, 0.0))
        d, qx, qy = geo.point_segment_distance(-3, 4, 0, 0, 10, 0)
        self.assertAlmostEqual(d, 5.0)
        self.assertEqual((qx, qy), (0.0, 0.0))
        d, _, _ = geo.point_segment_distance(3, 4, 0, 0, 0, 0)
        self.assertAlmostEqual(d, 5.0)

    def test_point_polyline_distance(self):
        line = [(0, 0), (10, 0), (10, 10)]
        d, qx, qy = geo.point_polyline_distance(12, 5, line)
        self.assertAlmostEqual(d, 2.0)
        self.assertEqual((qx, qy), (10.0, 5.0))

    def test_segment_index_matches_brute_force(self):
        rng = random.Random(7)
        lines = []
        index = geo.SegmentIndex(200.0)
        for i in range(60):
            pts = [(rng.uniform(0, 5000), rng.uniform(0, 5000)) for _ in range(rng.randint(2, 5))]
            lines.append(pts)
            index.add_polyline(pts, "t%d" % i)
        for _ in range(80):
            px, py = rng.uniform(0, 5000), rng.uniform(0, 5000)
            brute = min(geo.point_polyline_distance(px, py, pts)[0] for pts in lines)
            hit = index.nearest(px, py, 10000.0)
            self.assertAlmostEqual(hit[0], brute, places=6)

    def test_segment_index_respects_max_distance(self):
        index = geo.SegmentIndex(100.0)
        index.add_polyline([(0, 0), (100, 0)], "a")
        self.assertIsNone(index.nearest(0, 500, 200.0))
        self.assertIsNotNone(index.nearest(0, 150, 200.0))

    def test_point_index_nearest_skip_and_within(self):
        index = geo.PointIndex(100.0)
        index.add(0, 0, "a")
        index.add(50, 0, "b")
        index.add(900, 0, "c")
        self.assertEqual(index.nearest(10, 0, 1000.0)[3], "a")
        self.assertEqual(index.nearest(10, 0, 1000.0, skip="a")[3], "b")
        self.assertIsNone(index.nearest(5000, 0, 100.0))
        self.assertEqual(sorted(p[2] for p in index.within(0, 0, 100.0)), ["a", "b"])

    def test_point_in_polygon(self):
        square = [(0, 0), (10, 0), (10, 10), (0, 10)]
        self.assertTrue(geo.point_in_polygon(5, 5, square))
        self.assertFalse(geo.point_in_polygon(15, 5, square))
        ring = [(0, 0), (10, 0), (10, 10), (6, 10), (6, 4), (4, 4), (4, 10), (0, 10)]
        self.assertFalse(geo.point_in_polygon(5, 8, ring))

    def test_haversine_known_distance(self):
        self.assertAlmostEqual(geo.haversine_m(0, 0, 0, 1), 111195.0, delta=200.0)
        self.assertEqual(geo.haversine_m(-7.5, 110.4, -7.5, 110.4), 0.0)
