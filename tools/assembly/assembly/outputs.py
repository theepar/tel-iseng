import json
import os

from . import config

SHELTER_TYPE = "assembly_point"
PACK_FIELDS = ("id", "name", "type", "lat", "lng", "capacity", "facilities", "address", "contact_phone", "active", "source", "description")
ALLOWED_FACILITIES = ("water", "toilet", "medical", "power", "kitchen", "accessible")


def dumps(obj):
    return json.dumps(obj, ensure_ascii=False, indent=2, sort_keys=True) + "\n"


def write_text(path, text):
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(text)


def r(value, digits):
    return None if value is None else round(float(value), digits)


def pack_id(osm_id):
    return "tk-" + osm_id.replace("/", "-")


def feature_properties(cand):
    f = cand["features"]
    return {
        "id": pack_id(cand["id"]),
        "osm_id": cand["id"],
        "name": cand["name_final"],
        "name_source": cand["name_source"],
        "kind": cand["kind"],
        "source_tag": cand["source_tag"],
        "rank": cand["rank"],
        "score": r(cand["score"], 4),
        "score_parts": {k: r(v, 4) for k, v in sorted(cand["score_parts"].items())},
        "reasons": cand["reasons"],
        "warnings": cand["warnings"],
        "features": {
            "area_m2": r(f["area_m2"], 1),
            "area_semantics": None if f["area_m2"] is None else ("building_footprint" if cand["covered"] else "ground"),
            "summit_dist_m": r(f["summit_dist_m"], 0),
            "summit_bearing_deg": r(f["summit_bearing_deg"], 2),
            "summit_exclusion_m": r(f["summit_exclusion_m"], 0),
            "hazard_zone": f["hazard_zone"],
            "elevation_m": r(f["elevation_m"], 1),
            "slope_deg": r(f["slope_deg"], 1),
            "river_dist_m": r(f["river_dist_m"], 0),
            "river_class": f["river_class"],
            "lahar_river_dist_m": r(f["lahar_river_dist_m"], 0),
            "lahar_river_name_token": f["lahar_river_token"],
            "height_above_river_m": r(f["height_above_river_m"], 1),
            "road_dist_m": r(f["road_dist_m"], 0),
            "tall_building_dist_m": r(f["tall_building_dist_m"], 0),
            "hospital_dist_m": r(f["hospital_dist_m"], 0),
            "buildings_near": f["buildings_near"],
        },
        "capacity": cand["capacity"],
        "capacity_source": cand["capacity_source"] or "unknown",
        "capacity_flag": cand["capacity_flag"],
        "capacity_verified": False,
        "verified": False,
        "provenance": {"osm_id": cand["id"], "origin": cand["origin"]},
        "licence": config.LICENCE,
        "attribution": config.ATTRIBUTION,
    }


def build_geojson(selected):
    features = []
    for cand in sorted(selected, key=lambda c: c["id"]):
        features.append(
            {
                "type": "Feature",
                "id": pack_id(cand["id"]),
                "geometry": {"type": "Point", "coordinates": [round(cand["lng"], 6), round(cand["lat"], 6)]},
                "properties": feature_properties(cand),
            }
        )
    return {
        "type": "FeatureCollection",
        "name": "titik_kumpul_%s" % config.REGION_SLUG,
        "region": config.REGION_SLUG,
        "attribution": config.ATTRIBUTION,
        "licence": config.LICENCE,
        "derived_database_licence": config.LICENCE,
        "notices": [config.DERIVED_NOTICE, config.SRTM_NOTE, config.FACTS_NOTE],
        "limitations": list(config.LIMITATIONS),
        "verified": False,
        "features": features,
    }


def pack_description(cand):
    parts = ["Titik kumpul usulan dari data OSM, belum diverifikasi."]
    if cand["warnings"]:
        parts.append("Catatan: " + "; ".join(cand["warnings"]) + ".")
    text = " ".join(parts)
    return text[:600]


def build_pack(selected):
    out = []
    for cand in sorted(selected, key=lambda c: c["id"]):
        out.append(
            {
                "id": pack_id(cand["id"]),
                "name": cand["name_final"],
                "type": SHELTER_TYPE,
                "lat": round(cand["lat"], 6),
                "lng": round(cand["lng"], 6),
                "capacity": int(cand["capacity"]),
                "facilities": list(cand["facilities"]),
                "address": cand["address"],
                "contact_phone": "",
                "active": True,
                "source": config.ATTRIBUTION,
                "description": pack_description(cand),
            }
        )
    return out
