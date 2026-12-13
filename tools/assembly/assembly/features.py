import math

from . import config, zones
from .geo import PointIndex, haversine_m


class Context:
    def __init__(self, params, proj, terrain, scan, summit, hospitals, named):
        self.params = params
        self.proj = proj
        self.terrain = terrain
        self.scan = scan
        self.summit = summit
        self.hospitals = hospitals
        self.named = named


def find_summit(db_places, bbox):
    token = config.VOLCANO_NAME_TOKEN
    found = []
    for place in db_places:
        if place["kind"] != "volcano":
            continue
        name = (place["name"] or "").lower()
        if token not in name:
            continue
        if not (bbox[0] <= place["lng"] <= bbox[2] and bbox[1] <= place["lat"] <= bbox[3]):
            continue
        found.append(place)
    if not found:
        raise ValueError("no OSM volcano node named %s inside the bbox" % token)
    found.sort(key=lambda p: (-(p["elevation_m"] or 0), p["id"]))
    place = found[0]
    ref = config.VOLCANO_SANITY
    offset = haversine_m(place["lat"], place["lng"], ref["lat"], ref["lng"])
    if offset > ref["tolerance_m"]:
        raise ValueError("volcano node %s is %.0f m from the expected summit, refusing" % (place["id"], offset))
    return {"id": place["id"], "name": place["name"], "lat": place["lat"], "lng": place["lng"], "elevation_m": place["elevation_m"], "check_offset_m": round(offset, 1)}


def build_context(params, proj, terrain, scan, db_places, summit):
    x, y = proj.forward(summit["lat"], summit["lng"])
    summit = dict(summit)
    summit["x"] = x
    summit["y"] = y
    hospitals = PointIndex(1000.0)
    named = PointIndex(250.0)
    for place in db_places:
        px, py = proj.forward(place["lat"], place["lng"])
        if place["kind"] in config.DB_INFO_KINDS:
            hospitals.add(px, py, place["id"])
        if place["name"] and place["kind"] not in ("volcano",):
            named.add(px, py, (place["id"], place["name"], place["kind"]))
    return Context(params, proj, terrain, scan, summit, hospitals, named)


def demand_count(ctx, x, y):
    cell = ctx.params["demand_cell_m"]
    radius = ctx.params["demand_radius_m"]
    cx = int(math.floor(x / cell))
    cy = int(math.floor(y / cell))
    reach = int(math.ceil(radius / cell)) + 1
    total = 0
    cells = ctx.scan.demand_cells
    for ix in range(cx - reach, cx + reach + 1):
        for iy in range(cy - reach, cy + reach + 1):
            count = cells.get((ix, iy))
            if not count:
                continue
            mx = (ix + 0.5) * cell
            my = (iy + 0.5) * cell
            if math.hypot(mx - x, my - y) <= radius:
                total += count
    return total


def reach_for(params, token):
    by_river = params["pdc_reach_by_river_m"]
    return by_river.get(token, params["pdc_reach_default_m"])


def compute_features(ctx, cand):
    p = ctx.params
    lat = cand["lat"]
    lng = cand["lng"]
    x, y = ctx.proj.forward(lat, lng)
    summit_dist = haversine_m(lat, lng, ctx.summit["lat"], ctx.summit["lng"])
    bearing = zones.bearing_deg(x - ctx.summit["x"], y - ctx.summit["y"])
    f = {
        "summit_dist_m": summit_dist,
        "summit_bearing_deg": bearing,
        "summit_exclusion_m": zones.exclusion_radius_m(p, bearing),
        "hazard_zone": zones.hazard_zone(p, summit_dist, bearing),
        "area_m2": cand["area_m2"],
    }
    elevation = ctx.terrain.elevation(lat, lng)
    f["elevation_m"] = elevation
    f["slope_deg"] = ctx.terrain.slope_deg(lat, lng) if elevation is not None else None
    river = ctx.scan.rivers_all.nearest(x, y, p["river_search_m"])
    lahar = ctx.scan.rivers_lahar.nearest(x, y, p["river_search_m"])
    f["lahar_river_basis"] = "named" if lahar else None
    if summit_dist <= p["lahar_any_channel_reach_m"]:
        channel = ctx.scan.rivers_channel.nearest(x, y, p["river_search_m"])
        if channel and (lahar is None or channel[0] < lahar[0]):
            lahar = channel
            f["lahar_river_basis"] = "named" if channel[3][1] else "any_channel_in_reach"
    f["river_dist_m"] = river[0] if river else None
    f["river_class"] = river[3][0] if river else None
    f["lahar_river_dist_m"] = lahar[0] if lahar else None
    f["lahar_river_token"] = lahar[3][1] if lahar else None
    f["height_above_river_m"] = None
    if river and elevation is not None:
        rlat, rlng = ctx.proj.inverse(river[1], river[2])
        river_elevation = ctx.terrain.elevation(rlat, rlng)
        if river_elevation is not None:
            f["height_above_river_m"] = elevation - river_elevation
    road = ctx.scan.roads.nearest(x, y, p["road_search_m"])
    f["road_dist_m"] = road[0] if road else None
    tall = ctx.scan.tall.nearest(x, y, p["tall_search_m"], skip=cand["id"])
    f["tall_building_dist_m"] = tall[0] if tall else None
    hospital = ctx.hospitals.nearest(x, y, p["hospital_search_m"])
    f["hospital_dist_m"] = hospital[0] if hospital else None
    f["buildings_near"] = demand_count(ctx, x, y)
    f["x"] = x
    f["y"] = y
    return f
