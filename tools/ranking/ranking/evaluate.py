import json

import numpy as np

from . import dataset, expert_train, metrics, rulebased, train
from . import data as datamod

N_BOOT = 1000
RANDOM_DRAWS = 20
BOOT_SEED = 11
RANDOM_SEED = 5
BASELINES = ("random", "nearest", "rule", "rule_pure")
LGBM_WIN_MIN_NDCG = 0.01

METRIC_LABELS = {
    "ndcg3": "NDCG@3",
    "top1": "Top-1 sama dengan simulator",
    "regret": "Regret",
    "inside1": "Top-1 di dalam zona",
    "inside3": "Top-3 di dalam zona",
}


def method_names():
    names = list(BASELINES)
    for set_name in train.feature_sets():
        for kind in train.MODEL_KINDS:
            names.append("%s_%s" % (kind, set_name))
            names.append("%s_%s_pure" % (kind, set_name))
    return names


def order_keys(df, score, ordered):
    lower = -np.asarray(score, dtype=float)
    if not ordered:
        return (lower,)
    avoid = 1.0 - df["avoids_hazards"].to_numpy(dtype=float)
    posko = 1.0 - df["type_posko"].to_numpy(dtype=float)
    return (avoid, posko, lower)


def score_arrays(p, tag=""):
    df = p.df
    scores = {
        "nearest": -df["duration_min"].to_numpy(dtype=float),
        "rule": -df["rule_score"].to_numpy(dtype=float),
        "rule_pure": -df["rule_score"].to_numpy(dtype=float),
    }
    for set_name in train.feature_sets():
        for kind in train.MODEL_KINDS:
            model = train.load_model(kind, set_name, tag)
            scores["%s_%s" % (kind, set_name)] = model.score_frame(df)
    return scores


def per_scenario(p, util, tag="", random_draws=RANDOM_DRAWS):
    scores = score_arrays(p, tag)
    plan = []
    for name, score in scores.items():
        if name == "nearest":
            plan.append((name, score, False))
        elif name == "rule_pure":
            plan.append((name, score, False))
        elif name == "rule":
            plan.append((name, score, True))
        else:
            plan.append((name, score, True))
            plan.append((name + "_pure", score, False))
    out = {}
    for name, score, ordered in plan:
        keys = order_keys(p.df, score, ordered)
        out[name] = metrics.scenario_metrics(util, p.inside, metrics.group_orders(keys, p.starts, p.ends), p.starts, p.ends)
    out["random"] = metrics.random_metrics(util, p.inside, p.starts, p.ends, random_draws, RANDOM_SEED)
    return out


def summarise(boot, per, mask=None):
    return {name: {m: boot.mean_ci(arrs[m], mask) for m in metrics.METRICS} for name, arrs in per.items()}


def paired(boot, per, a, b, mask=None):
    return {m: boot.diff_ci(per[a][m], per[b][m], mask) for m in metrics.METRICS}


def lgbm_clearly_wins(delta):
    nd = delta["ndcg3"]
    t1 = delta["top1"]
    rg = delta["regret"]
    return bool(
        nd["lo"] is not None
        and nd["lo"] > 0.0
        and nd["mean"] >= LGBM_WIN_MIN_NDCG
        and t1["mean"] > 0.0
        and rg["hi"] <= 0.0
    )


