import unittest

from ranking import rulebased as rb
from ranking import scenarios

from .fixtures import make_context
from .test_rulebased import row

CRITICAL = {"accessible", "medical"}


def go_evaluate(f):
    s = f["DurationMin"]
    if not f["AvoidsHazards"]:
        s += 120.0
    if f["Type"] == "assembly_point":
        s += 3.0
    if f["HasHeight"]:
        s -= max(-10.0, min(15.0, f["HeightGainM"] / 10.0))
    if f["People"] > 0:
        if f["Capacity"] <= 0:
            pass
        elif f["Capacity"] >= f["People"]:
            pass
        else:
            s += 30.0 * (1.0 - float(f["Capacity"]) / float(f["People"]))
    if f["MissingCritical"] > 0 or f["MissingOther"] > 0:
        s += f["MissingCritical"] * 25.0 + f["MissingOther"] * 6.0
    if f["HasHeading"]:
        p = 8.0 * min(1.0, max(0.0, (f["HeadingDiffDeg"] - 60.0) / 120.0))
        if p > 0:
            s += p
    return s


def legacy_score(duration, avoids, kind, has_height, gain):
    s = duration
    if not avoids:
        s += 120.0
    if kind == "assembly_point":
        s += 3.0
    if has_height:
        s -= max(-10.0, min(15.0, gain / 10.0))
    return s


class GoParityTests(unittest.TestCase):
    def test_legacy_score_grid(self):
        for kind in ("posko", "shelter", "assembly_point", "safe_point"):
            for avoids in (True, False):
                for gain in (-200.0, -50.0, 0.0, 37.5, 90.0, 400.0):
                    for has in (True, False):
                        r = row(
                            duration_min=12.34,
                            avoids_hazards=1.0 if avoids else 0.0,
                            type_assembly_point=1.0 if kind == "assembly_point" else 0.0,
                            has_height=1.0 if has else 0.0,
                            height_gain_m=gain,
                            capacity=40.0,
                        )
                        self.assertEqual(rb.evaluate_row(r), legacy_score(12.34, avoids, kind, has, gain))

    def test_capacity_cases(self):
        cases = [
            (50, 0, 0.0),
            (100, 100, 0.0),
            (800, 100, 0.0),
            (99, 100, 30 * (1 - 99.0 / 100)),
            (50, 100, 15.0),
            (1, 500, 30 * (1 - 1.0 / 500)),
            (0, 10, 0.0),
            (0, 0, 0.0),
        ]
        for capacity, people, penalty in cases:
            got = rb.evaluate_row(row(capacity=float(capacity), people=float(people)))
            self.assertAlmostEqual(got, 10 + penalty, places=9)

    def test_needs_cases(self):
        cases = [(0, 0, 0.0), (1, 0, 25.0), (0, 1, 6.0), (1, 2, 37.0), (2, 4, 74.0)]
        for critical, other, penalty in cases:
            got = rb.evaluate_row(row(missing_critical=float(critical), missing_other=float(other)))
            self.assertAlmostEqual(got, 10 + penalty, places=9)

    def test_heading_cases(self):
        cases = [
            (0.0, 0.0, False),
            (30.0, 0.0, False),
            (60.0, 0.0, False),
            (60.5, 8 * 0.5 / 120, False),
            (90.0, 2.0, False),
            (120.0, 4.0, False),
            (120.01, 8 * 60.01 / 120, True),
            (150.0, 6.0, True),
            (180.0, 8.0, True),
        ]
        for diff, penalty, behind in cases:
            r = row(has_heading=1.0, heading_diff_deg=diff)
            self.assertAlmostEqual(rb.evaluate_row(r), 10 + penalty, places=9)
            self.assertEqual(rb.behind_heading(r), behind)
        self.assertEqual(rb.evaluate_row(row(has_heading=0.0, heading_diff_deg=180.0)), 10.0)
        self.assertFalse(rb.behind_heading(row(has_heading=0.0, heading_diff_deg=180.0)))

    def test_every_penalty_stacks(self):
        r = row(
            duration_min=10.0,
            avoids_hazards=0.0,
            type_assembly_point=1.0,
            capacity=50.0,
            people=100.0,
            missing_critical=1.0,
            missing_other=1.0,
            has_heading=1.0,
            heading_diff_deg=180.0,
        )
        self.assertAlmostEqual(rb.evaluate_row(r), 10 + 120 + 3 + 15 + 25 + 6 + 8, places=9)

    def test_ranks_before_cases(self):
        def posko(avoids, score):
            return row(type_posko=1.0, avoids_hazards=1.0 if avoids else 0.0, duration_min=score)

        def other(avoids, score):
            return row(type_posko=0.0, avoids_hazards=1.0 if avoids else 0.0, duration_min=score)

        cases = [
            (other(True, 90), posko(False, 5), True),
            (posko(False, 5), other(True, 90), False),
            (posko(True, 60), other(True, 5), True),
            (other(True, 5), posko(True, 60), False),
            (other(True, 5), other(True, 9), True),
            (posko(True, 7), posko(True, 7), False),
        ]
        for a, b, expected in cases:
            self.assertEqual(rb.prefers(a, b) == -1, expected)

    def test_equal_candidates_keep_input_order(self):
        rows = [posko_row(7.0), posko_row(7.0), posko_row(7.0)]
        self.assertEqual(rb.rank_rows(rows), [1, 2, 3])

    def test_generated_rows_match_go_struct_evaluation(self):
        ctx = make_context()
        scs = scenarios.generate_scenarios(ctx, 25, 5)
        checked = 0
        for sc in scs:
            for r in scenarios.scenario_feature_rows(ctx, sc):
                f = {
                    "DurationMin": r["duration_min"],
                    "AvoidsHazards": bool(r["avoids_hazards"]),
                    "Type": "posko" if r["type_posko"] else ("shelter" if r["type_shelter"] else "assembly_point"),
                    "HasHeight": bool(r["has_height"]),
                    "HeightGainM": r["height_gain_m"],
                    "Capacity": int(r["capacity"]),
                    "People": int(r["people"]),
                    "MissingCritical": int(r["missing_critical"]),
                    "MissingOther": int(r["missing_other"]),
                    "HasHeading": bool(r["has_heading"]),
                    "HeadingDiffDeg": r["heading_diff_deg"],
                }
                self.assertAlmostEqual(rb.evaluate_row(r), go_evaluate(f), places=9)
                checked += 1
        self.assertGreater(checked, 100)


def posko_row(duration):
    return row(type_posko=1.0, duration_min=duration)


if __name__ == "__main__":
    unittest.main()
