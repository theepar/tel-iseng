import math
import unittest

import numpy as np

from ranking import geo, scenarios, simulator, travel
from ranking.constants import SUMMIT_LAT, SUMMIT_LNG

from .fixtures import make_candidate, make_context, make_route, make_scenario

LATENT = simulator.Latent(capacity_true=500.0, facilities_true=frozenset({"water", "toilet"}))


def cand_at(d_km, bearing=180.0, **kw):
    lat, lng = geo.destination(SUMMIT_LAT, SUMMIT_LNG, bearing, d_km * 1000.0)
    return make_candidate("x", lat, lng, **kw)


def clean(sc, cand, route=None, latent=LATENT):
    return simulator.simulate_candidate(sc, cand, route or make_route(), latent, None)


class MonotonicTests(unittest.TestCase):
    def test_inside_current_zone_never_better_than_outside(self):
        for level, cur, nxt in (("waspada", 3.0, 5.0), ("siaga", 5.0, 10.0), ("awas", 15.0, 20.0)):
            sc = make_scenario(level=level, current=cur, nxt=nxt)
            outside = clean(sc, cand_at(cur + 4.0))
            inside = clean(sc, cand_at(cur - 1.5))
            self.assertLess(inside.utility_clean, outside.utility_clean, level)

    def test_utility_never_improves_deeper_inside(self):
        for level, cur, nxt in (("waspada", 3.0, 5.0), ("siaga", 5.0, 10.0), ("awas", 10.0, 15.0)):
            sc = make_scenario(level=level, current=cur, nxt=nxt, ext=0.3)
            ds = [cur + 8.0, cur + 4.0, cur + 1.0, cur, cur - 1.0, cur - 2.5]
            utils = [clean(sc, cand_at(max(d, 0.6))).utility_clean for d in ds]
            for a, b in zip(utils, utils[1:]):
                self.assertLessEqual(b, a + 1e-9, level)

    def test_next_zone_is_worse_than_beyond_it(self):
        sc = make_scenario(level="siaga", current=5.0, nxt=10.0)
        beyond = clean(sc, cand_at(14.0)).utility_clean
        between = clean(sc, cand_at(7.5)).utility_clean
        self.assertLess(between, beyond)

    def test_deeper_krb_zone_is_not_better(self):
        sc = make_scenario(level="siaga", current=5.0, nxt=10.0)
        utils = [clean(sc, cand_at(7.0, krb=z)).utility_clean for z in (0, 1, 2, 3)]
        for a, b in zip(utils, utils[1:]):
            self.assertLessEqual(b, a + 1e-9)

    def test_higher_alert_is_not_better_for_same_shelter(self):
        cand = cand_at(7.0)
        a = clean(make_scenario(level="waspada", current=3.0, nxt=5.0), cand).utility_clean
        b = clean(make_scenario(level="siaga", current=5.0, nxt=10.0), cand).utility_clean
        c = clean(make_scenario(level="awas", current=10.0, nxt=15.0), cand).utility_clean
        self.assertGreaterEqual(a, b)
        self.assertGreaterEqual(b, c)

    def test_capacity_shortfall_lowers_utility(self):
        sc = make_scenario(people=50, level="awas", current=10.0, nxt=15.0)
        cand = cand_at(18.0)
        roomy = clean(sc, cand, latent=simulator.Latent(500.0, frozenset({"water"})))
        tight = clean(sc, cand, latent=simulator.Latent(30.0, frozenset({"water"})))
        self.assertLess(tight.utility_clean, roomy.utility_clean)
        self.assertGreater(tight.components["crowding"], roomy.components["crowding"])

    def test_capacity_irrelevant_for_tiny_group_in_empty_shelter(self):
        sc = make_scenario(people=1, level="waspada", current=3.0, nxt=5.0)
        cand = cand_at(18.0)
        a = clean(sc, cand, latent=simulator.Latent(500.0, frozenset({"water"})))
        b = clean(sc, cand, latent=simulator.Latent(400.0, frozenset({"water"})))
        self.assertAlmostEqual(a.utility_clean, b.utility_clean, places=6)

    def test_unmet_critical_need_lowers_utility(self):
        sc = make_scenario(people=3, needs=("medical", "accessible"))
        cand = cand_at(14.0)
        met = clean(sc, cand, latent=simulator.Latent(500.0, frozenset({"medical", "accessible"})))
        unmet = clean(sc, cand, latent=simulator.Latent(500.0, frozenset()))
        self.assertLess(unmet.utility_clean, met.utility_clean)
        self.assertGreater(unmet.components["unmet_critical"], 0.0)

    def test_critical_needs_cost_more_than_comfort_needs(self):
        sc_c = make_scenario(people=2, needs=("medical",))
        sc_w = make_scenario(people=2, needs=("water",))
        cand = cand_at(14.0)
        empty = simulator.Latent(500.0, frozenset())
        self.assertLess(clean(sc_c, cand, latent=empty).utility_clean, clean(sc_w, cand, latent=empty).utility_clean)

    def test_longer_trip_is_not_better(self):
        sc = make_scenario()
        cand = cand_at(14.0)
        short = clean(sc, cand, make_route(10.0)).utility_clean
        long = clean(sc, cand, make_route(60.0)).utility_clean
        self.assertLess(long, short)

    def test_comfort_facilities_help_a_little(self):
        sc = make_scenario()
        cand = cand_at(14.0)
        bare = clean(sc, cand, latent=simulator.Latent(500.0, frozenset())).utility_clean
        full = clean(sc, cand, latent=simulator.Latent(500.0, frozenset({"water", "toilet", "power", "kitchen"}))).utility_clean
        self.assertGreater(full, bare)
        self.assertLess(full - bare, 1.0)

    def test_route_through_active_zone_is_worse(self):
        sc = make_scenario(level="awas", current=15.0, nxt=20.0, origin=geo.destination(SUMMIT_LAT, SUMMIT_LNG, 180.0, 6000.0))
        cand = cand_at(25.0, bearing=180.0)
        through = clean(sc, cand, make_route(40.0)).components["route_hazard"]
        detour = clean(sc, cand, make_route(40.0, exposure_factor=0.35)).components["route_hazard"]
        self.assertGreater(through, detour)


