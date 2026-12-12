import hashlib
import json
import time
from pathlib import Path
from types import SimpleNamespace

import numpy as np

from . import dataset, expert_train, metrics, models
from . import data as datamod
from .features import CORE_FEATURE_NAMES, FEATURES, FEATURE_NAMES

ARTIFACT_DIR = datamod.DEFAULT_DATA_DIR / "artifacts"
MODEL_DIR = datamod.PACKAGE_ROOT / "model"
TRAINING_REPORT = "training.json"
MIN_GAP = 0.2
EXPERT_SHARE = 0.10
MODEL_SEED = 2024
CV_FOLDS = 3
LINEAR_C_GRID = (1e-4, 1e-3, 1e-2, 1e-1, 1.0, 10.0, 100.0)
LGBM_LEAVES_GRID = (3, 7, 15)
LGBM_TREES_GRID = (200, 500, 1000, 1500)
HELD_OUT_STATE = "awas_15"
MODEL_KINDS = ("linear", "lgbm")


def feature_sets():
    static = [f.name for f in FEATURES if f.group == "core" or "alert_feed" not in f.requires]
    return {
        "core": list(CORE_FEATURE_NAMES),
        "static": static,
        "alert": list(FEATURE_NAMES),
    }


SET_NOTES = {
    "core": "24 core features, only what the backend has at inference today",
    "static": "core plus 7 static extras (summit distance, KRB zone, elevation, slope, capacity flag) that a region pack can store, no live feed",
    "alert": "all 39 features, needs a live Merapi alert level feed the backend does not have",
}


def prep(df):
    starts, ends = metrics.group_bounds(df["scenario_id"].to_numpy())
    return SimpleNamespace(
        df=df,
        starts=starts,
        ends=ends,
        sizes=ends - starts,
        util=df["sim_utility"].to_numpy(dtype=float),
        clean=df["sim_utility_clean"].to_numpy(dtype=float),
        rank=df["sim_rank"].to_numpy(dtype=int),
        inside=df["inside_zone"].to_numpy(dtype=float),
        clusters=df["cluster"].to_numpy()[starts],
    )


def subset(p, scenario_mask):
    rows = np.repeat(np.asarray(scenario_mask, dtype=bool), p.sizes)
    return prep(p.df[rows].reset_index(drop=True))


def fold_masks(p, folds=CV_FOLDS, seed=MODEL_SEED):
    clusters = sorted(set(p.clusters.tolist()))
    rng = np.random.default_rng(seed)
    perm = rng.permutation(len(clusters))
    fold_of = {clusters[i]: k % folds for k, i in enumerate(perm)}
    scenario_fold = np.array([fold_of[c] for c in p.clusters])
    return [(scenario_fold != f, scenario_fold == f) for f in range(folds)]


def ndcg_from_scores(p, scores):
    orders = metrics.group_orders((-np.asarray(scores),), p.starts, p.ends)
    res = metrics.scenario_metrics(p.clean, p.inside, orders, p.starts, p.ends)
    return float(res["ndcg3"].mean()), float(res["top1"].mean())


def expert_arrays(rows, names, impute):
    win, lose, weights = expert_train.expert_matrices(rows, names)
    if len(win):
        for j, v in enumerate(impute):
            for arr in (win, lose):
                mask = np.isnan(arr[:, j])
                arr[mask, j] = v
    return win, lose, weights


def fit_linear_on(p, names, c, expert_rows=None):
    impute = models.column_medians(p.df, names)
    x = models.feature_matrix(p.df, names, impute)
    diffs = weights = None
    share = 0.0
    if expert_rows:
        win, lose, weights = expert_arrays(expert_rows, names, impute)
        diffs = win - lose
        share = EXPERT_SHARE
    return models.fit_linear(x, p.util, p.starts, p.ends, names, c, MIN_GAP, MODEL_SEED, impute, diffs, weights, share)


