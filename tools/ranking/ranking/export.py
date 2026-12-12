import json
import math
from pathlib import Path

import numpy as np

from . import dataset, expert_train, features, models, train
from . import data as datamod

FORMAT_VERSION = 1
GOLDEN_CASES = 20
GOLDEN_SEED = 31
TOLERANCE = 1e-9
SET_FILES = {"core": ("ranker.json", "golden.json"), "static": ("ranker_static.json", "golden_static.json"), "alert": ("ranker_alert.json", "golden_alert.json")}
ARITHMETIC = (
    "for each feature i in order: v = x[i], or impute[i] when x[i] is missing; z = (v - mean[i]) / scale[i]; "
    "score = bias + sum(weights[i] * z). Higher score is better. "
    "Equivalent folded form: score = folded.intercept + sum(folded.coefficients[i] * v). "
    "The model is trained on pair differences, so bias is 0 and only score differences inside one request mean anything."
)
FIXED_ORDER_NOTE = (
    "Meant to replace only the score inside Evaluate. The fixed order stays: routes that avoid hazards first, then posko, then the score. "
    "No posko existed in the training data, so type_posko has weight 0."
)
TREE_TRAVERSAL = (
    "score = sum over trees of the leaf value reached by this walk. At a node read v = x[f]. "
    "If v is missing and mt is not 'NaN', set v = 0. "
    "If (mt == 'NaN' and v is missing) or (mt == 'Zero' and |v| <= 1e-35) go left when dl is true, else right. "
    "Otherwise go left when v <= t, else right. A node with key 'leaf' ends the walk. Higher score is better. No sigmoid."
)


def _clean(value):
    if value is None:
        return None
    if isinstance(value, float) and math.isnan(value):
        return None
    return float(value)


def load_training_report():
    with open(train.MODEL_DIR / train.TRAINING_REPORT, encoding="utf-8") as handle:
        return json.load(handle)


def load_metrics():
    path = train.MODEL_DIR / "metrics.json"
    if not path.exists():
        return None
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


def headline(metrics_doc, name):
    if metrics_doc is None:
        return None
    row = metrics_doc["overall"].get(name)
    if row is None:
        return None
    return {k: {"mean": row[k]["mean"], "lo": row[k]["lo"], "hi": row[k]["hi"]} for k in row}


def linear_document(model, set_name, report, metrics_doc):
    expected_order = [f.name for f in features.FEATURES if f.name in set(model.names)]
    if list(model.names) != expected_order:
        raise ValueError("feature order differs from features.FEATURES")
    spec = [f for f in features.FEATURES if f.name in set(model.names)]
    coef, intercept = model.folded()
    n_expert = int(report["expert"]["usable_pairs"])
    return {
        "format_version": FORMAT_VERSION,
        "version": "%s-%s" % (features_version(), set_name),
        "model_type": "linear pairwise logistic ranker",
        "feature_set": set_name,
        "feature_set_note": train.SET_NOTES[set_name],
        "feature_names": list(model.names),
        "feature_requires": {f.name: list(f.requires) for f in spec if f.group == features.EXTRA},
        "mean": [float(v) for v in model.mean],
        "scale": [float(v) for v in model.scale],
        "weights": [float(v) for v in model.weights],
        "bias": float(model.bias),
        "impute": [float(v) for v in model.impute],
        "folded": {"coefficients": [float(v) for v in coef], "intercept": float(intercept)},
        "direction": "higher_is_better",
        "arithmetic": ARITHMETIC,
        "fixed_order_note": FIXED_ORDER_NOTE,
        "label_source": train.label_source(n_expert),
        "training": {
            "l2_c": float(model.c),
            "pair_min_gap": train.MIN_GAP,
            "expert_share": train.EXPERT_SHARE if n_expert else 0.0,
            "expert_pairs_used": n_expert,
            "config": report["config"],
            "split": {k: report["split"][k] for k in ("n_scenarios", "n_clusters", "n_test_clusters", "n_train", "n_test", "n_dropped_by_buffer", "buffer_km")},
            "held_out_test_metrics_vs_simulator": headline(metrics_doc, "linear_%s" % set_name),
            "held_out_test_metrics_rule_based": headline(metrics_doc, "rule"),
            "simulated": True,
            "warning": "Labels are simulated. Metrics measure agreement with an unvalidated simulator, not with real evacuee outcomes.",
        },
        "input_sha256": report["input_sha256"],
    }


def export_linear(set_name, report, metrics_doc, out_dir):
    model = models.load_linear(train.artifact_path("linear", set_name))
    doc = linear_document(model, set_name, report, metrics_doc)
    path = Path(out_dir) / SET_FILES[set_name][0]
    with open(path, "w", encoding="utf-8") as handle:
        json.dump(doc, handle, indent=1)
    return model, path


def apply_document(doc, values):
    total = float(doc["bias"])
    for i, v in enumerate(values):
        if v is None or (isinstance(v, float) and math.isnan(v)):
            v = doc["impute"][i]
        total += float(doc["weights"][i]) * ((float(v) - float(doc["mean"][i])) / float(doc["scale"][i]))
    return total


def apply_folded(doc, values):
    total = float(doc["folded"]["intercept"])
    for i, v in enumerate(values):
        if v is None or (isinstance(v, float) and math.isnan(v)):
            v = doc["impute"][i]
        total += float(doc["folded"]["coefficients"][i]) * float(v)
    return total


def features_version():
    from . import __version__

    return __version__


