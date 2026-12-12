import json
from pathlib import Path

import pandas as pd

from . import build, hazard, scenarios, simulator, split as splitmod
from .features import FEATURE_NAMES

GEN_SEED = 77
TRAIN_WORLDS = (1, 2, 3, 4)
TEST_WORLD = 99
N_SCENARIOS = 10000
DATASET_NAME = "train_dataset.csv.gz"
SPLIT_NAME = "split.json"
META_COLUMNS = [
    "split",
    "cluster",
    "world",
    "hazard_state",
    "origin_lat",
    "origin_lng",
    "cand_lat",
    "cand_lng",
    "inside_zone",
    "inside_next",
    "n_cands",
]


def plan(ctx, n=N_SCENARIOS, seed=GEN_SEED, n_clusters=splitmod.N_CLUSTERS, buffer_km=splitmod.BUFFER_KM):
    radii, _ = hazard.load_radii()
    scs = scenarios.generate_scenarios(ctx, n, seed, radii)
    states = [splitmod.hazard_state(s.alert.level, s.alert.current_km) for s in scs]
    sp = splitmod.make_split(
        [s.origin_lat for s in scs], [s.origin_lng for s in scs], states, n_clusters=n_clusters, buffer_km=buffer_km
    )
    return scs, sp


def build_frame(ctx, scs, sp, train_worlds=TRAIN_WORLDS, test_world=TEST_WORLD):
    worlds = {w: simulator.World(ctx, w) for w in tuple(train_worlds) + (test_world,)}
    cands = ctx.candidates.set_index("cand_id", drop=False)
    is_test = set(sp.test_idx.tolist())
    keep = sorted(set(sp.train_idx.tolist()) | is_test)
    rows = []
    for i in keep:
        sc = scs[i]
        test = i in is_test
        world = worlds[test_world] if test else worlds[train_worlds[i % len(train_worlds)]]
        frame_rows = build.scenario_frame(ctx, world, sc)
        for row in frame_rows:
            c = cands.loc[row["cand_id"]]
            lat, lng = float(c["lat"]), float(c["lng"])
            row["split"] = "test" if test else "train"
            row["cluster"] = int(sp.clusters[i])
            row["world"] = int(test_world if test else train_worlds[i % len(train_worlds)])
            row["hazard_state"] = str(sp.states[i])
            row["origin_lat"] = sc.origin_lat
            row["origin_lng"] = sc.origin_lng
            row["cand_lat"] = lat
            row["cand_lng"] = lng
            row["inside_zone"] = 1.0 if hazard.margin_km(sc.alert, lat, lng, "current") < 0 else 0.0
            row["inside_next"] = 1.0 if hazard.margin_km(sc.alert, lat, lng, "next") < 0 else 0.0
            row["n_cands"] = len(frame_rows)
            rows.append(row)
    front = ["scenario_id", "cand_id"] + META_COLUMNS
    rest = [c for c in rows[0].keys() if c not in front]
    return pd.DataFrame(rows)[front + rest]


def save_frame(df, path):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    df.to_csv(path, index=False, compression={"method": "gzip", "mtime": 0})


def load_frame(path):
    return pd.read_csv(path)


def split_report(sp):
    out = dict(sp.summary)
    out["test_clusters"] = [int(c) for c in sp.test_clusters]
    return out


def write_split(sp, path):
    with open(path, "w", encoding="utf-8") as handle:
        json.dump(split_report(sp), handle, indent=1)


def sanity(df):
    missing = [n for n in FEATURE_NAMES if n not in df.columns]
    if missing:
        raise ValueError("dataset lacks features: %s" % missing)
    return True


def split_views(df):
    tr = df[df["split"] == "train"].reset_index(drop=True)
    te = df[df["split"] == "test"].reset_index(drop=True)
    return tr, te
