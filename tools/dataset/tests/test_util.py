import unittest

from dataset.util import (
    bbox_intersects,
    expand_bbox,
    geometry_bbox,
    haversine_km,
    in_bbox,
    leading_float,
    leading_int,
    parse_bbox,
)


class TestUtil(unittest.TestCase):
    def test_leading_int(self):
        cases = {"200": 200, "200 orang": 200, "300 jiwa": 300, "200 ORANG": 200, "1.200": 1200, "1,500 orang": 1500, "abc": None, "0": None, "": None, None: None, 150: 150, "  75": 75}
        for raw, expected in cases.items():
            self.assertEqual(leading_int(raw), expected, raw)

    def test_leading_float(self):
        self.assertEqual(leading_float("2930"), 2930.0)
        self.assertEqual(leading_float("2930 m"), 2930.0)
        self.assertEqual(leading_float("12,5"), 12.5)
        self.assertEqual(leading_float("-3.5"), -3.5)
        self.assertIsNone(leading_float("high"))

    def test_bbox(self):
        box = (110.15, -7.85, 110.6, -7.35)
        self.assertTrue(in_bbox(-7.54, 110.446, box))
        self.assertFalse(in_bbox(-8.0, 110.446, box))
        self.assertEqual(expand_bbox(box, 1.0), (109.15, -8.85, 111.6, -6.35))
        self.assertTrue(bbox_intersects(box, (110.5, -7.5, 111, -7)))
        self.assertFalse(bbox_intersects(box, (111, -7, 112, -6)))
        self.assertEqual(parse_bbox("1,2,3,4"), (1.0, 2.0, 3.0, 4.0))
        with self.assertRaises(ValueError):
            parse_bbox("3,2,1,4")

    def test_geometry_bbox(self):
        geometry = {"type": "MultiPolygon", "coordinates": [[[[1, 2], [3, 2], [3, 5], [1, 2]]]]}
        self.assertEqual(geometry_bbox(geometry), (1.0, 2.0, 3.0, 5.0))
        self.assertIsNone(geometry_bbox(None))
        self.assertIsNone(geometry_bbox({"type": "Point", "coordinates": []}))

    def test_haversine(self):
        self.assertAlmostEqual(haversine_km(-7.54, 110.446, -7.7956, 110.3695), 29.4, delta=1.0)
        self.assertEqual(haversine_km(1, 1, 1, 1), 0.0)


if __name__ == "__main__":
    unittest.main()