def golden_cases(model, test_df, seed=GOLDEN_SEED, n=GOLDEN_CASES):
    rng = np.random.default_rng(seed)
    names = list(model.names)
    x = models.feature_matrix(test_df, names, None)
    pick = rng.choice(len(x), size=n - 4, replace=False)
    cases = []
    for k, i in enumerate(sorted(pick)):
        cases.append(("test row %s / %s" % (test_df["scenario_id"].iloc[i], test_df["cand_id"].iloc[i]), [_clean(v) for v in x[i]]))
    cases.append(("all zeros", [0.0] * len(names)))
    cases.append(("training mean", [float(v) for v in model.mean]))
    big = []
    for name, m, s in zip(names, model.mean, model.scale):
        big.append(float(m + 3.0 * s))
    cases.append(("mean plus three scale", big))
    missing = [float(v) for v in model.mean]
    for target in ("shelter_elevation_m", "shelter_slope_deg", "height_gain_m"):
        if target in names:
            missing[names.index(target)] = None
    cases.append(("missing values use impute", missing))
    return cases


def write_golden(set_name, model, test_df, out_dir):
    cases = golden_cases(model, test_df)
    out = []
    scores = []
    for k, (label, values) in enumerate(cases, start=1):
        plain = model.score_plain(values)
        filled = [model.impute[i] if v is None else v for i, v in enumerate(values)]
        vec = float(model.score_matrix(np.array([filled], dtype=float))[0])
        if abs(plain - vec) > TOLERANCE:
            raise ValueError("plain and numpy scores differ for %s: %r vs %r" % (label, plain, vec))
        folded_coef, folded_intercept = model.folded()
        folded = folded_intercept + sum(float(c) * float(v) for c, v in zip(folded_coef, filled))
        if abs(plain - folded) > TOLERANCE:
            raise ValueError("folded score differs for %s: %r vs %r" % (label, plain, folded))
        scores.append(plain)
        out.append({"id": "g%02d" % k, "source": label, "values": values, "expected_score": plain})
    order = sorted(range(len(scores)), key=lambda i: (-scores[i], i))
    doc = {
        "format_version": FORMAT_VERSION,
        "feature_set": set_name,
        "feature_names": list(model.names),
        "tolerance": TOLERANCE,
        "null_means_missing": "replace null with impute[i] from the ranker file before scoring",
        "expected_order_best_first": order,
        "cases": out,
    }
    path = Path(out_dir) / SET_FILES[set_name][1]
    with open(path, "w", encoding="utf-8") as handle:
        json.dump(doc, handle, indent=1)
    return path


def export_trees(set_name, report, test_df, out_dir):
    model = models.load_lgbm(train.artifact_path("lgbm", set_name))
    trees = models.tree_dump(model.booster)
    names = list(model.names)
    doc = {
        "format_version": FORMAT_VERSION,
        "version": "%s-%s-trees" % (features_version(), set_name),
        "model_type": "lightgbm lambdarank trees",
        "feature_set": set_name,
        "feature_names": names,
        "n_trees": len(trees),
        "direction": "higher_is_better",
        "traversal": TREE_TRAVERSAL,
        "label_source": train.label_source(int(report["expert"]["usable_pairs"])),
        "input_sha256": report["input_sha256"],
        "trees": trees,
    }
    path = Path(out_dir) / ("ranker_trees_%s.json" % set_name)
    with open(path, "w", encoding="utf-8") as handle:
        json.dump(doc, handle)
    rng = np.random.default_rng(GOLDEN_SEED)
    x = test_df[names].to_numpy(dtype=float)
    pick = sorted(rng.choice(len(x), size=GOLDEN_CASES, replace=False))
    cases = []
    for k, i in enumerate(pick, start=1):
        values = [_clean(v) for v in x[i]]
        plain = models.tree_score(trees, [float("nan") if v is None else v for v in values])
        cases.append({"id": "t%02d" % k, "values": values, "expected_score": plain})
    gold = {"format_version": FORMAT_VERSION, "feature_set": set_name, "feature_names": names, "tolerance": TOLERANCE, "cases": cases}
    gpath = Path(out_dir) / ("golden_trees_%s.json" % set_name)
    with open(gpath, "w", encoding="utf-8") as handle:
        json.dump(gold, handle, indent=1)
    return path, gpath


def run_export(out_dir=None, log=print):
    out_dir = Path(out_dir) if out_dir else train.MODEL_DIR
    out_dir.mkdir(parents=True, exist_ok=True)
    report = load_training_report()
    metrics_doc = load_metrics()
    frame = dataset.load_frame(datamod.DEFAULT_DATA_DIR / dataset.DATASET_NAME)
    digest = train.file_sha256(datamod.DEFAULT_DATA_DIR / dataset.DATASET_NAME)
    if digest != report["input_sha256"]["train_table_csv"]:
        raise ValueError("train table on disk differs from the one the models were trained on, run train again")
    report["input_sha256"] = train.input_hashes(digest, expert_train.DEFAULT_EXPERT_FILE)
    _, test_df = dataset.split_views(frame)
    written = []
    for set_name in train.feature_sets():
        model, path = export_linear(set_name, report, metrics_doc, out_dir)
        written.append(str(path))
        written.append(str(write_golden(set_name, model, test_df, out_dir)))
        wins = bool(metrics_doc and metrics_doc["lgbm_clearly_wins"].get(set_name))
        if wins:
            p1, p2 = export_trees(set_name, report, test_df, out_dir)
            written.extend([str(p1), str(p2)])
        log("%s: linear exported, lgbm clearly wins: %s" % (set_name, wins))
    return written
