import math
from dataclasses import dataclass, field

import numpy as np

from . import geo
from .constants import (
    CRITICAL_NEEDS,
    HAZARD_MAX_STEPS,
    HAZARD_SAMPLE_M,
    HEADING_HAZARD_CONE_DEG,
    HEADING_HAZARD_KM,
    HEADING_MIN_DISTANCE_M,
    SUMMIT_LAT,
    SUMMIT_LNG,
)


@dataclass(frozen=True)
class FeatureSpec:
    name: str
    group: str
    requires: tuple
    description: str


CORE = "core"
EXTRA = "extra"

FEATURES = (
    FeatureSpec("duration_min", CORE, (), "Travel minutes from the router (Features.DurationMin)."),
    FeatureSpec("distance_km", CORE, (), "Route distance in km (Option.DistanceM / 1000)."),
    FeatureSpec("mode_pedestrian", CORE, (), "1 when the mode is pedestrian, 0 for auto."),
    FeatureSpec("avoids_hazards", CORE, (), "1 when the route avoids KRB III and reported closures (Features.AvoidsHazards)."),
    FeatureSpec("type_posko", CORE, (), "One-hot destination type posko."),
    FeatureSpec("type_shelter", CORE, (), "One-hot destination type shelter."),
    FeatureSpec("type_assembly_point", CORE, (), "One-hot destination type assembly_point."),
    FeatureSpec("capacity", CORE, (), "Recorded capacity, 0 when unknown (Features.Capacity)."),
    FeatureSpec("capacity_known", CORE, (), "1 when capacity is greater than 0."),
    FeatureSpec("people", CORE, (), "Group size (Features.People)."),
    FeatureSpec("capacity_over_people", CORE, (), "capacity / people, -1 when either is unknown. Derived from two core features."),
    FeatureSpec("capacity_shortfall", CORE, (), "max(0, 1 - capacity / people), 0 when unknown. Derived from two core features."),
    FeatureSpec("needs_count", CORE, (), "Number of needs the group declared."),
    FeatureSpec("needs_met", CORE, (), "Needs found in the recorded facilities (len(NeedsMet))."),
    FeatureSpec("missing_critical", CORE, (), "Missing accessible or medical needs (Features.MissingCritical)."),
    FeatureSpec("missing_other", CORE, (), "Other missing needs (Features.MissingOther)."),
    FeatureSpec("facilities_unknown", CORE, (), "1 when needs exist but the shelter lists no facilities (Features.FacilitiesUnknown)."),
    FeatureSpec("facilities_count", CORE, (), "Number of recorded facilities on the shelter."),
    FeatureSpec("has_heading", CORE, (), "1 when a heading exists and the shelter is at least 30 m away (Features.HasHeading)."),
    FeatureSpec("heading_diff_deg", CORE, (), "Angle between the heading and the bearing to the shelter, 0 when no heading."),
    FeatureSpec("has_hazard_ahead", CORE, (), "1 when KRB III lies within 3 km inside a 45 degree cone of the heading (hazardAhead)."),
    FeatureSpec("hazard_ahead_km", CORE, (), "Distance to that hazard ahead, 3.0 when none."),
    FeatureSpec("has_height", CORE, (), "1 when both origin and shelter heights are known (Features.HasHeight)."),
    FeatureSpec("height_gain_m", CORE, (), "Shelter height minus origin height, 0 when unknown (Features.HeightGainM)."),
    FeatureSpec("summit_km", EXTRA, ("volcano_point",), "Distance from the shelter to the Merapi summit. One haversine per shelter."),
    FeatureSpec("origin_summit_km", EXTRA, ("volcano_point",), "Distance from the origin to the Merapi summit."),
    FeatureSpec("krb_zone", EXTRA, ("krb_polygons",), "Deepest KRB zone (0 to 3) containing the shelter. Precomputable per shelter."),
    FeatureSpec("origin_krb_zone", EXTRA, ("krb_polygons",), "Deepest KRB zone (0 to 3) containing the origin."),
    FeatureSpec("shelter_elevation_m", EXTRA, ("shelter_elevation",), "Shelter elevation. Already fetched for the height gain."),
    FeatureSpec("shelter_slope_deg", EXTRA, ("precomputed_slope",), "DEM slope at the shelter, would be stored in the region pack."),
    FeatureSpec("capacity_suspect_default", EXTRA, (), "1 when the recorded capacity equals 300, which the dataset treats as a probable default."),
    FeatureSpec("alert_level", EXTRA, ("alert_feed",), "Merapi alert level index 0 waspada, 1 siaga, 2 awas. The backend has no alert level today."),
    FeatureSpec("exclusion_radius_km", EXTRA, ("alert_feed",), "Published exclusion radius for the current alert level."),
    FeatureSpec("shelter_margin_km", EXTRA, ("alert_feed", "volcano_point"), "Shelter distance to summit minus exclusion radius, positive means outside."),
    FeatureSpec("shelter_next_margin_km", EXTRA, ("alert_feed", "volcano_point"), "Same against the next-level radius."),
    FeatureSpec("origin_margin_km", EXTRA, ("alert_feed", "volcano_point"), "Origin distance to summit minus exclusion radius."),
    FeatureSpec("shelter_inside_zone", EXTRA, ("alert_feed", "volcano_point"), "1 when the shelter lies inside the current exclusion radius (shelter_margin_km below 0)."),
    FeatureSpec("shelter_depth_km", EXTRA, ("alert_feed", "volcano_point"), "How far inside the current exclusion radius the shelter lies, max(0, -shelter_margin_km). Hinge so a linear model can use the alert level."),
    FeatureSpec("shelter_next_depth_km", EXTRA, ("alert_feed", "volcano_point"), "How far inside the next-level exclusion radius the shelter lies, max(0, -shelter_next_margin_km)."),
)

