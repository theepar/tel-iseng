import re
from pathlib import Path

import numpy as np
import pandas as pd

from . import data, expert_labels, hazard, scenarios
from .features import FEATURE_NAMES

DEFAULT_EXPERT_FILE = data.PACKAGE_ROOT / "expert" / "pairs.csv"
ID_PATTERN = re.compile(r"^s(\d+)-(\d+)$")


def load_expert(path=None, template=None):
    path = Path(path) if path else DEFAULT_EXPERT_FILE
    if not path.exists():
        return expert_labels.ExpertLabels()
    template = Path(template) if template else DEFAULT_EXPERT_FILE
    return expert_labels.load_filled(path, template if template.exists() else None)


def expert_feature_rows(ctx, prefs):
    radii, _ = hazard.load_radii()
    cache = {}
    out = []
    for p in prefs:
        if p["equal"]:
            continue
        m = ID_PATTERN.match(p["scenario_id"])
        if not m:
            continue
        seed, index = int(m.group(1)), int(m.group(2))
        key = (seed, index)
        if key not in cache:
            sc = scenarios.generate_scenario(ctx, seed, index, radii)
            rows = scenarios.scenario_feature_rows(ctx, sc)
            cache[key] = {r["cand_id"]: r for r in rows}
        rows = cache[key]
        if p["winner"] not in rows or p["loser"] not in rows:
            continue
        out.append((rows[p["winner"]], rows[p["loser"]], p["weight"], p["pair_id"], p["scenario_id"]))
    return out


def expert_matrices(rows, names):
    if not rows:
        return np.zeros((0, len(names))), np.zeros((0, len(names))), np.zeros(0)
    win = np.array([[float(w[n]) for n in names] for w, _, _, _, _ in rows], dtype=float)
    lose = np.array([[float(l[n]) for n in names] for _, l, _, _, _ in rows], dtype=float)
    weights = np.array([wt for _, _, wt, _, _ in rows], dtype=float)
    return win, lose, weights


def expert_frame(rows):
    records = []
    for w, l, wt, pid, sid in rows:
        for rank_label, row in ((1, w), (0, l)):
            rec = {n: row[n] for n in FEATURE_NAMES}
            rec["pair_id"] = pid
            rec["scenario_id"] = sid
            rec["label"] = rank_label
            rec["weight"] = wt
            records.append(rec)
    return pd.DataFrame(records)
