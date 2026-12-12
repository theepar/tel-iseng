import json

import numpy as np
import pandas as pd

from . import data as datamod
from . import geo, hazard, rulebased, scenarios, simulator, train
from .constants import SUMMIT_LAT, SUMMIT_LNG
from .scenarios import Scenario

FACTS_PATH = datamod.PACKAGE_ROOT / "backtest" / "merapi_facts.json"
OUT_PATH = train.MODEL_DIR / "backtest.json"
BT_SEED = 2010
PEOPLE = 4
POOL_SIZES = (12, 60, None)
RANDOM_DRAWS = 200
WEST_SOUTH = (157.5, 292.5)
SOUTHWEST_SOUTH = (157.5, 247.5)
SECTOR_AXIS_DEG = 202.5
BACKTEST_METHODS = (
    "random",
    "nearest",
    "rule",
    "linear_core",
    "linear_static",
    "linear_alert",
    "lgbm_core",
    "lgbm_static",
    "lgbm_alert",
    "simulator_expected",
)
SHELTERS_2010 = (
    ("Wukirsari village-hall barrack", "Wukirsari village", ("Barak Desa Wukirsari", "Titik Kumpul Balai Desa Wukirsari")),
    ("Kepuharjo barrack", "Kepuharjo", ("Barak Desa Kepuharjo",)),
    ("Umbulharjo barrack", "Umbulharjo", ("Barak Desa Umbulharjo",)),
    ("Sleman Youth Center", "Sleman Youth Center", ("Youth Centre",)),
    ("Maguwoharjo stadium (GOR)", "Maguwoharjo", ()),
    ("Gadjah Mada University (UGM)", "UGM", ()),
)
CASE_STUDY_NAME = "EWS Bronggang"


def load_facts(path=None):
    with open(path or FACTS_PATH, encoding="utf-8") as handle:
        return json.load(handle)


def facts_text(facts):
    return json.dumps(facts, ensure_ascii=False).lower()


def stage_definitions(facts):
    zones = {z["id"]: z for z in facts["eruption_2010"]["exclusion_zone_timeline"]}
    alerts = {a["id"]: a for a in facts["eruption_2010"]["alert_level_timeline"]}
    if zones["z1"]["radius_km"] != 10 or zones["z2"]["radius_km"] != 15 or zones["z3"]["radius_km"] != 20:
        raise ValueError("facts file radii differ from the 10, 15, 20 km expected by the backtest")
    relaxed = str(zones["z4"]["radius_km"])
    if "15" not in relaxed or "10" not in relaxed:
        raise ValueError("facts file does not describe the 15 and 10 km relaxation")
    date = lambda item: item["date"][:10]
    return [
        {
            "id": "siaga_" + date(alerts["a2"]),
            "date": date(alerts["a2"]),
            "level": "siaga",
            "headline_km": 5.0,
            "base_km": 5.0,
            "sectors": [],
            "radius_note": "Level III radius of 5 km comes from the 2020-2024 Siaga episodes in the facts file. The facts file gives no 2010 exclusion radius for Level III.",
        },
        {
            "id": "awas_" + date(zones["z1"]),
            "date": date(zones["z1"]),
            "level": "awas",
            "headline_km": 10.0,
            "base_km": 10.0,
            "sectors": [],
            "radius_note": "10 km in all directions (fact z1).",
        },
        {
            "id": "awas_" + date(zones["z2"]),
            "date": date(zones["z2"]),
            "level": "awas",
            "headline_km": 15.0,
            "base_km": 10.0,
            "sectors": [(WEST_SOUTH[0], WEST_SOUTH[1], 15.0)],
            "radius_note": "15 km on the west and south, 10 km elsewhere (fact z2). Compass words become 45 degree octant windows, an interpretation.",
        },
        {
            "id": "awas_" + date(zones["z3"]),
            "date": date(zones["z3"]),
            "level": "awas",
            "headline_km": 20.0,
            "base_km": 10.0,
            "sectors": [(WEST_SOUTH[0], WEST_SOUTH[1], 15.0), (SOUTHWEST_SOUTH[0], SOUTHWEST_SOUTH[1], 20.0)],
            "radius_note": "20 km on the southwest and south (fact z3), the 15 km west and south extension kept (inference), 10 km elsewhere.",
        },
        {
            "id": "awas_relaxed_" + date(zones["z4"]),
            "date": date(zones["z4"]),
            "level": "awas",
            "headline_km": 15.0,
            "base_km": 10.0,
            "sectors": [(WEST_SOUTH[0], WEST_SOUTH[1], 15.0)],
            "radius_note": "15 km on the south and west flanks, 10 km on the north and east (fact z4).",
        },
    ]