def fit_lgbm_on(p, names, leaves, trees, expert_rows=None):
    x = p.df[list(names)].to_numpy(dtype=float)
    labels = models.relevance_labels(p.rank, p.sizes)
    sizes = list(p.sizes)
    weights = None
    if expert_rows:
        win, lose, ew = expert_train.expert_matrices(expert_rows, names)
        n_groups = len(sizes)
        factor = EXPERT_SHARE / (1.0 - EXPERT_SHARE) * n_groups / ew.sum()
        stacked = np.empty((2 * len(win), x.shape[1]))
        stacked[0::2] = win
        stacked[1::2] = lose
        x = np.vstack([x, stacked])
        labels = np.concatenate([labels, np.tile([1, 0], len(win))])
        sizes = sizes + [2] * len(win)
        weights = np.concatenate([np.ones(len(p.df)), np.repeat(ew * factor, 2)])
    params = models.lgbm_params(leaves, trees, MODEL_SEED)
    booster = models.fit_lgbm(x, labels, sizes, params, weights)
    return models.LgbmModel(list(names), booster.booster_, params)


def tune_linear(p, names):
    folds = fold_masks(p)
    results = {}
    for c in LINEAR_C_GRID:
        nd, t1 = [], []
        for train_mask, val_mask in folds:
            m = fit_linear_on(subset(p, train_mask), names, c)
            val = subset(p, val_mask)
            a, b = ndcg_from_scores(val, m.score_frame(val.df))
            nd.append(a)
            t1.append(b)
        results[c] = {"ndcg3": float(np.mean(nd)), "top1": float(np.mean(t1))}
    best = max(results, key=lambda c: (results[c]["ndcg3"], -c))
    return best, {str(k): v for k, v in results.items()}


def tune_lgbm(p, names):
    folds = fold_masks(p)
    max_trees = max(LGBM_TREES_GRID)
    acc = {}
    for leaves in LGBM_LEAVES_GRID:
        for train_mask, val_mask in folds:
            tr = subset(p, train_mask)
            val = subset(p, val_mask)
            m = fit_lgbm_on(tr, names, leaves, max_trees)
            x = val.df[list(names)].to_numpy(dtype=float)
            for trees in LGBM_TREES_GRID:
                scores = m.booster.predict(x, num_iteration=trees)
                a, b = ndcg_from_scores(val, scores)
                acc.setdefault((leaves, trees), []).append((a, b))
    results = {"%d_%d" % k: {"ndcg3": float(np.mean([a for a, _ in v])), "top1": float(np.mean([b for _, b in v]))} for k, v in acc.items()}
    best = max(acc, key=lambda k: (np.mean([a for a, _ in acc[k]]), -k[1], -k[0]))
    return best, results


def artifact_path(kind, set_name, tag=""):
    ext = "json" if kind == "linear" else "txt"
    return ARTIFACT_DIR / ("%s_%s%s.%s" % (kind, set_name, tag, ext))


def save_model(kind, model, path):
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    if kind == "linear":
        models.save_linear(model, path)
    else:
        models.save_lgbm(model, path)


def load_model(kind, set_name, tag=""):
    path = artifact_path(kind, set_name, tag)
    return models.load_linear(path) if kind == "linear" else models.load_lgbm(path)


def file_sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


CODE_MODULES = (
    "constants",
    "geo",
    "dem",
    "data",
    "hazard",
    "travel",
    "features",
    "scenarios",
    "simulator",
    "rulebased",
    "build",
    "split",
    "dataset",
    "models",
    "train",
)


def code_digest():
    root = datamod.PACKAGE_ROOT / "ranking"
    h = hashlib.sha256()
    for name in CODE_MODULES:
        path = root / (name + ".py")
        h.update(name.encode())
        h.update(path.read_bytes())
    return h.hexdigest()


def input_hashes(frame_digest, expert_path):
    facts = datamod.PACKAGE_ROOT / "backtest" / "merapi_facts.json"
    snapshot = datamod.DEFAULT_DATA_DIR / datamod.SNAPSHOT_NAME
    out = {"train_table_csv": frame_digest, "package_code": code_digest()}
    for key, path in (("dataset_snapshot_db", snapshot), ("merapi_facts_json", facts), ("expert_pairs_csv", Path(expert_path))):
        out[key] = file_sha256(path) if path.exists() else None
    return out


