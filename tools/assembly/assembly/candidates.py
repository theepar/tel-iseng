from . import config
from ._dataset import leading_int
from .pbfscan import match_extra_kind


def _facilities(tags):
    out = []
    for key, name in config.FACILITY_TAGS:
        if tags.get(key) == "yes" and name not in out:
            out.append(name)
    return sorted(out)


def refine_kind(kind, tags):
    if kind == "school" and tags.get("amenity") == "kindergarten":
        return "kindergarten"
    return kind


def _candidate(place_id, kind, name, lat, lng, area, tags, address, db_capacity, origin, centroid_inside=None):
    capacity = db_capacity
    if capacity is None:
        capacity = leading_int(tags.get("capacity"), 100000)
    return {
        "id": place_id,
        "kind": refine_kind(kind, tags),
        "name": name,
        "lat": lat,
        "lng": lng,
        "area_m2": area,
        "covered": bool(tags.get("building")) and place_id.startswith("way/"),
        "tags": tags,
        "source_tag": tags.get("emergency") == "assembly_point" or kind == "assembly_point",
        "osm_capacity": capacity,
        "address": address or "",
        "facilities": _facilities(tags),
        "origin": origin,
        "centroid_inside": centroid_inside,
    }


def build_candidates(db_places, scan, bbox):
    out = []
    stats = {"from_db": 0, "from_pbf_extra": 0, "db_ways_with_area": 0, "db_non_candidate": 0}
    db_ids = set()
    for place in db_places:
        db_ids.add(place["id"])
        kind = place["kind"]
        if kind not in config.DB_CANDIDATE_KINDS:
            stats["db_non_candidate"] += 1
            continue
        tags = dict(place["tags"])
        geom = scan.geoms.get(place["id"])
        lat = place["lat"]
        lng = place["lng"]
        area = None
        inside = None
        if geom is not None:
            tags.update(geom["tags"])
            area = geom["area_m2"]
            inside = geom["centroid_inside"]
            if area is not None:
                lat = geom["lat"]
                lng = geom["lng"]
                stats["db_ways_with_area"] += 1
        if not (bbox[0] <= lng <= bbox[2] and bbox[1] <= lat <= bbox[3]):
            continue
        out.append(_candidate(place["id"], kind, place["name"], lat, lng, area, tags, place["address"], place["capacity"], "osm.db", inside))
        stats["from_db"] += 1
    for place_id in sorted(scan.geoms):
        if place_id in db_ids:
            continue
        geom = scan.geoms[place_id]
        kind = match_extra_kind(geom["tags"])
        if kind is None:
            continue
        lat = geom["lat"]
        lng = geom["lng"]
        if not (bbox[0] <= lng <= bbox[2] and bbox[1] <= lat <= bbox[3]):
            continue
        out.append(_candidate(place_id, kind, geom["tags"].get("name"), lat, lng, geom["area_m2"], dict(geom["tags"]), "", None, "pbf", geom["centroid_inside"]))
        stats["from_pbf_extra"] += 1
    out.sort(key=lambda c: c["id"])
    return out, stats