def published_radius_km(stage, bearing):
    radius = stage["base_km"]
    for lo, hi, r in stage["sectors"]:
        if lo <= bearing <= hi:
            radius = max(radius, r)
    return radius


def alert_state(stage):
    nxt = hazard.DEFAULT_RADII[stage["level"]]["next"][stage["headline_km"]]
    return hazard.AlertState(stage["level"], float(stage["headline_km"]), float(nxt), SECTOR_AXIS_DEG, 0.0)


def load_sirens(snapshot_db):
    conn = datamod._open_snapshot(snapshot_db)
    try:
        rows = conn.execute(
            "select id, name, lat, lng, elevation_m, address from places where role = 'siren' and duplicate_of is null order by id"
        ).fetchall()
    finally:
        conn.close()
    return [dict(r) for r in rows]


def named_in_facts(siren, text):
    short = siren["name"].replace("EWS", "").strip().lower()
    desa = (siren["address"] or "").split(",")[0].strip().lower()
    hits = []
    if short and short in text:
        hits.append(short)
    if desa and desa in text:
        hits.append(desa)
    return hits


def shelters_2010(ctx, text):
    out = []
    for label, needle, names in SHELTERS_2010:
        if needle.lower() not in text:
            raise ValueError("2010 shelter %r not found in the facts file" % label)
        ids = []
        for name in names:
            hit = ctx.candidates[ctx.candidates["name"] == name]
            ids.extend(hit["cand_id"].tolist())
        out.append({"label": label, "dataset_cand_ids": ids, "in_candidate_set": bool(ids), "dataset_names": list(names)})
    return out


def build_pool(ctx, lat, lng, size):
    c = ctx.candidates
    crow = geo.haversine_m(lat, lng, c["lat"].to_numpy(), c["lng"].to_numpy())
    order = np.argsort(crow, kind="stable")
    krb = c["krb_zone"].to_numpy()
    picked = [i for i in order if krb[i] != 3][:size]
    return tuple(c["cand_id"].iloc[i] for i in picked)


def make_scenario(stage, origin, index, ctx, pool_size):
    lat, lng = float(origin["lat"]), float(origin["lng"])
    elevation = ctx.dem.elevation(lat, lng) if ctx.dem is not None else None
    return Scenario(
        scenario_id="bt-%s-%d" % (stage["id"], origin["id"]),
        seed=BT_SEED,
        index=int(origin["id"]),
        origin_lat=lat,
        origin_lng=lng,
        origin_elevation_m=None if elevation is None else float(elevation),
        origin_source="siren",
        mode="auto",
        people=PEOPLE,
        needs=(),
        heading=None,
        alert=alert_state(stage),
        closures=(),
        candidate_ids=build_pool(ctx, lat, lng, pool_size),
        candidate_mode="backtest_pool_%d" % pool_size,
    )


def zone_flags(stage, lats, lngs):
    d = geo.haversine_m(SUMMIT_LAT, SUMMIT_LNG, lats, lngs) / 1000.0
    brg = geo.bearing_deg(SUMMIT_LAT, SUMMIT_LNG, lats, lngs)
    pub = np.array([published_radius_km(stage, float(b)) for b in np.atleast_1d(brg)])
    return np.atleast_1d(d) < pub, np.atleast_1d(d) < stage["headline_km"], np.atleast_1d(d)


def load_scorers():
    scorers = {}
    for set_name in train.feature_sets():
        for kind in train.MODEL_KINDS:
            scorers["%s_%s" % (kind, set_name)] = train.load_model(kind, set_name)
    return scorers


def method_orders(name, df, scorers, rng):
    n = len(df)
    avoid = 1.0 - df["avoids_hazards"].to_numpy(dtype=float)
    posko = 1.0 - df["type_posko"].to_numpy(dtype=float)
    if name == "nearest":
        score_lower = df["duration_min"].to_numpy(dtype=float)
        return np.lexsort((np.arange(n), score_lower))
    if name == "rule":
        score_lower = df["rule_score"].to_numpy(dtype=float)
    else:
        score_lower = -scorers[name].score_frame(df)
    return np.lexsort((np.arange(n), score_lower, posko, avoid))