def run_train(n_scenarios=dataset.N_SCENARIOS, reuse=False, log=print):
    started = time.time()
    ctx = datamod.load_context()
    scs, sp = dataset.plan(ctx, n_scenarios)
    frame_path = datamod.DEFAULT_DATA_DIR / dataset.DATASET_NAME
    if reuse and frame_path.exists():
        df = dataset.load_frame(frame_path)
    else:
        df = dataset.build_frame(ctx, scs, sp)
        dataset.save_frame(df, frame_path)
    dataset.sanity(df)
    digest = file_sha256(frame_path)
    ARTIFACT_DIR.mkdir(parents=True, exist_ok=True)
    dataset.write_split(sp, ARTIFACT_DIR / dataset.SPLIT_NAME)
    train_df, test_df = dataset.split_views(df)
    p = prep(train_df)
    log("rows train %d test %d, scenarios train %d test %d" % (len(train_df), len(test_df), len(p.starts), len(prep(test_df).starts)))
    expert = expert_train.load_expert()
    prefs = expert.preferences() if expert.valid else []
    expert_rows = expert_train.expert_feature_rows(ctx, prefs) if prefs else []
    n_expert = len(expert_rows)
    log("expert pairs usable: %d (filled rows %d)" % (n_expert, expert.n_filled))
    sets = feature_sets()
    report = {"cv": {}, "chosen": {}}
    for set_name, names in sets.items():
        c, lin_cv = tune_linear(p, names)
        (leaves, trees), gb_cv = tune_lgbm(p, names)
        report["cv"][set_name] = {"linear": lin_cv, "lgbm": gb_cv}
        report["chosen"][set_name] = {"linear_c": c, "lgbm_leaves": leaves, "lgbm_trees": trees}
        log("%s: linear C=%g, lgbm leaves=%d trees=%d" % (set_name, c, leaves, trees))
        lin = fit_linear_on(p, names, c, expert_rows)
        save_model("linear", lin, artifact_path("linear", set_name))
        gb = fit_lgbm_on(p, names, leaves, trees, expert_rows)
        save_model("lgbm", gb, artifact_path("lgbm", set_name))
        held = ~(p.df.groupby("scenario_id", sort=False)["hazard_state"].first().to_numpy() == HELD_OUT_STATE)
        sub = subset(p, held)
        save_model("linear", fit_linear_on(sub, names, c, expert_rows), artifact_path("linear", set_name, "_no_" + HELD_OUT_STATE))
        save_model("lgbm", fit_lgbm_on(sub, names, leaves, trees, expert_rows), artifact_path("lgbm", set_name, "_no_" + HELD_OUT_STATE))
    report["label_source"] = label_source(n_expert)
    report["expert"] = {"filled_rows": int(expert.n_filled), "usable_pairs": int(n_expert), "blank_rows": int(expert.n_blank), "raters": expert.raters(), "errors": list(expert.errors)[:5]}
    report["config"] = {
        "n_scenarios_generated": int(n_scenarios),
        "gen_seed": dataset.GEN_SEED,
        "train_worlds": list(dataset.TRAIN_WORLDS),
        "test_world": dataset.TEST_WORLD,
        "min_pair_gap": MIN_GAP,
        "expert_share": EXPERT_SHARE,
        "model_seed": MODEL_SEED,
        "cv_folds": CV_FOLDS,
        "held_out_state": HELD_OUT_STATE,
        "train_rows": int(len(train_df)),
        "test_rows": int(len(test_df)),
        "train_scenarios": int(len(p.starts)),
        "test_scenarios": int(len(prep(test_df).starts)),
    }
    report["split"] = dataset.split_report(sp)
    report["feature_sets"] = {k: {"n_features": len(v), "note": SET_NOTES[k], "names": v} for k, v in sets.items()}
    report["input_sha256"] = input_hashes(digest, expert_train.DEFAULT_EXPERT_FILE)
    report["train_seconds"] = round(time.time() - started, 1)
    MODEL_DIR.mkdir(parents=True, exist_ok=True)
    with open(MODEL_DIR / TRAINING_REPORT, "w", encoding="utf-8") as handle:
        json.dump(report, handle, indent=1)
    return report


def label_source(n_expert):
    return "simulated exposure score; expert pairs: %d" % int(n_expert)
