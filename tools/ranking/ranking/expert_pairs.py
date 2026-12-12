import argparse
import csv
import math
from pathlib import Path

import numpy as np

from . import data, hazard, rulebased, scenarios, simulator

PAIR_SEED = 20261212
POOL_SCENARIOS = 8000
N_PAIRS = 80
MIN_MARGIN = 1.5
MAX_TRAVEL_MIN = 120.0

NEED_TEXT = {
    "accessible": "akses ramah disabilitas dan lansia",
    "water": "air bersih",
    "toilet": "toilet",
    "kitchen": "dapur umum",
    "power": "listrik",
    "medical": "layanan medis",
}
TYPE_TEXT = {"posko": "posko", "shelter": "barak pengungsian", "assembly_point": "titik kumpul"}
LEVEL_TEXT = {"waspada": "Waspada", "siaga": "Siaga", "awas": "Awas"}
MODE_TEXT = {"auto": "berkendara", "pedestrian": "berjalan kaki"}
COMPASS = ["utara", "timur laut", "timur", "tenggara", "selatan", "barat daya", "barat", "barat laut"]
REASON_ORDER = ["shelter_hazard", "route_hazard", "unmet_needs", "crowding", "delay"]
REASON_TEXT = {
    "shelter_hazard": "lokasi dekat atau di dalam zona bahaya",
    "route_hazard": "rute melewati zona bahaya",
    "unmet_needs": "kebutuhan rombongan",
    "crowding": "kapasitas dan keramaian",
    "delay": "waktu tempuh dan fasilitas",
}

COLUMNS = [
    "pair_id",
    "scenario_id",
    "scenario_text",
    "a_cand_id",
    "a_name",
    "a_type",
    "a_travel_min",
    "a_distance_km",
    "a_route",
    "a_route_in_zone",
    "a_capacity",
    "a_facilities",
    "a_elevation_m",
    "a_summit_km",
    "a_krb_zone",
    "a_zone_status",
    "b_cand_id",
    "b_name",
    "b_type",
    "b_travel_min",
    "b_distance_km",
    "b_route",
    "b_route_in_zone",
    "b_capacity",
    "b_facilities",
    "b_elevation_m",
    "b_summit_km",
    "b_krb_zone",
    "b_zone_status",
    "choice",
    "confidence",
    "rater_id",
]

FACILITY_TEXT = {"water": "air", "toilet": "toilet", "power": "listrik", "kitchen": "dapur", "accessible": "akses disabilitas", "medical": "medis"}


def _fmt(value, digits=1):
    return ("%." + str(digits) + "f") % value