def evaluate_origin(ctx, world, stage, origin, index, scorers, pool_size, rng):
    sc = make_scenario(stage, origin, index, ctx, pool_size)
    routes = scenarios.scenario_routes(ctx, sc)
    rows = scenarios.scenario_feature_rows(ctx, sc, routes)
    df = pd.DataFrame(rows)
    df["rule_score"] = [rulebased.evaluate_row(r) for r in rows]
    cands = ctx.candidates.set_index("cand_id", drop=False).loc[df["cand_id"]]
    lats = cands["lat"].to_numpy(dtype=float)
    lngs = cands["lng"].to_numpy(dtype=float)
    inside_pub, inside_head, dist = zone_flags(stage, lats, lngs)
    outcomes = simulator.expected_scenario(ctx, world, sc, routes)
    util = np.array([o.utility for o in outcomes])
    orders = {}
    for name in BACKTEST_METHODS:
        if name == "random":
            continue
        if name == "simulator_expected":
            orders[name] = np.lexsort((np.arange(len(df)), -util))
        else:
            orders[name] = method_orders(name, df, scorers, rng)
    return {
        "sc": sc,
        "df": df,
        "names": cands["name"].tolist(),
        "ids": df["cand_id"].tolist(),
        "inside_pub": inside_pub,
        "inside_head": inside_head,
        "dist": dist,
        "minutes": df["duration_min"].to_numpy(dtype=float),
        "orders": orders,
        "util": util,
    }


def summarise_stage(records, label_of, draws, rng):
    matched = list(label_of)
    out = {
        "n_origins": len(records),
        "share_origins_with_outside_candidate": float(np.mean([bool((~r["inside_pub"]).any()) for r in records])) if records else None,
        "methods": {},
    }
    for m in BACKTEST_METHODS:
        cols = {k: [] for k in ("top1_in", "top3_in", "top3_head", "top1_km", "top3_km", "top1_min", "has2010", "slots", "slots_in")}
        distinct = set()
        hits = {}
        for rec in records:
            ids = np.array(rec["ids"])
            is2010 = np.isin(ids, matched) if matched else np.zeros(len(ids), dtype=bool)
            orders = [rng.permutation(len(ids)) for _ in range(draws)] if m == "random" else [rec["orders"][m]]
            for order in orders:
                top = order[:3]
                first = order[0]
                cols["top1_in"].append(float(rec["inside_pub"][first]))
                cols["top3_in"].append(float(rec["inside_pub"][top].mean()))
                cols["top3_head"].append(float(rec["inside_head"][top].mean()))
                cols["top1_km"].append(float(rec["dist"][first]))
                cols["top3_km"].append(float(rec["dist"][top].mean()))
                cols["top1_min"].append(float(rec["minutes"][first]))
                cols["has2010"].append(float(is2010[top].any()))
                cols["slots"].append(float(is2010[top].sum()))
                cols["slots_in"].append(float((is2010[top] & rec["inside_pub"][top]).sum()))
                if m != "random":
                    for cid in ids[top][is2010[top]].tolist():
                        distinct.add(label_of[cid])
                        hits[cid] = hits.get(cid, 0) + 1
        summary = _method_summary(cols, distinct)
        n_orders = max(1, len(records))
        summary["per_2010_dataset_place_top3_pct"] = {cid: 100.0 * hits.get(cid, 0) / n_orders for cid in matched} if m != "random" else None
        out["methods"][m] = summary
    return out


def _mean_pct(values):
    return 100.0 * float(np.mean(values)) if values else None


def _method_summary(cols, distinct):
    slots = float(np.sum(cols["slots"])) if cols["slots"] else 0.0
    return {
        "top1_inside_published_pct": _mean_pct(cols["top1_in"]),
        "top3_inside_published_pct": _mean_pct(cols["top3_in"]),
        "top3_inside_headline_circle_pct": _mean_pct(cols["top3_head"]),
        "top1_summit_km_median": float(np.median(cols["top1_km"])) if cols["top1_km"] else None,
        "top3_summit_km_mean": float(np.mean(cols["top3_km"])) if cols["top3_km"] else None,
        "top1_travel_min_median": float(np.median(cols["top1_min"])) if cols["top1_min"] else None,
        "origins_with_2010_shelter_in_top3_pct": _mean_pct(cols["has2010"]),
        "mean_2010_shelters_in_top3": float(np.mean(cols["slots"])) if cols["slots"] else None,
        "top3_slots_2010_shelter_inside_published_pct": 100.0 * float(np.sum(cols["slots_in"])) / slots if slots > 0 else None,
        "distinct_2010_shelters_in_any_top3": len(distinct),
        "distinct_2010_shelter_labels": sorted(distinct),
    }


def case_study(records, name):
    out = {}
    for rec in records:
        if rec["sc"].scenario_id.endswith("-%d" % name):
            for m in ("rule", "linear_core", "linear_static", "linear_alert", "lgbm_alert", "simulator_expected"):
                top = rec["orders"][m][:3]
                out[m] = [
                    {"name": rec["names"][i], "summit_km": round(float(rec["dist"][i]), 1), "inside_published_zone": bool(rec["inside_pub"][i]), "minutes": round(float(rec["minutes"][i]), 1)}
                    for i in top
                ]
    return out


