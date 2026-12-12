from dataclasses import dataclass

import numpy as np

from . import features as feat
from . import geo, hazard, travel
from .data import krb_zone_of
from .constants import NEEDS, SUMMIT_LAT, SUMMIT_LNG

NEAR_POSKOS = 5
MIN_CANDIDATES = 5
MAX_CANDIDATES = 12
DIVERSE_POOL = 30
BACKEND_LIKE_SHARE = 0.70
PEDESTRIAN_SHARE = 0.30
HEADING_MISSING_SHARE = 0.40
HEIGHT_MISSING_SHARE = 0.05
NO_NEEDS_SHARE = 0.40
NEED_PROBABILITY = {
    "accessible": 0.10,
    "water": 0.20,
    "toilet": 0.15,
    "kitchen": 0.04,
    "power": 0.08,
    "medical": 0.10,
}
ORIGIN_MIX = (("flank", 0.55), ("uniform", 0.25), ("near_candidate", 0.20))


@dataclass(frozen=True)
class Scenario:
    scenario_id: str
    seed: int
    index: int
    origin_lat: float
    origin_lng: float
    origin_elevation_m: object
    origin_source: str
    mode: str
    people: int
    needs: tuple
    heading: object
    alert: hazard.AlertState
    closures: tuple
    candidate_ids: tuple
    candidate_mode: str


def scenario_rng(seed, index, stream=0):
    return np.random.default_rng([int(seed), int(index), int(stream)])


def _sample_origin(rng, ctx):
    names = [m[0] for m in ORIGIN_MIX]
    probs = np.array([m[1] for m in ORIGIN_MIX])
    kind = names[int(rng.choice(len(names), p=probs / probs.sum()))]
    bbox = ctx.bbox
    for _ in range(200):
        if kind == "flank":
            d_km = float(np.clip(rng.gamma(2.2, 3.6), 0.8, 40.0))
            lat, lng = geo.destination(SUMMIT_LAT, SUMMIT_LNG, float(rng.uniform(0, 360)), d_km * 1000.0)
        elif kind == "uniform":
            lat = float(rng.uniform(bbox[1], bbox[3]))
            lng = float(rng.uniform(bbox[0], bbox[2]))
        else:
            row = ctx.candidates.iloc[int(rng.integers(0, len(ctx.candidates)))]
            lat, lng = geo.destination(
                float(row["lat"]), float(row["lng"]), float(rng.uniform(0, 360)), float(rng.uniform(300.0, 2500.0))
            )
        if geo.in_bbox(bbox, lat, lng):
            return lat, lng, kind
    return (bbox[1] + bbox[3]) / 2, (bbox[0] + bbox[2]) / 2, "fallback"


def _sample_people(rng):
    if rng.random() < 0.04:
        return int(rng.integers(15, 61))
    return int(np.clip(1 + int(rng.lognormal(0.9, 0.95)), 1, 60))


def _sample_needs(rng):
    if rng.random() < NO_NEEDS_SHARE:
        return ()
    picked = tuple(n for n in NEEDS if rng.random() < NEED_PROBABILITY[n])
    return picked


def _sample_heading(rng, lat, lng):
    if rng.random() < HEADING_MISSING_SHARE:
        return None
    if rng.random() < 0.6:
        return float(rng.uniform(0.0, 360.0))
    away = geo.bearing_deg(SUMMIT_LAT, SUMMIT_LNG, lat, lng)
    return float((away + rng.normal(0.0, 35.0)) % 360.0)


def _crow_km(ctx, lat, lng):
    c = ctx.candidates
    return geo.haversine_m(lat, lng, c["lat"].to_numpy(), c["lng"].to_numpy()) / 1000.0


def _choose_candidates(rng, ctx, lat, lng):
    c = ctx.candidates
    crow = _crow_km(ctx, lat, lng)
    k = int(rng.integers(MIN_CANDIDATES, MAX_CANDIDATES + 1))
    k = min(k, len(c))
    if rng.random() < BACKEND_LIKE_SHARE:
        mode = "backend_like"
        order = np.argsort(crow, kind="stable")
        types = c["type"].to_numpy()
        krb = c["krb_zone"].to_numpy()
        ok = [i for i in order if krb[i] != 3]
        poskos = [i for i in ok if types[i] == "posko"][: min(NEAR_POSKOS, k)]
        others = [i for i in ok if types[i] != "posko"][: k - len(poskos)]
        picked = poskos + others
    else:
        mode = "diverse"
        pool = np.argsort(crow, kind="stable")[: max(DIVERSE_POOL, k)]
        picked = list(rng.choice(pool, size=k, replace=False))
    picked = [int(i) for i in picked]
    rng.shuffle(picked)
    return tuple(c["cand_id"].iloc[i] for i in picked), mode


