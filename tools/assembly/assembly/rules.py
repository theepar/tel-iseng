from . import zones
from .config import KIND_TABLE
from .features import reach_for

REJECT_ORDER = (
    "summit_exclusion",
    "pdc_river_corridor",
    "in_lahar_river_buffer",
    "in_river_buffer",
    "slope_too_steep",
    "centroid_outside_polygon",
    "area_below_min",
    "area_above_max",
    "kind_area_required",
    "no_demand_nearby",
    "no_road_access",
)


def reject_reasons(params, cand, f):
    out = []
    if f["summit_dist_m"] < zones.exclusion_radius_m(params, f["summit_bearing_deg"]):
        out.append("summit_exclusion")
    ld = f["lahar_river_dist_m"]
    if ld is not None:
        if ld < params["pdc_corridor_buffer_m"] and f["summit_dist_m"] <= reach_for(params, f["lahar_river_token"]):
            out.append("pdc_river_corridor")
        if ld < params["lahar_river_buffer_hard_m"]:
            out.append("in_lahar_river_buffer")
    rd = f["river_dist_m"]
    if rd is not None and rd < params["river_buffer_hard_m"]:
        out.append("in_river_buffer")
    if f["slope_deg"] is not None and f["slope_deg"] >= params["slope_reject_deg"]:
        out.append("slope_too_steep")
    if cand["centroid_inside"] is False:
        out.append("centroid_outside_polygon")
    if not cand["source_tag"]:
        area = f["area_m2"]
        footprint = cand["covered"]
        floor = params["footprint_min_m2"] if footprint else params["area_min_m2"]
        if area is not None and area < floor:
            out.append("area_below_min")
        if area is not None and area > params["area_max_m2"]:
            out.append("area_above_max")
        row = KIND_TABLE[cand["kind"]]
        kind_min = row["min_footprint"] if footprint else row["min_ground"]
        if kind_min is not None and (area is None or area < kind_min):
            out.append("kind_area_required")
        if f["buildings_near"] < params["demand_min_buildings"]:
            out.append("no_demand_nearby")
        rdist = f["road_dist_m"]
        if rdist is None or rdist > params["road_max_m"]:
            out.append("no_road_access")
    return out


def primary_reason(reasons):
    for code in REJECT_ORDER:
        if code in reasons:
            return code
    return None
