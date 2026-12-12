import math
from dataclasses import dataclass

import numpy as np

from . import geo

DETOUR_BASE = 1.30
DETOUR_TERRAIN_MAX = 0.20
DETOUR_TERRAIN_SCALE_M = 500.0
DETOUR_NOISE_SIGMA = 0.06
PEDESTRIAN_SHORTCUT = 0.92
AUTO_SPEED_KMH = 30.0
AUTO_SLOPE_LOSS = 0.15
AUTO_SLOPE_GRADE = 0.08
AUTO_CONGESTION = {"waspada": 1.0, "siaga": 1.15, "awas": 1.4}
TOBLER_BASE_KMH = 6.0
TOBLER_PEDESTRIAN_CAP_KMH = 5.0
CLOSURE_HIT_M = 60.0
AVOID_ROUTE_EXISTS_PROB = 0.70
AVOID_DETOUR_RANGE = (1.15, 1.90)
DETOUR_EXPOSURE_FACTOR = 0.35


APPROXIMATIONS = {
    "detour_base": (DETOUR_BASE, "assumption", "Road length over straight line when road_cells is empty. Typical rural circuity is 1.2 to 1.4. The road_cells table is empty because the OSM source was never run."),
    "detour_terrain_max": (DETOUR_TERRAIN_MAX, "assumption", "Extra detour factor on steep ground, reached at 500 m elevation difference."),
    "detour_noise_sigma": (DETOUR_NOISE_SIGMA, "assumption", "Seeded log-normal spread of the detour factor per route."),
    "pedestrian_shortcut": (PEDESTRIAN_SHORTCUT, "assumption", "Pedestrians use footpaths, so their route is 8 percent shorter."),
    "auto_speed_kmh": (AUTO_SPEED_KMH, "sourced_unverified", "30 km/h from a Merapi agent-based study (merapi_facts.json s2, medium confidence)."),
    "auto_slope_loss": (AUTO_SLOPE_LOSS, "assumption", "Speed lost on a grade of 8 percent or more."),
    "auto_congestion": (AUTO_CONGESTION, "assumption", "Traffic slowdown per alert level, evacuation jams."),
    "tobler_base_kmh": (TOBLER_BASE_KMH, "sourced_unverified", "Tobler hiking function 6 exp(-3.5 |grade + 0.05|), capped at 5 km/h and multiplied by 0.9. Transfer to volcanic evacuation is untested (merapi_facts.json s1)."),
    "closure_hit_m": (CLOSURE_HIT_M, "assumption", "A closure blocks the straight path when it lies within this distance of it. The backend closure box is about 90 m wide."),
    "avoid_route_exists_prob": (AVOID_ROUTE_EXISTS_PROB, "assumption", "Chance that a route avoiding KRB III and closures exists when the straight path crosses them. Real answer comes from Valhalla."),
    "avoid_detour_range": (AVOID_DETOUR_RANGE, "assumption", "Time and distance stretch of an avoiding route."),
    "detour_exposure_factor": (DETOUR_EXPOSURE_FACTOR, "assumption", "Share of straight-line zone exposure kept by an avoiding route."),
}


@dataclass(frozen=True)
class RouteEstimate:
    duration_min: float
    distance_km: float
    avoids_hazards: bool
    detoured: bool
    blocked_by_closure: bool
    crosses_krb3: bool
    origin_in_krb3: bool
    exposure_factor: float
    straight_km: float
    detour_source: str


def road_density_detour(road_cells, lat, lng):
    if road_cells is None or len(road_cells) == 0:
        return None
    d = np.hypot(road_cells["lat"].to_numpy() - lat, (road_cells["lng"].to_numpy() - lng) * math.cos(math.radians(lat)))
    idx = int(np.argmin(d))
    if d[idx] > 0.1:
        return None
    count = float(road_cells["road_count"].to_numpy()[idx])
    return 1.18 + 0.5 * math.exp(-count / 400.0)


def detour_factor(lat, lng, elevation_gain_abs_m, rng, road_cells=None):
    from_roads = road_density_detour(road_cells, lat, lng)
    if from_roads is not None:
        base, source = from_roads, "road_cells"
    else:
        terrain = DETOUR_TERRAIN_MAX * min(1.0, elevation_gain_abs_m / DETOUR_TERRAIN_SCALE_M)
        base, source = DETOUR_BASE + terrain, "prior"
    return base * float(math.exp(rng.normal(0.0, DETOUR_NOISE_SIGMA))), source


def tobler_kmh(grade):
    return TOBLER_BASE_KMH * math.exp(-3.5 * abs(grade + 0.05))


def travel_minutes(road_km, mode, grade, alert_level):
    if road_km <= 0:
        return 0.0
    if mode == "pedestrian":
        speed = min(TOBLER_PEDESTRIAN_CAP_KMH, tobler_kmh(grade)) * 0.9
    else:
        slope_loss = AUTO_SLOPE_LOSS * min(1.0, abs(grade) / AUTO_SLOPE_GRADE)
        speed = AUTO_SPEED_KMH * (1.0 - slope_loss) / AUTO_CONGESTION[alert_level]
    return road_km / max(speed, 0.5) * 60.0


def estimate_route(origin, origin_elev, cand, mode, alert_level, closures, krb3_rings, rng, road_cells=None):
    o_lat, o_lng = origin
    c_lat, c_lng = float(cand["lat"]), float(cand["lng"])
    straight_m = geo.haversine_m(o_lat, o_lng, c_lat, c_lng)
    c_elev = cand["elevation_m"]
    if origin_elev is None or c_elev is None or (isinstance(c_elev, float) and math.isnan(c_elev)):
        d_elev = 0.0
    else:
        d_elev = float(c_elev) - float(origin_elev)
    factor, source = detour_factor(o_lat, o_lng, abs(d_elev), rng, road_cells)
    if mode == "pedestrian":
        factor *= PEDESTRIAN_SHORTCUT
    road_m = max(straight_m, 1.0) * factor
    grade = d_elev / road_m
    base_min = travel_minutes(road_m / 1000.0, mode, grade, alert_level)

    lats, lngs = geo.sample_path(o_lat, o_lng, c_lat, c_lng)
    origin_in = bool(krb3_rings) and geo.point_in_any(krb3_rings, o_lat, o_lng)
    crosses = bool(krb3_rings) and bool(geo.points_in_any(krb3_rings, lats, lngs).any())
    blocked = any(
        geo.min_distance_to_path_m(o_lat, o_lng, c_lat, c_lng, p[0], p[1]) <= CLOSURE_HIT_M for p in closures
    )
    exposure_factor = 1.0
    detoured = False
    avoids = True
    minutes = base_min
    distance_km = road_m / 1000.0
    if origin_in:
        avoids = False
    elif crosses or blocked:
        exists = rng.random() < AVOID_ROUTE_EXISTS_PROB
        stretch = float(rng.uniform(*AVOID_DETOUR_RANGE))
        if exists:
            minutes = base_min * stretch
            distance_km = distance_km * stretch
            detoured = True
            exposure_factor = DETOUR_EXPOSURE_FACTOR
        else:
            avoids = False
    return RouteEstimate(
        duration_min=float(minutes),
        distance_km=float(distance_km),
        avoids_hazards=bool(avoids),
        detoured=detoured,
        blocked_by_closure=bool(blocked),
        crosses_krb3=bool(crosses),
        origin_in_krb3=bool(origin_in),
        exposure_factor=exposure_factor,
        straight_km=straight_m / 1000.0,
        detour_source=source,
    )