def _sample_closures(rng, ctx, lat, lng, cand_ids):
    n = int(rng.choice([0, 1, 2, 3], p=[0.45, 0.30, 0.15, 0.10]))
    out = []
    for _ in range(n):
        if cand_ids and rng.random() < 0.55:
            row = ctx.candidate(cand_ids[int(rng.integers(0, len(cand_ids)))])
            t = float(rng.uniform(0.15, 0.85))
            p_lat = lat + (float(row["lat"]) - lat) * t
            p_lng = lng + (float(row["lng"]) - lng) * t
            p_lat, p_lng = geo.destination(p_lat, p_lng, float(rng.uniform(0, 360)), float(rng.uniform(0.0, 40.0)))
        else:
            p_lat, p_lng = geo.destination(
                SUMMIT_LAT, SUMMIT_LNG, float(rng.uniform(0, 360)), float(rng.uniform(1000.0, 20000.0))
            )
        if geo.in_bbox(ctx.bbox, p_lat, p_lng):
            out.append((float(p_lat), float(p_lng)))
    return tuple(out)


def generate_scenario(ctx, seed, index, radii=None):
    rng = scenario_rng(seed, index, 0)
    lat, lng, origin_source = _sample_origin(rng, ctx)
    mode = "pedestrian" if rng.random() < PEDESTRIAN_SHARE else "auto"
    people = _sample_people(rng)
    needs = _sample_needs(rng)
    heading = _sample_heading(rng, lat, lng)
    alert = hazard.sample_alert_state(rng, radii)
    cand_ids, cand_mode = _choose_candidates(rng, ctx, lat, lng)
    closures = _sample_closures(rng, ctx, lat, lng, cand_ids)
    elevation = None
    if ctx.dem is not None and rng.random() >= HEIGHT_MISSING_SHARE:
        elevation = ctx.dem.elevation(lat, lng)
    return Scenario(
        scenario_id="s%d-%06d" % (seed, index),
        seed=int(seed),
        index=int(index),
        origin_lat=float(lat),
        origin_lng=float(lng),
        origin_elevation_m=None if elevation is None else float(elevation),
        origin_source=origin_source,
        mode=mode,
        people=people,
        needs=needs,
        heading=heading,
        alert=alert,
        closures=closures,
        candidate_ids=cand_ids,
        candidate_mode=cand_mode,
    )


def generate_scenarios(ctx, n, seed, radii=None, start=0):
    return [generate_scenario(ctx, seed, start + i, radii) for i in range(n)]


def scenario_routes(ctx, sc):
    routes = {}
    for i, cand_id in enumerate(sc.candidate_ids):
        cand = ctx.candidate(cand_id)
        rng = scenario_rng(sc.seed, sc.index, 101 + i)
        routes[cand_id] = travel.estimate_route(
            (sc.origin_lat, sc.origin_lng),
            sc.origin_elevation_m,
            cand,
            sc.mode,
            sc.alert.level,
            sc.closures,
            ctx.krb3_rings,
            rng,
            ctx.road_cells,
        )
    return routes


def scenario_feature_rows(ctx, sc, routes=None):
    routes = routes or scenario_routes(ctx, sc)
    ahead = feat.hazard_ahead_km(ctx.krb3_rings, sc.origin_lat, sc.origin_lng, sc.heading)
    origin_zone = krb_zone_of(ctx.krb_rings, sc.origin_lat, sc.origin_lng)
    if origin_zone == 3:
        ahead = (feat.HEADING_HAZARD_KM, False)
    rows = []
    for cand_id in sc.candidate_ids:
        cand = ctx.candidate(cand_id)
        r = routes[cand_id]
        inp = feat.FeatureInput(
            origin_lat=sc.origin_lat,
            origin_lng=sc.origin_lng,
            origin_elevation_m=sc.origin_elevation_m,
            mode=sc.mode,
            people=sc.people,
            needs=sc.needs,
            heading=sc.heading,
            candidate=cand,
            route=feat.RouteFacts(r.duration_min, r.distance_km, r.avoids_hazards),
            hazard_ahead=ahead,
            origin_krb_zone=origin_zone,
            alert=sc.alert,
        )
        row = feat.build_row(inp)
        row["scenario_id"] = sc.scenario_id
        row["cand_id"] = cand_id
        rows.append(row)
    return rows
