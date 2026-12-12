import json
import math
from dataclasses import dataclass

import lightgbm as lgb
import numpy as np
from sklearn.linear_model import LogisticRegression

LABEL_GAIN = list(range(32))
_TRIU = {}


def feature_matrix(df, names, impute=None):
    x = df[list(names)].to_numpy(dtype=float, copy=True)
    if impute is not None:
        for j, value in enumerate(impute):
            if value is not None:
                mask = np.isnan(x[:, j])
                if mask.any():
                    x[mask, j] = value
    return x


def column_medians(df, names):
    out = []
    for name in names:
        col = df[name].to_numpy(dtype=float)
        col = col[~np.isnan(col)]
        out.append(float(np.median(col)) if len(col) else 0.0)
    return out


def _pair_indices(n):
    if n not in _TRIU:
        _TRIU[n] = np.triu_indices(n, k=1)
    return _TRIU[n]


def better_worse_pairs(util, starts, ends, min_gap):
    a_list, b_list = [], []
    for s, e in zip(starts, ends):
        i, j = _pair_indices(e - s)
        gap = util[s + i] - util[s + j]
        keep = np.abs(gap) >= min_gap
        better = np.where(gap > 0, s + i, s + j)[keep]
        worse = np.where(gap > 0, s + j, s + i)[keep]
        a_list.append(better)
        b_list.append(worse)
    if not a_list:
        return np.zeros(0, dtype=int), np.zeros(0, dtype=int)
    return np.concatenate(a_list), np.concatenate(b_list)


@dataclass
class LinearModel:
    names: list
    mean: np.ndarray
    scale: np.ndarray
    weights: np.ndarray
    bias: float
    impute: list
    c: float

    def standardise(self, x):
        return (x - self.mean) / self.scale

    def score_matrix(self, x):
        return self.standardise(np.asarray(x, dtype=float)) @ self.weights + self.bias

    def score_frame(self, df):
        return self.score_matrix(feature_matrix(df, self.names, self.impute))

    def score_plain(self, values):
        total = self.bias
        for i, v in enumerate(values):
            if v is None or (isinstance(v, float) and math.isnan(v)):
                v = self.impute[i]
            total += float(self.weights[i]) * ((float(v) - float(self.mean[i])) / float(self.scale[i]))
        return total

    def folded(self):
        coef = self.weights / self.scale
        intercept = float(self.bias - np.sum(self.weights * self.mean / self.scale))
        return coef, intercept


def fit_linear(x, util, starts, ends, names, c, min_gap, seed, impute, extra_diffs=None, extra_weights=None, expert_share=0.0):
    mean = x.mean(axis=0)
    scale = x.std(axis=0)
    scale = np.where(scale > 1e-12, scale, 1.0)
    z = (x - mean) / scale
    a, b = better_worse_pairs(util, starts, ends, min_gap)
    diffs = z[a] - z[b]
    weights = np.ones(len(diffs))
    if extra_diffs is not None and len(extra_diffs):
        ez = np.asarray(extra_diffs, dtype=float) / scale
        ew = np.asarray(extra_weights, dtype=float)
        mass = expert_share * len(diffs) / max(1e-12, (1.0 - expert_share))
        ew = ew * (mass / ew.sum())
        diffs = np.vstack([diffs, ez])
        weights = np.concatenate([weights, ew])
    rng = np.random.default_rng(seed)
    flip = rng.random(len(diffs)) < 0.5
    diffs = np.where(flip[:, None], -diffs, diffs)
    y = (~flip).astype(int)
    clf = LogisticRegression(C=c, fit_intercept=False, solver="lbfgs", max_iter=2000, tol=1e-9)
    clf.fit(diffs, y, sample_weight=weights)
    return LinearModel(list(names), mean, scale, clf.coef_[0].copy(), 0.0, list(impute), float(c))