class NoiseTests(unittest.TestCase):
    def test_noise_is_seeded_and_not_deterministic_in_features(self):
        sc = make_scenario()
        cand = cand_at(14.0)
        a = simulator.simulate_candidate(sc, cand, make_route(), LATENT, np.random.default_rng(1))
        b = simulator.simulate_candidate(sc, cand, make_route(), LATENT, np.random.default_rng(1))
        c = simulator.simulate_candidate(sc, cand, make_route(), LATENT, np.random.default_rng(2))
        self.assertEqual(a.utility, b.utility)
        self.assertNotEqual(a.utility, c.utility)
        self.assertEqual(a.utility_clean, c.utility_clean)
        self.assertNotEqual(a.utility, a.utility_clean)

    def test_noise_spread_is_bounded(self):
        sc = make_scenario()
        cand = cand_at(14.0)
        draws = [
            simulator.simulate_candidate(sc, cand, make_route(), LATENT, np.random.default_rng(i)).utility
            for i in range(200)
        ]
        self.assertGreater(float(np.std(draws)), 0.05)
        self.assertLess(float(np.std(draws)), 5.0)


class ScenarioLevelTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.ctx = make_context()
        cls.world = simulator.World(cls.ctx, 5)
        cls.scs = scenarios.generate_scenarios(cls.ctx, 40, 5)

    def test_ranking_is_a_permutation_and_sorted(self):
        for sc in self.scs:
            routes = scenarios.scenario_routes(self.ctx, sc)
            out = simulator.simulate_scenario(self.ctx, self.world, sc, routes)
            self.assertEqual(sorted(o.rank for o in out), list(range(1, len(out) + 1)))
            by_rank = sorted(out, key=lambda o: o.rank)
            for a, b in zip(by_rank, by_rank[1:]):
                self.assertGreaterEqual(a.utility, b.utility)
            for o in out:
                self.assertTrue(math.isfinite(o.utility))

    def test_simulation_is_deterministic(self):
        sc = self.scs[0]
        routes = scenarios.scenario_routes(self.ctx, sc)
        a = simulator.simulate_scenario(self.ctx, self.world, sc, routes)
        b = simulator.simulate_scenario(self.ctx, simulator.World(self.ctx, 5), sc, routes)
        self.assertEqual([o.utility for o in a], [o.utility for o in b])

    def test_world_seed_changes_latents(self):
        cand = self.ctx.candidates.iloc[0]
        a = simulator.World(self.ctx, 1).latent(cand)
        b = simulator.World(self.ctx, 2).latent(cand)
        self.assertNotEqual(a.capacity_true, b.capacity_true)

    def test_latent_keeps_recorded_facilities(self):
        cand = make_candidate("k", -7.65, 110.4, facilities=("water", "power"), known=True)
        for seed in range(20):
            lat = simulator.draw_latent(cand, np.random.default_rng(seed))
            self.assertTrue({"water", "power"} <= lat.facilities_true)
            self.assertNotIn("toilet", lat.facilities_true)

    def test_clean_utility_not_equal_to_rule_based_score(self):
        from ranking import rulebased, scenarios as sc_mod

        sc = self.scs[0]
        routes = sc_mod.scenario_routes(self.ctx, sc)
        rows = sc_mod.scenario_feature_rows(self.ctx, sc, routes)
        out = simulator.expected_scenario(self.ctx, self.world, sc, routes)
        rule = [rulebased.evaluate_row(r) for r in rows]
        sim_neg = [-o.utility_clean for o in out]
        self.assertNotEqual([round(x, 3) for x in rule], [round(x, 3) for x in sim_neg])

    def test_every_coefficient_documented(self):
        for name, c in simulator.COEFFICIENTS.items():
            self.assertIn(c.basis, (simulator.SOURCED, simulator.SOURCED_UNVERIFIED, simulator.ASSUMPTION), name)
            self.assertTrue(len(c.note) > 20, name)
        unverified = [n for n, c in simulator.COEFFICIENTS.items() if c.basis == simulator.SOURCED_UNVERIFIED]
        self.assertIn("floor_area_per_person_m2", unverified)
        sourced = [n for n, c in simulator.COEFFICIENTS.items() if c.basis == simulator.SOURCED]
        self.assertIn("alert_radii_km", sourced)
        self.assertLess(len(sourced) + len(unverified), len(simulator.COEFFICIENTS) / 2)

    def test_documented_travel_values_match_code(self):
        self.assertEqual(simulator.coef("detour_exposure_factor"), travel.DETOUR_EXPOSURE_FACTOR)
        speeds = simulator.coef("travel_speeds")
        self.assertEqual(speeds["auto_kmh"], travel.AUTO_SPEED_KMH)
        self.assertEqual(speeds["pedestrian_cap_kmh"], travel.TOBLER_PEDESTRIAN_CAP_KMH)
        for name, (value, basis, note) in travel.APPROXIMATIONS.items():
            self.assertIn(basis, ("assumption", "sourced_unverified", "sourced"), name)
            self.assertTrue(note, name)

    def test_simulator_module_does_not_import_rulebased(self):
        import inspect

        src = inspect.getsource(simulator)
        self.assertNotIn("rulebased", src)


if __name__ == "__main__":
    unittest.main()