def _compass(deg):
    return COMPASS[int(((deg % 360) + 22.5) // 45) % 8]


def scenario_text(sc, ctx):
    d_km, brg = hazard.summit_polar(sc.origin_lat, sc.origin_lng)
    parts = [
        "Merapi berstatus %s. Zona bahaya saat ini radius %s km dari puncak, dan bisa diperluas hingga %s km."
        % (LEVEL_TEXT[sc.alert.level], _fmt(sc.alert.current_km, 0), _fmt(sc.alert.next_km, 0))
    ]
    place = "Rombongan %d orang, %s, berada %s km di arah %s dari puncak" % (sc.people, MODE_TEXT[sc.mode], _fmt(d_km), _compass(brg))
    if sc.origin_elevation_m is not None:
        place += " (ketinggian sekitar %d m)" % round(sc.origin_elevation_m)
    parts.append(place + ".")
    if sc.needs:
        parts.append("Kebutuhan rombongan: " + ", ".join(NEED_TEXT[n] for n in sc.needs) + ".")
    else:
        parts.append("Tidak ada kebutuhan khusus.")
    if sc.heading is not None:
        parts.append("Mereka sedang bergerak ke arah %s." % _compass(sc.heading))
    else:
        parts.append("Arah gerak tidak diketahui.")
    if sc.closures:
        parts.append("%d titik jalan dilaporkan tertutup di sekitar wilayah ini." % len(sc.closures))
    parts.append("Pertanyaan: tujuan mana yang lebih tepat direkomendasikan untuk rombongan ini?")
    return " ".join(parts)


def route_text(route):
    if route.origin_in_krb3:
        return "posisi awal di dalam KRB III, tidak ada rute yang menghindarinya"
    if route.avoids_hazards:
        text = "menghindari KRB III dan jalan tertutup"
        if route.detoured:
            text += " lewat jalan memutar"
        return text
    if route.crosses_krb3 and route.blocked_by_closure:
        return "melewati KRB III dan jalan tertutup"
    if route.crosses_krb3:
        return "melewati KRB III"
    return "melewati jalan tertutup"


def route_zone_text(sc, cand, route):
    now, nxt = simulator.route_exposure(sc.alert, sc.origin_lat, sc.origin_lng, float(cand["lat"]), float(cand["lng"]))
    now *= route.exposure_factor
    nxt *= route.exposure_factor
    return "perkiraan %d persen jalur di dalam zona saat ini dan %d persen di zona berikutnya" % (round(now * 100), round(nxt * 100))


def zone_status(sc, cand):
    d_km, _ = hazard.summit_polar(float(cand["lat"]), float(cand["lng"]))
    cur, nxt = sc.alert.current_km, sc.alert.next_km
    if d_km < cur:
        return "di dalam zona bahaya saat ini (%s km dari puncak, batas %s km)" % (_fmt(d_km), _fmt(cur, 0))
    if d_km < nxt:
        return "di luar zona saat ini tetapi di dalam zona berikutnya (%s km dari puncak, batas %s km)" % (_fmt(d_km), _fmt(nxt, 0))
    return "di luar kedua zona (%s km dari puncak)" % _fmt(d_km)


def candidate_columns(prefix, sc, cand, route):
    capacity = int(cand["capacity"])
    facilities = ", ".join(FACILITY_TEXT[f] for f in cand["facilities"]) if cand["facilities"] else (
        "tidak tercatat" if not cand["facilities_known"] else "tidak ada yang tercatat"
    )
    elev = cand["elevation_m"]
    return {
        prefix + "cand_id": cand["cand_id"],
        prefix + "name": cand["name"],
        prefix + "type": TYPE_TEXT[cand["type"]],
        prefix + "travel_min": _fmt(route.duration_min, 0),
        prefix + "distance_km": _fmt(route.distance_km),
        prefix + "route": route_text(route),
        prefix + "route_in_zone": route_zone_text(sc, cand, route),
        prefix + "capacity": ("%d orang (belum terverifikasi)" % capacity) if capacity > 0 else "tidak diketahui",
        prefix + "facilities": facilities,
        prefix + "elevation_m": "" if elev is None or (isinstance(elev, float) and math.isnan(elev)) else str(int(round(elev))),
        prefix + "summit_km": _fmt(float(cand["summit_km"])),
        prefix + "krb_zone": _krb_label(cand["krb_zone"]),
        prefix + "zone_status": zone_status(sc, cand),
    }


def _krb_label(zone):
    return {0: "di luar KRB", 1: "KRB I", 2: "KRB II", 3: "KRB III"}[int(zone)]


def dominant_reason(comp_a, comp_b):
    diffs = {}
    for name in ("shelter_hazard", "route_hazard", "unmet_needs", "crowding"):
        diffs[name] = abs(comp_a[name] - comp_b[name])
    diffs["delay"] = abs((comp_a["delay"] - comp_a["comfort"]) - (comp_b["delay"] - comp_b["comfort"]))
    return max(diffs, key=diffs.get)


def collect_disagreements(ctx, world, scenario_list):
    pool = []
    for sc in scenario_list:
        routes = scenarios.scenario_routes(ctx, sc)
        rows = scenarios.scenario_feature_rows(ctx, sc, routes)
        outcomes = simulator.expected_scenario(ctx, world, sc, routes)
        best = None
        for i in range(len(rows)):
            for j in range(i + 1, len(rows)):
                if rows[i]["duration_min"] > MAX_TRAVEL_MIN or rows[j]["duration_min"] > MAX_TRAVEL_MIN:
                    continue
                pref = rulebased.prefers(rows[i], rows[j])
                if pref == 0:
                    continue
                margin = outcomes[i].utility_clean - outcomes[j].utility_clean
                sim_pref = -1 if margin > 0 else 1
                if sim_pref == pref or abs(margin) < MIN_MARGIN:
                    continue
                score = math.log1p(abs(margin))
                if best is None or score > best["score"]:
                    reason = dominant_reason(outcomes[i].components, outcomes[j].components)
                    best = {
                        "scenario": sc,
                        "i": i,
                        "j": j,
                        "margin": abs(margin),
                        "score": score,
                        "sim_prefers_i": margin > 0,
                        "reason": reason,
                        "routes": routes,
                    }
        if best is not None:
            pool.append(best)
    return pool


def select_pairs(pool, n_pairs=N_PAIRS):
    by_reason = {r: sorted([p for p in pool if p["reason"] == r], key=lambda p: -p["score"]) for r in REASON_ORDER}
    by_reason = {r: v for r, v in by_reason.items() if v}
    chosen = []
    cursor = {r: 0 for r in by_reason}
    used_levels = {}
    while len(chosen) < n_pairs and any(cursor[r] < len(by_reason[r]) for r in by_reason):
        for reason in list(by_reason):
            if len(chosen) >= n_pairs:
                break
            options = by_reason[reason]
            while cursor[reason] < len(options):
                cand = options[cursor[reason]]
                cursor[reason] += 1
                level = cand["scenario"].alert.level
                if used_levels.get((reason, level), 0) >= math.ceil(n_pairs / (len(by_reason) * 3)) + 1:
                    continue
                used_levels[(reason, level)] = used_levels.get((reason, level), 0) + 1
                chosen.append(cand)
                break
    if len(chosen) < n_pairs:
        taken = {id(c) for c in chosen}
        rest = sorted([p for p in pool if id(p) not in taken], key=lambda p: -p["score"])
        chosen.extend(rest[: n_pairs - len(chosen)])
    return chosen


def build_pairs(ctx, world, pool_size=POOL_SCENARIOS, n_pairs=N_PAIRS, seed=PAIR_SEED):
    radii, _ = hazard.load_radii()
    scs = scenarios.generate_scenarios(ctx, pool_size, seed, radii)
    pool = collect_disagreements(ctx, world, scs)
    chosen = select_pairs(pool, n_pairs)
    rng = np.random.default_rng([seed, 4242])
    rng.shuffle(chosen)
    flips = [True] * (len(chosen) // 2) + [False] * (len(chosen) - len(chosen) // 2)
    flips = [bool(x) for x in rng.permutation(flips)]
    rows, keys = [], []
    for n, item in enumerate(chosen, start=1):
        sc = item["scenario"]
        swap = flips[n - 1]
        first, second = (item["j"], item["i"]) if swap else (item["i"], item["j"])
        cand_a = ctx.candidate(sc.candidate_ids[first])
        cand_b = ctx.candidate(sc.candidate_ids[second])
        row = {"pair_id": "P%03d" % n, "scenario_id": sc.scenario_id, "scenario_text": scenario_text(sc, ctx)}
        row.update(candidate_columns("a_", sc, cand_a, item["routes"][cand_a["cand_id"]]))
        row.update(candidate_columns("b_", sc, cand_b, item["routes"][cand_b["cand_id"]]))
        row["choice"] = ""
        row["confidence"] = ""
        row["rater_id"] = ""
        rows.append(row)
        sim_first = item["sim_prefers_i"] != swap
        keys.append(
            {
                "pair_id": row["pair_id"],
                "scenario_id": sc.scenario_id,
                "sim_prefers": "A" if sim_first else "B",
                "rule_prefers": "B" if sim_first else "A",
                "sim_margin": round(item["margin"], 3),
                "reason": item["reason"],
                "alert": sc.alert.level,
                "generator_seed": seed,
            }
        )
    return rows, keys


def write_csv(path, rows, columns):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "w", newline="", encoding="utf-8-sig") as handle:
        writer = csv.DictWriter(handle, fieldnames=columns)
        writer.writeheader()
        for row in rows:
            writer.writerow(row)


def main(argv=None):
    parser = argparse.ArgumentParser(prog="ranking.expert_pairs")
    parser.add_argument("--out", default=str(data.PACKAGE_ROOT / "expert" / "pairs.csv"))
    parser.add_argument("--key-out", default=str(data.DEFAULT_DATA_DIR / "pairs_key.csv"))
    parser.add_argument("--pool", type=int, default=POOL_SCENARIOS)
    parser.add_argument("--pairs", type=int, default=N_PAIRS)
    parser.add_argument("--seed", type=int, default=PAIR_SEED)
    args = parser.parse_args(argv)
    ctx = data.load_context()
    world = simulator.World(ctx, args.seed)
    rows, keys = build_pairs(ctx, world, args.pool, args.pairs, args.seed)
    write_csv(args.out, rows, COLUMNS)
    key_cols = ["pair_id", "scenario_id", "sim_prefers", "rule_prefers", "sim_margin", "reason", "alert", "generator_seed"]
    write_csv(args.key_out, keys, key_cols)
    print("pairs", len(rows), "->", args.out)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