def linear_to_dict(model):
    coef, intercept = model.folded()
    return {
        "names": list(model.names),
        "mean": [float(v) for v in model.mean],
        "scale": [float(v) for v in model.scale],
        "weights": [float(v) for v in model.weights],
        "bias": float(model.bias),
        "impute": [float(v) for v in model.impute],
        "c": float(model.c),
        "folded_coefficients": [float(v) for v in coef],
        "folded_intercept": float(intercept),
    }


def linear_from_dict(d):
    return LinearModel(
        list(d["names"]),
        np.array(d["mean"], dtype=float),
        np.array(d["scale"], dtype=float),
        np.array(d["weights"], dtype=float),
        float(d["bias"]),
        [float(v) for v in d["impute"]],
        float(d["c"]),
    )


def save_linear(model, path):
    with open(path, "w", encoding="utf-8") as handle:
        json.dump(linear_to_dict(model), handle, indent=1)


def load_linear(path):
    with open(path, encoding="utf-8") as handle:
        return linear_from_dict(json.load(handle))


def relevance_labels(sim_rank, sizes):
    return (np.repeat(sizes, sizes) - np.asarray(sim_rank)).astype(int)


def lgbm_params(num_leaves, n_estimators, seed, learning_rate=0.05):
    return {
        "objective": "lambdarank",
        "n_estimators": int(n_estimators),
        "learning_rate": learning_rate,
        "num_leaves": int(num_leaves),
        "min_child_samples": 40,
        "subsample": 0.8,
        "subsample_freq": 1,
        "colsample_bytree": 0.8,
        "reg_lambda": 5.0,
        "random_state": int(seed),
        "n_jobs": 1,
        "deterministic": True,
        "force_row_wise": True,
        "label_gain": LABEL_GAIN,
        "verbose": -1,
    }


def fit_lgbm(x, labels, sizes, params, weights=None):
    model = lgb.LGBMRanker(**params)
    model.fit(x, labels, group=list(sizes), sample_weight=weights)
    return model


def tree_dump(booster):
    d = booster.dump_model()
    trees = []
    for t in d["tree_info"]:
        trees.append(_compact(t["tree_structure"]))
    return trees


def _compact(node):
    if "leaf_value" in node:
        return {"leaf": float(node["leaf_value"])}
    return {
        "f": int(node["split_feature"]),
        "t": float(node["threshold"]),
        "dl": bool(node["default_left"]),
        "mt": node["missing_type"],
        "l": _compact(node["left_child"]),
        "r": _compact(node["right_child"]),
    }


ZERO_THRESHOLD = 1e-35


def tree_score(trees, values):
    total = 0.0
    for tree in trees:
        node = tree
        while "leaf" not in node:
            v = values[node["f"]]
            nan = v is None or (isinstance(v, float) and math.isnan(v))
            mt = node["mt"]
            if nan and mt != "NaN":
                v = 0.0
                nan = False
            if (mt == "NaN" and nan) or (mt == "Zero" and abs(v) <= ZERO_THRESHOLD):
                go_left = node["dl"]
            else:
                go_left = v <= node["t"]
            node = node["l"] if go_left else node["r"]
        total += node["leaf"]
    return total


@dataclass
class LgbmModel:
    names: list
    booster: object
    params: dict

    def score_frame(self, df):
        return self.booster.predict(df[list(self.names)].to_numpy(dtype=float))

    def score_matrix(self, x):
        return self.booster.predict(np.asarray(x, dtype=float))


def save_lgbm(model, path):
    model.booster.save_model(str(path))
    with open(str(path) + ".json", "w", encoding="utf-8") as handle:
        json.dump({"names": list(model.names), "params": {k: v for k, v in model.params.items() if k != "label_gain"}}, handle, indent=1)


def load_lgbm(path):
    booster = lgb.Booster(model_file=str(path))
    with open(str(path) + ".json", encoding="utf-8") as handle:
        meta = json.load(handle)
    return LgbmModel(list(meta["names"]), booster, meta["params"])
