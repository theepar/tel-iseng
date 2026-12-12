import numpy as np

K = 3
DISCOUNT = 1.0 / np.log2(np.arange(2, K + 2))
METRICS = ("ndcg3", "top1", "regret", "inside1", "inside3")
HIGHER_IS_BETTER = {"ndcg3": True, "top1": True, "regret": False, "inside1": False, "inside3": False}
GROUP_SIZE_BINS = (("1", 1, 1), ("2-4", 2, 4), ("5-9", 5, 9), ("10+", 10, 10**9))


def group_bounds(ids):
    ids = np.asarray(ids)
    if len(ids) == 0:
        return np.zeros(0, dtype=int), np.zeros(0, dtype=int)
    change = np.flatnonzero(ids[1:] != ids[:-1]) + 1
    starts = np.concatenate([[0], change]).astype(int)
    ends = np.concatenate([change, [len(ids)]]).astype(int)
    return starts, ends


def group_orders(keys, starts, ends):
    orders = []
    for s, e in zip(starts, ends):
        local = tuple(np.asarray(k[s:e], dtype=float) for k in keys)
        idx = np.arange(e - s)
        orders.append(np.lexsort((idx,) + tuple(reversed(local))))
    return orders


def scenario_metrics(util, inside, orders, starts, ends):
    n = len(starts)
    out = {m: np.zeros(n) for m in METRICS}
    for g, (s, e) in enumerate(zip(starts, ends)):
        u = np.asarray(util[s:e], dtype=float)
        size = e - s
        true_order = np.argsort(-u, kind="stable")
        rel = np.empty(size)
        rel[true_order] = np.arange(size - 1, -1, -1)
        o = orders[g]
        top = o[:K]
        dcg = float((rel[top] * DISCOUNT[: len(top)]).sum())
        ideal = float((rel[true_order[:K]] * DISCOUNT[: len(top)]).sum())
        out["ndcg3"][g] = dcg / ideal if ideal > 0 else 1.0
        out["top1"][g] = 1.0 if o[0] == true_order[0] else 0.0
        out["regret"][g] = float(u[true_order[0]] - u[o[0]])
        ins = np.asarray(inside[s:e], dtype=float)
        out["inside1"][g] = ins[o[0]]
        out["inside3"][g] = float(ins[top].mean())
    return out


def random_metrics(util, inside, starts, ends, draws, seed):
    rng = np.random.default_rng(seed)
    acc = {m: np.zeros(len(starts)) for m in METRICS}
    for _ in range(draws):
        keys = (rng.random(len(util)),)
        res = scenario_metrics(util, inside, group_orders(keys, starts, ends), starts, ends)
        for m in METRICS:
            acc[m] += res[m] / draws
    return acc


class ClusterBootstrap:
    def __init__(self, scenario_clusters, n_boot=1000, seed=0):
        self.clusters = np.asarray(scenario_clusters)
        self.names = sorted(set(self.clusters.tolist()))
        self.index = {c: i for i, c in enumerate(self.names)}
        self.col = np.array([self.index[c] for c in self.clusters])
        k = len(self.names)
        rng = np.random.default_rng(seed)
        self.weights = rng.multinomial(k, np.full(k, 1.0 / k), size=n_boot).astype(float)

    def _sums(self, values, mask):
        k = len(self.names)
        mask = np.ones(len(values), dtype=bool) if mask is None else mask
        s = np.bincount(self.col[mask], weights=np.asarray(values, dtype=float)[mask], minlength=k)
        c = np.bincount(self.col[mask], minlength=k).astype(float)
        return s, c

    def mean_ci(self, values, mask=None, alpha=0.05):
        s, c = self._sums(values, mask)
        total = c.sum()
        if total == 0:
            return {"mean": None, "lo": None, "hi": None, "n": 0}
        point = float(s.sum() / total)
        num = self.weights @ s
        den = self.weights @ c
        ok = den > 0
        boots = num[ok] / den[ok]
        lo, hi = np.quantile(boots, [alpha / 2, 1 - alpha / 2])
        return {"mean": point, "lo": float(lo), "hi": float(hi), "n": int(total)}

    def diff_ci(self, values_a, values_b, mask=None, alpha=0.05):
        sa, c = self._sums(values_a, mask)
        sb, _ = self._sums(values_b, mask)
        total = c.sum()
        if total == 0:
            return {"mean": None, "lo": None, "hi": None, "n": 0}
        point = float((sa.sum() - sb.sum()) / total)
        den = self.weights @ c
        ok = den > 0
        boots = ((self.weights @ sa) - (self.weights @ sb))[ok] / den[ok]
        lo, hi = np.quantile(boots, [alpha / 2, 1 - alpha / 2])
        return {"mean": point, "lo": float(lo), "hi": float(hi), "n": int(total)}


def group_size_mask(people, label):
    for name, lo, hi in GROUP_SIZE_BINS:
        if name == label:
            return (people >= lo) & (people <= hi)
    raise KeyError(label)