def run_evaluate(n_boot=N_BOOT, log=print):
    frame = dataset.load_frame(datamod.DEFAULT_DATA_DIR / dataset.DATASET_NAME)
    _, test_df = dataset.split_views(frame)
    p = train.prep(test_df)
    clusters = p.clusters
    states = test_df["hazard_state"].to_numpy()[p.starts]
    people = test_df["people"].to_numpy()[p.starts]
    boot = metrics.ClusterBootstrap(clusters, n_boot, BOOT_SEED)
    per = per_scenario(p, p.clean)
    names = [n for n in method_names() if n in per]
    result = {
        "label_for_ranking_truth": "sim_utility_clean: expected utility of the simulator, without outcome noise",
        "n_test_scenarios": int(len(p.starts)),
        "n_test_rows": int(len(test_df)),
        "n_test_clusters": int(len(boot.names)),
        "bootstrap": "percentile 95 percent over test origin clusters, %d resamples" % n_boot,
        "random_baseline": "mean of %d random orderings per scenario" % RANDOM_DRAWS,
    }
    result["overall"] = summarise(boot, per)
    avoidable = np.array([bool((p.inside[a:b] == 0).any()) for a, b in zip(p.starts, p.ends)])
    result["avoidable_inside_zone"] = {
        "note": "scenarios where at least one candidate lies outside the current exclusion zone, so a top pick inside the zone was avoidable",
        "n_scenarios": int(avoidable.sum()),
        "share_of_test": float(avoidable.mean()),
        "methods": summarise(boot, per, avoidable),
    }
    result["by_hazard_state"] = {}
    for s in sorted(set(states.tolist())):
        mask = states == s
        result["by_hazard_state"][s] = {"n_scenarios": int(mask.sum()), "methods": summarise(boot, per, mask)}
    result["by_group_size"] = {}
    for label, _, _ in metrics.GROUP_SIZE_BINS:
        mask = metrics.group_size_mask(people, label)
        result["by_group_size"][label] = {"n_scenarios": int(mask.sum()), "methods": summarise(boot, per, mask)}
    result["vs_rule"] = {}
    for n in names:
        if n in ("rule", "rule_pure"):
            continue
        result["vs_rule"][n] = paired(boot, per, n, "rule")
    result["lgbm_vs_linear"] = {}
    result["lgbm_clearly_wins"] = {}
    for set_name in train.feature_sets():
        for suffix in ("", "_pure"):
            key = "%s%s" % (set_name, suffix)
            delta = paired(boot, per, "lgbm_" + set_name + suffix, "linear_" + set_name + suffix)
            result["lgbm_vs_linear"][key] = delta
        result["lgbm_clearly_wins"][set_name] = lgbm_clearly_wins(result["lgbm_vs_linear"][set_name])
    noisy = per_scenario(p, p.util, random_draws=RANDOM_DRAWS)
    orders = metrics.group_orders((-p.clean,), p.starts, p.ends)
    noisy["oracle_clean"] = metrics.scenario_metrics(p.util, p.inside, orders, p.starts, p.ends)
    result["noisy_label_check"] = summarise(boot, {k: noisy[k] for k in noisy if not k.endswith("_pure")})
    result["held_out_state"] = held_out_state(frame, boot_seed=BOOT_SEED, n_boot=n_boot)
    result["expert_agreement"] = expert_agreement()
    result["scenario_counts_by_state"] = {s: int((states == s).sum()) for s in sorted(set(states.tolist()))}
    out_path = train.MODEL_DIR / "metrics.json"
    train.MODEL_DIR.mkdir(parents=True, exist_ok=True)
    with open(out_path, "w", encoding="utf-8") as handle:
        json.dump(result, handle, indent=1)
    with open(train.MODEL_DIR / "metrics.md", "w", encoding="utf-8") as handle:
        handle.write(render_markdown(result))
    log(render_markdown(result))
    return result


def expert_agreement():
    expert = expert_train.load_expert()
    if not expert.valid or expert.n_filled == 0:
        return {"n_pairs": 0, "note": "no filled expert rows, nothing to compare"}
    ctx = datamod.load_context(open_only=False)
    rows = expert_train.expert_feature_rows(ctx, expert.preferences())
    if not rows:
        return {"n_pairs": 0, "note": "filled rows could not be matched to scenarios"}
    out = {"n_pairs": len(rows), "raters": expert.raters(), "in_sample_if_used_for_training": True, "agreement_share": {}}
    wins = rulebased.prefers
    agree = [1.0 if wins(w, l) == -1 else 0.0 for w, l, _, _, _ in rows]
    out["agreement_share"]["rule"] = float(np.mean(agree))
    for set_name, names in train.feature_sets().items():
        for kind in train.MODEL_KINDS:
            model = train.load_model(kind, set_name)
            win_x = np.array([[float(w[n]) for n in names] for w, _, _, _, _ in rows])
            lose_x = np.array([[float(l[n]) for n in names] for _, l, _, _, _ in rows])
            if kind == "linear":
                fill = np.array(model.impute)
                win_x = np.where(np.isnan(win_x), fill, win_x)
                lose_x = np.where(np.isnan(lose_x), fill, lose_x)
            out["agreement_share"]["%s_%s" % (kind, set_name)] = float(np.mean(model.score_matrix(win_x) > model.score_matrix(lose_x)))
    return out


