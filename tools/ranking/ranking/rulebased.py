from .constants import (
    HEADING_BEHIND_DIFF_DEG,
    HEADING_FREE_DIFF_DEG,
    HEADING_MAX_PENALTY_MIN,
    HEADING_RAMP_DEG,
)

HAZARD_PENALTY_MIN = 120.0
ASSEMBLY_PENALTY_MIN = 3.0
MAX_HEIGHT_BONUS_MIN = 15.0
MAX_HEIGHT_MALUS_MIN = 10.0
CAPACITY_SHORTFALL_MAX_MIN = 30.0
MISSING_CRITICAL_PENALTY_MIN = 25.0
MISSING_NEED_PENALTY_MIN = 6.0


def evaluate_row(row):
    s = float(row["duration_min"])
    if not row["avoids_hazards"]:
        s += HAZARD_PENALTY_MIN
    if row["type_assembly_point"]:
        s += ASSEMBLY_PENALTY_MIN
    if row["has_height"]:
        s -= max(-MAX_HEIGHT_MALUS_MIN, min(MAX_HEIGHT_BONUS_MIN, float(row["height_gain_m"]) / 10.0))
    people = float(row["people"])
    capacity = float(row["capacity"])
    if people > 0 and capacity > 0 and capacity < people:
        s += CAPACITY_SHORTFALL_MAX_MIN * (1.0 - capacity / people)
    s += float(row["missing_critical"]) * MISSING_CRITICAL_PENALTY_MIN + float(row["missing_other"]) * MISSING_NEED_PENALTY_MIN
    if row["has_heading"]:
        ramp = min(1.0, max(0.0, (float(row["heading_diff_deg"]) - HEADING_FREE_DIFF_DEG) / HEADING_RAMP_DEG))
        s += HEADING_MAX_PENALTY_MIN * ramp
    return s


def behind_heading(row):
    return bool(row["has_heading"]) and float(row["heading_diff_deg"]) > HEADING_BEHIND_DIFF_DEG


def rank_key(row):
    return (0 if row["avoids_hazards"] else 1, 0 if row["type_posko"] else 1, evaluate_row(row))


def rank_rows(rows):
    order = sorted(range(len(rows)), key=lambda i: (rank_key(rows[i]), i))
    ranks = [0] * len(rows)
    for rank, i in enumerate(order, start=1):
        ranks[i] = rank
    return ranks


def prefers(row_a, row_b):
    ka, kb = rank_key(row_a), rank_key(row_b)
    if ka == kb:
        return 0
    return -1 if ka < kb else 1
