from dataclasses import dataclass, field

import numpy as np
from scipy.spatial import cKDTree
from sklearn.cluster import KMeans

from .constants import SUMMIT_LAT, SUMMIT_LNG

KM_PER_DEG = 111.32
N_CLUSTERS = 200
TEST_FRACTION = 0.25
BUFFER_KM = 1.5
CLUSTER_SEED = 0
SELECT_SEED = 1


def origin_xy_km(lats, lngs):
    lats = np.asarray(lats, dtype=float)
    lngs = np.asarray(lngs, dtype=float)
    y = (lats - SUMMIT_LAT) * KM_PER_DEG
    x = (lngs - SUMMIT_LNG) * KM_PER_DEG * np.cos(np.radians(SUMMIT_LAT))
    return np.column_stack([x, y])


def hazard_state(level, current_km):
    return "%s_%d" % (level, int(round(float(current_km))))


def assign_clusters(xy, n_clusters=N_CLUSTERS, seed=CLUSTER_SEED):
    model = KMeans(n_clusters=n_clusters, n_init=10, random_state=seed)
    return model.fit_predict(xy)


def choose_test_clusters(labels, states, fraction=TEST_FRACTION, seed=SELECT_SEED):
    labels = np.asarray(labels)
    states = np.asarray(states)
    state_names = sorted(set(states.tolist()))
    clusters = sorted(set(labels.tolist()))
    counts = {c: np.array([int(((labels == c) & (states == s)).sum()) for s in state_names], dtype=float) for c in clusters}
    totals = np.array([int((states == s).sum()) for s in state_names], dtype=float)
    target = fraction * len(labels)
    rng = np.random.default_rng(seed)
    order = [clusters[i] for i in rng.permutation(len(clusters))]
    chosen = []
    taken = np.zeros(len(state_names))
    size = 0.0
    while size < target and len(chosen) < len(order):
        best, best_loss = None, None
        for c in order:
            if c in chosen:
                continue
            after = taken + counts[c]
            loss = float((((after / totals) - fraction) ** 2).sum())
            if best_loss is None or loss < best_loss - 1e-12:
                best, best_loss = c, loss
        chosen.append(best)
        taken = taken + counts[best]
        size = taken.sum()
    return sorted(chosen)


@dataclass
class Split:
    clusters: np.ndarray
    states: np.ndarray
    test_clusters: list
    train_idx: np.ndarray
    test_idx: np.ndarray
    dropped_idx: np.ndarray
    buffer_km: float
    summary: dict = field(default_factory=dict)


def make_split(lats, lngs, states, n_clusters=N_CLUSTERS, fraction=TEST_FRACTION, buffer_km=BUFFER_KM):
    xy = origin_xy_km(lats, lngs)
    states = np.asarray(states)
    labels = assign_clusters(xy, n_clusters)
    test_clusters = choose_test_clusters(labels, states, fraction)
    is_test = np.isin(labels, test_clusters)
    test_idx = np.flatnonzero(is_test)
    train_candidates = np.flatnonzero(~is_test)
    tree = cKDTree(xy[test_idx])
    dist, _ = tree.query(xy[train_candidates])
    near = dist < buffer_km
    dropped = train_candidates[near]
    train_idx = train_candidates[~near]
    summary = {
        "n_scenarios": int(len(labels)),
        "n_clusters": int(n_clusters),
        "n_test_clusters": int(len(test_clusters)),
        "n_train": int(len(train_idx)),
        "n_test": int(len(test_idx)),
        "n_dropped_by_buffer": int(len(dropped)),
        "buffer_km": float(buffer_km),
        "min_train_test_origin_distance_km": float(tree.query(xy[train_idx])[0].min()) if len(train_idx) else None,
        "state_counts": {
            s: {
                "train": int((states[train_idx] == s).sum()),
                "test": int((states[test_idx] == s).sum()),
                "dropped": int((states[dropped] == s).sum()),
            }
            for s in sorted(set(states.tolist()))
        },
    }
    return Split(labels, states, test_clusters, train_idx, test_idx, dropped, float(buffer_km), summary)
