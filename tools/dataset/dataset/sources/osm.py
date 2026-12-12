import bisect
import logging
import math
import os
from array import array

from .. import pbf
from ..errors import DryRunSkip, SourceLimitExceeded, SourceNotConfigured
from ..util import CAPACITY_MAX, haversine_km, in_bbox, leading_int, plausible_elevation

SOURCE = "osm"
LICENSE = "ODbL 1.0 (c) OpenStreetMap contributors"

META = {
    "name": SOURCE,
    "title": "OpenStreetMap, local Geofabrik-derived PBF extract",
    "url": "https://www.openstreetmap.org/copyright",
    "license": "ODbL 1.0",
    "attribution": "(c) OpenStreetMap contributors, available under the ODbL 1.0, https://www.openstreetmap.org/copyright",
    "terms_note": (
        "Share-alike: a derived database such as this dataset must be distributed under ODbL. "
        "Produced works such as model output and app UI need attribution only. "
        "Snapshot date of the extract is unknown (PBF header has no replication timestamp)."
    ),
    "restricted": False,
    "min_interval": 0.0,
}

RULES = (
    ("assembly_point", "emergency", frozenset({"assembly_point"})),
    ("shelter", "amenity", frozenset({"shelter"})),
    ("community_centre", "amenity", frozenset({"community_centre"})),
    ("townhall", "amenity", frozenset({"townhall"})),
    ("government_office", "office", frozenset({"government"})),
    ("public_building", "building", frozenset({"public", "civic", "government"})),
    ("stadium", "leisure", frozenset({"stadium"})),
    ("sports_centre", "leisure", frozenset({"sports_centre"})),
    ("hospital", "amenity", frozenset({"hospital"})),
    ("hospital", "building", frozenset({"hospital"})),
    ("clinic", "amenity", frozenset({"clinic", "doctors"})),
    ("fire_station", "amenity", frozenset({"fire_station"})),
    ("police", "amenity", frozenset({"police"})),
    ("social_facility", "amenity", frozenset({"social_facility"})),
    ("school", "amenity", frozenset({"school", "kindergarten", "college", "university"})),
    ("school", "building", frozenset({"school"})),
    ("place_of_worship", "amenity", frozenset({"place_of_worship"})),
    ("place_of_worship", "building", frozenset({"mosque", "church"})),
    ("camp_site", "tourism", frozenset({"camp_site"})),
    ("pitch", "leisure", frozenset({"pitch"})),
    ("park", "leisure", frozenset({"park"})),
    ("volcano", "natural", frozenset({"volcano"})),
)

HIGHWAY_CLASSES = frozenset(
    {
        "motorway", "trunk", "primary", "secondary", "tertiary", "unclassified", "residential", "living_street",
        "service", "track", "path", "footway", "cycleway", "pedestrian", "steps", "motorway_link", "trunk_link",
        "primary_link", "secondary_link", "tertiary_link", "construction", "proposed",
    }
)

INTEREST_KEYS = frozenset(
    {"emergency", "amenity", "office", "building", "leisure", "tourism", "natural", "highway"}
)

TAG_WHITELIST = (
    "name", "alt_name", "capacity", "building", "building:levels", "operator", "operator:type", "religion",
    "denomination", "shelter_type", "healthcare", "emergency", "amenity", "leisure", "office", "tourism", "natural",
    "wheelchair", "opening_hours", "access", "description", "note", "source", "start_date", "sport", "school:level",
    "isced:level", "ele", "toilets", "drinking_water", "electricity", "water_source",
)

FACILITY_KEYS = ("wheelchair", "toilets", "drinking_water", "electricity", "water_source", "building:levels")

ADDRESS_KEYS = ("addr:street", "addr:housenumber", "addr:village", "addr:suburb", "addr:subdistrict", "addr:city", "addr:district", "addr:postcode")

log = logging.getLogger("dataset.osm")


def classify(tags):
    matched = []
    for kind, key, values in RULES:
        if tags.get(key) in values and kind not in matched:
            matched.append(kind)
    if not matched:
        return None
    return matched[0], matched[1:]