def run_backtest(log=print, out_path=None):
    ctx = datamod.load_context(open_only=False)
    facts = load_facts()
    text = facts_text(facts)
    stages = stage_definitions(facts)
    snapshot = datamod.DEFAULT_DATA_DIR / datamod.SNAPSHOT_NAME
    sirens = load_sirens(snapshot)
    for s in sirens:
        s["named_in_facts"] = named_in_facts(s, text)
    s2010 = shelters_2010(ctx, text)
    label_of = {cid: s["label"] for s in s2010 for cid in s["dataset_cand_ids"]}
    scorers = load_scorers()
    world = simulator.World(ctx, 99)
    rng = np.random.default_rng(BT_SEED)
    pool_sizes = [len(ctx.candidates) if p is None else p for p in POOL_SIZES]
    bronggang = next(s for s in sirens if s["name"] == CASE_STUDY_NAME)
    result = {
        "what_this_is": "Replay of the recorded 2010 Merapi exclusion-zone escalation against the trained rankers. It checks plausibility against recorded events. It is not validation against evacuee choices: no evacuee records were used.",
        "origins": "Real EWS siren locations from the dataset snapshot, used as proxies for villages. The facts file gives no village coordinates.",
        "people": PEOPLE,
        "mode": "auto",
        "stages": [],
        "shelters_2010": s2010,
        "pool_sizes": pool_sizes,
    }
    for stage in stages:
        entry = {k: stage[k] for k in ("id", "date", "level", "headline_km", "base_km", "radius_note")}
        entry["sectors"] = [{"bearing_from": lo, "bearing_to": hi, "radius_km": r} for lo, hi, r in stage["sectors"]]
        entry["shelters_2010_vs_zone"] = []
        for s in s2010:
            for cid in s["dataset_cand_ids"]:
                row = ctx.candidate(cid)
                ins, _, dist = zone_flags(stage, [row["lat"]], [row["lng"]])
                entry["shelters_2010_vs_zone"].append({"label": s["label"], "dataset_name": row["name"], "summit_km": round(float(dist[0]), 1), "inside_published_zone": bool(ins[0])})
        entry["pools"] = {}
        for pool_size in pool_sizes:
            inside_origins = []
            for s in sirens:
                ins, _, _ = zone_flags(stage, [s["lat"]], [s["lng"]])
                if ins[0]:
                    inside_origins.append(s)
            records = [evaluate_origin(ctx, world, stage, o, i, scorers, pool_size, rng) for i, o in enumerate(inside_origins)]
            named = [r for r, o in zip(records, inside_origins) if o["named_in_facts"]]
            block = {
                "all_origins_in_zone": summarise_stage(records, label_of, RANDOM_DRAWS, np.random.default_rng(BT_SEED)),
                "named_villages_in_zone": summarise_stage(named, label_of, RANDOM_DRAWS, np.random.default_rng(BT_SEED)),
            }
            block["case_study_bronggang"] = case_study(records, bronggang["id"])
            entry["pools"][str(pool_size)] = block
        result["stages"].append(entry)
        log("stage %s done" % stage["id"])
    result["named_origins"] = [{"name": s["name"], "address": s["address"], "matched_in_facts": s["named_in_facts"]} for s in sirens if s["named_in_facts"]]
    out_path = out_path or OUT_PATH
    out_path.parent.mkdir(parents=True, exist_ok=True)
    with open(out_path, "w", encoding="utf-8") as handle:
        json.dump(result, handle, indent=1)
    log(render_markdown(result))
    return result


def render_markdown(result):
    lines = []
    for stage in result["stages"]:
        for pool, block in stage["pools"].items():
            b = block["all_origins_in_zone"]
            lines.append("### %s (%s), pool %s, %d origins di dalam zona" % (stage["id"], stage["date"], pool, b["n_origins"]))
            lines.append("")
            lines.append("| Metode | Top-3 di zona terbit (%) | Top-1 di zona terbit (%) | Jarak puncak top-1, median (km) | Origin dengan shelter 2010 di top-3 (%) |")
            lines.append("| --- | --- | --- | --- | --- |")
            for m, r in b["methods"].items():
                lines.append(
                    "| %s | %s | %s | %s | %s |"
                    % (m, _f(r["top3_inside_published_pct"]), _f(r["top1_inside_published_pct"]), _f(r["top1_summit_km_median"]), _f(r["origins_with_2010_shelter_in_top3_pct"]))
                )
            lines.append("")
    return "\n".join(lines)


def _f(v):
    return "n/a" if v is None else "%.1f" % v
