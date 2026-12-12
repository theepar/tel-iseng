import unittest

import numpy as np

from ranking import geo


class GeoTests(unittest.TestCase):
    def test_haversine_one_degree_latitude(self):
        d = geo.haversine_m(0.0, 0.0, 1.0, 0.0)
        self.assertAlmostEqual(d / 1000.0, 111.19, delta=0.2)

    def test_haversine_zero_and_vector(self):
        self.assertEqual(geo.haversine_m(-7.5, 110.4, -7.5, 110.4), 0.0)
        out = geo.haversine_m(-7.5, 110.4, np.array([-7.5, -7.6]), np.array([110.4, 110.4]))
        self.assertEqual(out.shape, (2,))
        self.assertEqual(out[0], 0.0)

    def test_bearing_cardinals(self):
        self.assertAlmostEqual(geo.bearing_deg(-7.5, 110.4, -7.0, 110.4), 0.0, places=3)
        self.assertAlmostEqual(geo.bearing_deg(-7.5, 110.4, -7.5, 111.0), 90.0, delta=0.3)
        self.assertAlmostEqual(geo.bearing_deg(-7.5, 110.4, -8.0, 110.4), 180.0, places=3)

    def test_angle_diff_wraps(self):
        self.assertEqual(geo.angle_diff_deg(350.0, 10.0), 20.0)
        self.assertEqual(geo.angle_diff_deg(0.0, 180.0), 180.0)

    def test_destination_round_trip(self):
        lat, lng = geo.destination(-7.54, 110.44, 37.0, 8000.0)
        self.assertAlmostEqual(geo.haversine_m(-7.54, 110.44, lat, lng), 8000.0, delta=1.0)
        self.assertAlmostEqual(geo.bearing_deg(-7.54, 110.44, lat, lng), 37.0, delta=0.05)

    def test_point_in_ring(self):
        ring = np.array([[0.0, 0.0], [1.0, 0.0], [1.0, 1.0], [0.0, 1.0], [0.0, 0.0]])
        inside = geo.points_in_ring(ring, [0.5, 1.5], [0.5, 0.5])
        self.assertEqual(list(inside), [True, False])

    def test_min_distance_to_path(self):
        d = geo.min_distance_to_path_m(-7.5, 110.4, -7.5, 110.5, -7.5 + 0.0009, 110.45)
        self.assertAlmostEqual(d, 100.0, delta=3.0)


if __name__ == "__main__":
    unittest.main()