def build_place(element_kind, element_id, lat, lon, tags):
    result = classify(tags)
    if result is None:
        return None
    kind, others = result
    kept = {k: tags[k] for k in TAG_WHITELIST if k in tags}
    if others:
        kept["also_kinds"] = others
    capacity_raw = tags.get("capacity")
    capacity = leading_int(capacity_raw, CAPACITY_MAX)
    if capacity_raw is not None and capacity is None:
        kept["capacity_unparsed"] = True
    ele_raw = tags.get("ele")
    elevation = plausible_elevation(ele_raw)
    if ele_raw is not None and elevation is None:
        kept["ele_unparsed"] = True
    facilities = {k: tags[k] for k in FACILITY_KEYS if k in tags}
    address = ", ".join(tags[k] for k in ADDRESS_KEYS if tags.get(k)) or None
    return {
        "source_id": "%s/%d" % (element_kind, element_id),
        "kind": kind,
        "name": tags.get("name"),
        "lat": lat,
        "lng": lon,
        "elevation_m": elevation,
        "capacity": capacity,
        "facilities": facilities or None,
        "address": address,
        "tags": kept,
    }


def cell_for(lat, lon, bbox, cell_deg):
    ix = int(math.floor((lon - bbox[0]) / cell_deg))
    iy = int(math.floor((lat - bbox[1]) / cell_deg))
    return ix, iy


def collect(client, store, bbox, limits):
    path = limits.get("osm_pbf")
    if not path:
        raise SourceNotConfigured("osm needs --osm-pbf PATH (or DATASET_OSM_PBF)")
    if not os.path.isfile(path):
        raise SourceNotConfigured("osm pbf not found: %s" % path)
    if getattr(client, "dry_run", False):
        client.planned.append((path, "file"))
        raise DryRunSkip(path)
    cell_deg = limits["cell_deg"]
    margin = limits["osm_margin_deg"]
    bounds = (bbox[0] - margin, bbox[1] - margin, bbox[2] + margin, bbox[3] + margin)
    ids = array("q")
    lats = array("d")
    lons = array("d")
    places = {}
    cells = {}
    seen = 0
    for kind, element_id, a, b, tags in pbf.iter_elements(path, INTEREST_KEYS, bounds):
        seen += 1
        if seen % 2000000 == 0:
            log.info("osm: %d elements scanned", seen)
        if kind == "n":
            ids.append(element_id)
            lats.append(a)
            lons.append(b)
            if tags and in_bbox(a, b, bbox):
                place = build_place("node", element_id, a, b, tags)
                if place:
                    places[place["source_id"]] = place
            continue
        coords = []
        for ref in a:
            index = bisect.bisect_left(ids, ref)
            if index < len(ids) and ids[index] == ref:
                coords.append((lats[index], lons[index]))
        if not coords:
            continue
        mean_lat = sum(c[0] for c in coords) / len(coords)
        mean_lon = sum(c[1] for c in coords) / len(coords)
        if not in_bbox(mean_lat, mean_lon, bbox):
            continue
        place = build_place("way", element_id, mean_lat, mean_lon, tags)
        if place:
            places[place["source_id"]] = place
        highway = tags.get("highway")
        if highway in HIGHWAY_CLASSES:
            key = cell_for(mean_lat, mean_lon, bbox, cell_deg)
            cell = cells.setdefault(key, {"counts": {}, "length_km": {}})
            cell["counts"][highway] = cell["counts"].get(highway, 0) + 1
            length = 0.0
            for i in range(1, len(coords)):
                length += haversine_km(coords[i - 1][0], coords[i - 1][1], coords[i][0], coords[i][1])
            cell["length_km"][highway] = round(cell["length_km"].get(highway, 0.0) + length, 3)
    if len(places) > limits["max_places"]:
        raise SourceLimitExceeded("osm produced %d places, limit %d" % (len(places), limits["max_places"]))
    if len(cells) > limits["max_road_cells"]:
        raise SourceLimitExceeded("osm produced %d road cells, limit %d" % (len(cells), limits["max_road_cells"]))
    with store.transaction():
        for place in places.values():
            store.upsert_place(
                SOURCE,
                place["source_id"],
                place["kind"],
                place["name"],
                place["lat"],
                place["lng"],
                elevation_m=place["elevation_m"],
                capacity=place["capacity"],
                facilities=place["facilities"],
                address=place["address"],
                tags=place["tags"],
                license=LICENSE,
                capacity_source="osm:capacity",
            )
        for (ix, iy), data in sorted(cells.items()):
            lat = bbox[1] + (iy + 0.5) * cell_deg
            lng = bbox[0] + (ix + 0.5) * cell_deg
            store.upsert_road_cell("g%s_%d_%d" % (cell_deg, ix, iy), lat, lng, data, SOURCE, license=LICENSE)
    return {"places": len(places), "road_cells": len(cells), "elements_scanned": seen}
