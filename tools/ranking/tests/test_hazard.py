import unittest

import numpy as np

from ranking import hazard, simulator


class AlertTests(unittest.TestCase):
    def test_radius_is_base_off_axis_and_extended_on_axis(self):
        st = hazard.AlertState("siaga", 5.0, 10.0, 160.0, 0.4)
        self.assertAlmostEqual(float(st.radius_km(160.0, "current")), 7.0)
        self.assertAlmostEqual(float(st.radius_km(340.0, "current")), 5.0, places=3)
        self.assertGreater(float(st.radius_km(160.0, "next")), float(st.radius_km(340.0, "next")))

    def test_sampled_states_follow_configuration(self):
        rng = np.random.default_rng(0)
        radii, _ = hazard.load_radii()
        for _ in range(500):
            st = hazard.sample_alert_state(rng, radii)
            self.assertIn(st.current_km, {r for r, _ in radii[st.level]["current"]})
            self.assertEqual(st.next_km, radii[st.level]["next"][st.current_km])
            self.assertTrue(0.0 <= st.sector_ext <= hazard.SECTOR_EXT_MAX[st.level])
            self.assertTrue(0.0 <= st.axis_deg < 360.0)

    def test_documented_coefficients_match_code(self):
        self.assertEqual(simulator.coef("alert_level_weights"), hazard.LEVEL_WEIGHTS)
        self.assertEqual(simulator.coef("sector_extension_max"), hazard.SECTOR_EXT_MAX)
        radii = simulator.coef("alert_radii_km")
        self.assertEqual([r for r, _ in hazard.DEFAULT_RADII["waspada"]["current"]], [radii["waspada"]])
        self.assertEqual([r for r, _ in hazard.DEFAULT_RADII["siaga"]["current"]], [radii["siaga"]])
        self.assertEqual(tuple(r for r, _ in hazard.DEFAULT_RADII["awas"]["current"]), tuple(radii["awas"]))

    def test_levels_ordered(self):
        self.assertEqual(hazard.LEVELS, ("waspada", "siaga", "awas"))
        for level in hazard.LEVELS:
            for cur, nxt in hazard.DEFAULT_RADII[level]["next"].items():
                self.assertLess(cur, nxt)

    def test_radii_reconcile_with_facts_file(self):
        if not hazard.DEFAULT_FACTS_PATH.exists():
            self.skipTest("merapi_facts.json not present")
        check = hazard.check_against_facts()
        self.assertEqual(check["status"], "ok", check)

    def test_check_handles_missing_file(self):
        check = hazard.check_against_facts("does-not-exist.json")
        self.assertEqual(check["status"], "facts file missing")


if __name__ == "__main__":
    unittest.main()