FEATURE_NAMES = tuple(f.name for f in FEATURES)
CORE_FEATURE_NAMES = tuple(f.name for f in FEATURES if f.group == CORE)
EXTRA_FEATURE_NAMES = tuple(f.name for f in FEATURES if f.group == EXTRA)


def feature_list(include_extra=True):
    return [f for f in FEATURES if include_extra or f.group == CORE]


def feature_names(include_extra=True):
    return [f.name for f in feature_list(include_extra)]


@dataclass(frozen=True)
class RouteFacts:
    duration_min: float
    distance_km: float
    avoids_hazards: bool


@dataclass(frozen=True)
class FeatureInput:
    origin_lat: float
    origin_lng: float
    origin_elevation_m: object
    mode: str
    people: int
    needs: tuple
    heading: object
    candidate: dict
    route: RouteFacts
    hazard_ahead: tuple
    origin_krb_zone: int = 0
    alert: object = None
    extra: dict = field(default_factory=dict)


def match_needs(facilities, needs):
    have = {str(f).strip().lower() for f in facilities}
    met, missing, critical, other = [], [], 0, 0
    for need in needs:
        if need in have:
            met.append(need)
            continue
        missing.append(need)
        if need in CRITICAL_NEEDS:
            critical += 1
        else:
            other += 1
    return met, missing, critical, other


def height_features(origin_elevation_m, shelter_elevation_m):
    if origin_elevation_m is None or shelter_elevation_m is None:
        return False, 0.0
    if isinstance(shelter_elevation_m, float) and math.isnan(shelter_elevation_m):
        return False, 0.0
    return True, float(shelter_elevation_m) - float(origin_elevation_m)


def heading_features(origin_lat, origin_lng, lat, lng, heading):
    if heading is None:
        return False, 0.0
    if geo.haversine_m(origin_lat, origin_lng, lat, lng) < HEADING_MIN_DISTANCE_M:
        return False, 0.0
    brg = geo.bearing_deg(origin_lat, origin_lng, lat, lng)
    return True, float(geo.angle_diff_deg(brg, heading))


def hazard_ahead_km(rings, origin_lat, origin_lng, heading):
    limit_m = HEADING_HAZARD_KM * 1000.0
    best_m = None
    if heading is None:
        return HEADING_HAZARD_KM, False
    for ring in rings:
        ring = np.asarray(ring, dtype=float)
        a = ring
        b = np.roll(ring, -1, axis=0)
        len_m = geo.haversine_m(a[:, 1], a[:, 0], b[:, 1], b[:, 0])
        mid_m = geo.haversine_m(origin_lat, origin_lng, (a[:, 1] + b[:, 1]) / 2, (a[:, 0] + b[:, 0]) / 2)
        keep = np.nonzero(mid_m - len_m / 2 <= limit_m)[0]
        for i in keep:
            steps = int(min(max(math.ceil(len_m[i] / HAZARD_SAMPLE_M), 1), HAZARD_MAX_STEPS))
            t = np.linspace(0.0, 1.0, steps + 1)
            p_lat = a[i, 1] + (b[i, 1] - a[i, 1]) * t
            p_lng = a[i, 0] + (b[i, 0] - a[i, 0]) * t
            m = geo.haversine_m(origin_lat, origin_lng, p_lat, p_lng)
            brg = geo.bearing_deg(origin_lat, origin_lng, p_lat, p_lng)
            ok = (m <= limit_m) & (m >= 1.0) & (geo.angle_diff_deg(brg, heading) <= HEADING_HAZARD_CONE_DEG)
            if ok.any():
                nearest = float(m[ok].min())
                if best_m is None or nearest < best_m:
                    best_m = nearest
    if best_m is None:
        return HEADING_HAZARD_KM, False
    return best_m / 1000.0, True