def held_out_state(frame, boot_seed, n_boot):
    _, test_df = dataset.split_views(frame)
    mask_rows = test_df["hazard_state"] == train.HELD_OUT_STATE
    sub = test_df[mask_rows].reset_index(drop=True)
    p = train.prep(sub)
    boot = metrics.ClusterBootstrap(p.clusters, n_boot, boot_seed)
    tag = "_no_" + train.HELD_OUT_STATE
    full = per_scenario(p, p.clean, "", random_draws=RANDOM_DRAWS)
    held = per_scenario(p, p.clean, tag, random_draws=RANDOM_DRAWS)
    out = {"state": train.HELD_OUT_STATE, "n_scenarios": int(len(p.starts)), "methods": {}}
    for name in ("random", "nearest", "rule"):
        out["methods"][name] = {m: boot.mean_ci(full[name][m]) for m in metrics.METRICS}
    for set_name in train.feature_sets():
        for kind in train.MODEL_KINDS:
            n = "%s_%s" % (kind, set_name)
            out["methods"][n + "_trained_with_state"] = {m: boot.mean_ci(full[n][m]) for m in metrics.METRICS}
            out["methods"][n + "_state_held_out"] = {m: boot.mean_ci(held[n][m]) for m in metrics.METRICS}
    return out


def fmt(ci, pct=False, digits=3):
    if ci["mean"] is None:
        return "n/a"
    scale = 100.0 if pct else 1.0
    d = 1 if pct else digits
    return "%.*f [%.*f, %.*f]" % (d, ci["mean"] * scale, d, ci["lo"] * scale, d, ci["hi"] * scale)


def table(methods, names, header="Metode"):
    lines = [
        "| %s | NDCG@3 | Top-1 sama dengan simulator (%%) | Regret | Top-1 di dalam zona (%%) | Top-3 di dalam zona (%%) |" % header,
        "| --- | --- | --- | --- | --- | --- |",
    ]
    for n in names:
        r = methods[n]
        lines.append(
            "| %s | %s | %s | %s | %s | %s |"
            % (n, fmt(r["ndcg3"]), fmt(r["top1"], True), fmt(r["regret"], digits=2), fmt(r["inside1"], True), fmt(r["inside3"], True))
        )
    return "\n".join(lines)


def render_markdown(result):
    names = [n for n in method_names() if n in result["overall"]]
    out = ["## Seluruh set uji (%d skenario, %d klaster asal)" % (result["n_test_scenarios"], result["n_test_clusters"]), "", table(result["overall"], names), ""]
    av = result["avoidable_inside_zone"]
    out += ["## Hanya skenario saat memilih di luar zona memang mungkin (%d skenario, %.1f persen dari set uji)" % (av["n_scenarios"], 100 * av["share_of_test"]), "", table(av["methods"], names), ""]
    for s, block in result["by_hazard_state"].items():
        out += ["## Keadaan bahaya %s (%d skenario)" % (s, block["n_scenarios"]), "", table(block["methods"], names), ""]
    for s, block in result["by_group_size"].items():
        out += ["## Ukuran rombongan %s (%d skenario)" % (s, block["n_scenarios"]), "", table(block["methods"], names), ""]
    out += ["## Selisih terhadap aturan saat ini (berpasangan, model dikurangi rule)", ""]
    out += ["| Metode | NDCG@3 | Top-1 (%) | Regret | Top-1 di zona (%) |", "| --- | --- | --- | --- | --- |"]
    for n, d in result["vs_rule"].items():
        out.append("| %s | %s | %s | %s | %s |" % (n, fmt(d["ndcg3"]), fmt(d["top1"], True), fmt(d["regret"], digits=2), fmt(d["inside1"], True)))
    out += ["", "## LightGBM dikurangi linear (berpasangan)", ""]
    out += ["| Set fitur | NDCG@3 | Top-1 (%) | Regret | Menang jelas |", "| --- | --- | --- | --- | --- |"]
    for k, d in result["lgbm_vs_linear"].items():
        win = result["lgbm_clearly_wins"].get(k, "")
        out.append("| %s | %s | %s | %s | %s |" % (k, fmt(d["ndcg3"]), fmt(d["top1"], True), fmt(d["regret"], digits=2), win))
    ho = result["held_out_state"]
    out += ["", "## Keadaan %s ditahan dari pelatihan (%d skenario uji)" % (ho["state"], ho["n_scenarios"]), "", table(ho["methods"], list(ho["methods"].keys())), ""]
    out += ["## Pemeriksaan dengan label berderau (sim_utility)", "", table(result["noisy_label_check"], list(result["noisy_label_check"].keys())), ""]
    return "\n".join(out)
