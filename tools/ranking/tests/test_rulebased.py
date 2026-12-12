import unittest

from ranking import rulebased as rb


def row(**kw):
    base = {
        "duration_min": 10.0,
        "avoids_hazards": 1.0,
        "type_assembly_point": 0.0,
        "type_posko": 0.0,
        "has_height": 0.0,
        "height_gain_m": 0.0,
        "people": 0.0,
        "capacity": 0.0,
        "missing_critical": 0.0,
        "missing_other": 0.0,
        "has_heading": 0.0,
        "heading_diff_deg": 0.0,
    }
    base.update(kw)
    return base


class RuleBasedPortTests(unittest.TestCase):
    def test_base_penalties(self):
        self.assertEqual(rb.evaluate_row(row()), 10.0)
        self.assertEqual(rb.evaluate_row(row(avoids_hazards=0.0)), 130.0)
        self.assertEqual(rb.evaluate_row(row(type_assembly_point=1.0)), 13.0)

    def test_height_bonus_is_clamped(self):
        self.assertEqual(rb.evaluate_row(row(has_height=1.0, height_gain_m=100.0)), 0.0)
        self.assertEqual(rb.evaluate_row(row(has_height=1.0, height_gain_m=5000.0)), -5.0)
        self.assertEqual(rb.evaluate_row(row(has_height=1.0, height_gain_m=-5000.0)), 20.0)

    def test_capacity_shortfall(self):
        self.assertEqual(rb.evaluate_row(row(people=40.0, capacity=20.0)), 25.0)
        self.assertEqual(rb.evaluate_row(row(people=40.0, capacity=0.0)), 10.0)

    def test_needs_and_heading(self):
        self.assertEqual(rb.evaluate_row(row(missing_critical=1.0, missing_other=2.0)), 47.0)
        self.assertEqual(rb.evaluate_row(row(has_heading=1.0, heading_diff_deg=180.0)), 18.0)
        self.assertEqual(rb.evaluate_row(row(has_heading=1.0, heading_diff_deg=30.0)), 10.0)

    def test_ranking_order(self):
        rows = [
            row(duration_min=5.0, avoids_hazards=0.0),
            row(duration_min=50.0),
            row(duration_min=90.0, type_posko=1.0),
            row(duration_min=20.0),
        ]
        self.assertEqual(rb.rank_rows(rows), [4, 3, 1, 2])


if __name__ == "__main__":
    unittest.main()