def build_row(inp):
    c = inp.candidate
    facilities = list(c["facilities"])
    capacity = int(c["capacity"])
    people = int(inp.people)
    needs = tuple(inp.needs)
    if needs and not facilities:
        met, missing, critical, other = [], [], 0, 0
        unknown = True
    else:
        met, missing, critical, other = match_needs(facilities, needs)
        unknown = False
    has_height, gain = height_features(inp.origin_elevation_m, c["elevation_m"])
    has_heading, diff = heading_features(inp.origin_lat, inp.origin_lng, float(c["lat"]), float(c["lng"]), inp.heading)
    ahead_km, has_ahead = inp.hazard_ahead
    row = {
        "duration_min": float(inp.route.duration_min),
        "distance_km": float(inp.route.distance_km),
        "mode_pedestrian": 1.0 if inp.mode == "pedestrian" else 0.0,
        "avoids_hazards": 1.0 if inp.route.avoids_hazards else 0.0,
        "type_posko": 1.0 if c["type"] == "posko" else 0.0,
        "type_shelter": 1.0 if c["type"] == "shelter" else 0.0,
        "type_assembly_point": 1.0 if c["type"] == "assembly_point" else 0.0,
        "capacity": float(capacity),
        "capacity_known": 1.0 if capacity > 0 else 0.0,
        "people": float(people),
        "capacity_over_people": capacity / people if capacity > 0 and people > 0 else -1.0,
        "capacity_shortfall": max(0.0, 1.0 - capacity / people) if capacity > 0 and people > 0 else 0.0,
        "needs_count": float(len(needs)),
        "needs_met": float(len(met)),
        "missing_critical": float(critical),
        "missing_other": float(other),
        "facilities_unknown": 1.0 if unknown else 0.0,
        "facilities_count": float(len(facilities)),
        "has_heading": 1.0 if has_heading else 0.0,
        "heading_diff_deg": diff,
        "has_hazard_ahead": 1.0 if (has_ahead and inp.heading is not None) else 0.0,
        "hazard_ahead_km": float(ahead_km) if (has_ahead and inp.heading is not None) else HEADING_HAZARD_KM,
        "has_height": 1.0 if has_height else 0.0,
        "height_gain_m": gain,
    }
    lat, lng = float(c["lat"]), float(c["lng"])
    summit_km = geo.haversine_m(SUMMIT_LAT, SUMMIT_LNG, lat, lng) / 1000.0
    origin_summit_km = geo.haversine_m(SUMMIT_LAT, SUMMIT_LNG, inp.origin_lat, inp.origin_lng) / 1000.0
    elev = c["elevation_m"]
    slope = c["slope_deg"]
    row.update(
        {
            "summit_km": summit_km,
            "origin_summit_km": origin_summit_km,
            "krb_zone": float(c["krb_zone"]),
            "origin_krb_zone": float(inp.origin_krb_zone),
            "shelter_elevation_m": float("nan") if elev is None else float(elev),
            "shelter_slope_deg": float("nan") if slope is None else float(slope),
            "capacity_suspect_default": 1.0 if capacity == 300 else 0.0,
        }
    )
    if inp.alert is not None:
        row.update(
            {
                "alert_level": float(inp.alert.index),
                "exclusion_radius_km": float(inp.alert.current_km),
                "shelter_margin_km": summit_km - inp.alert.current_km,
                "shelter_next_margin_km": summit_km - inp.alert.next_km,
                "origin_margin_km": origin_summit_km - inp.alert.current_km,
                "shelter_inside_zone": 1.0 if summit_km < inp.alert.current_km else 0.0,
                "shelter_depth_km": max(0.0, inp.alert.current_km - summit_km),
                "shelter_next_depth_km": max(0.0, inp.alert.next_km - summit_km),
            }
        )
    else:
        for name in (
            "alert_level",
            "exclusion_radius_km",
            "shelter_margin_km",
            "shelter_next_margin_km",
            "origin_margin_km",
            "shelter_inside_zone",
            "shelter_depth_km",
            "shelter_next_depth_km",
        ):
            row[name] = float("nan")
    return row
