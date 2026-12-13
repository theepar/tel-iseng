from assembly import config, zones


def base_features(**kw):
    f = {
        "summit_dist_m": 20000.0,
        "summit_bearing_deg": 0.0,
        "area_m2": 8000.0,
        "elevation_m": 100.0,
        "slope_deg": 1.0,
        "river_dist_m": 800.0,
        "river_class": "stream",
        "lahar_river_dist_m": None,
        "lahar_river_token": None,
        "height_above_river_m": 30.0,
        "road_dist_m": 30.0,
        "tall_building_dist_m": None,
        "hospital_dist_m": 1000.0,
        "buildings_near": 100,
        "x": 0.0,
        "y": 0.0,
    }
    f.update(kw)
    f["hazard_zone"] = zones.hazard_zone(params(), f["summit_dist_m"], f["summit_bearing_deg"])
    return f


def base_candidate(**kw):
    c = {
        "id": "way/1",
        "kind": "pitch",
        "name": None,
        "lat": -7.7,
        "lng": 110.3,
        "area_m2": 8000.0,
        "covered": False,
        "tags": {},
        "source_tag": False,
        "osm_capacity": None,
        "address": "",
        "facilities": [],
        "origin": "osm.db",
        "centroid_inside": True,
    }
    c.update(kw)
    return c


def params(**overrides):
    return config.Params(overrides)
