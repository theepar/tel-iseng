import bisect
import math
from array import array

from . import config
from ._dataset import dataset_osm, dataset_pbf, leading_int
from .geo import PointIndex, SegmentIndex, point_in_polygon, polygon_area_centroid

KEEP_TAGS = (
    "name", "alt_name", "capacity", "building", "building:levels", "amenity", "leisure", "landuse", "office",
    "tourism", "emergency", "natural", "religion", "denomination", "sport", "access", "toilets",
    "drinking_water", "wheelchair", "electricity", "water_source", "operator", "addr:street", "addr:village",
    "addr:suburb", "addr:subdistrict", "addr:city", "addr:housenumber", "addr:postcode",
)

COORD_SCALE = 1e7


class Scan:
    def __init__(self, proj, params):
        self.proj = proj
        self.geoms = {}
        self.rivers_all = SegmentIndex(500.0)
        self.rivers_lahar = SegmentIndex(500.0)
        self.rivers_channel = SegmentIndex(500.0)
        self.channel_ways = []
        self.roads = SegmentIndex(500.0)
        self.tall = PointIndex(100.0)
        self.demand_cells = {}
        self.place_nodes = []
        self.counts = {
            "nodes_indexed": 0,
            "ways_seen": 0,
            "closed_ways_with_area": 0,
            "waterway_ways": 0,
            "lahar_waterway_ways": 0,
            "road_ways": 0,
            "building_ways": 0,
            "tall_buildings": 0,
            "place_nodes": 0,
            "ways_unresolved": 0,
        }


def match_extra_kind(tags):
    for kind, key, values in config.EXTRA_RULES:
        if tags.get(key) in values:
            return kind
    return None


def lahar_token(name):
    if not name:
        return None
    words = {w.strip(".,()").lower() for w in name.replace("-", " ").split()}
    for token in config.LAHAR_RIVER_TOKENS:
        if token in words:
            return token
    return None


def _resolve(refs, ids, lats, lngs):
    pts = []
    n = len(ids)
    for ref in refs:
        i = bisect.bisect_left(ids, ref)
        if i < n and ids[i] == ref:
            pts.append((lats[i] / COORD_SCALE, lngs[i] / COORD_SCALE))
    return pts


def scan_pbf(path, bbox, params, proj, progress=None):
    margin = params["pbf_margin_deg"]
    bounds = (bbox[0] - margin, bbox[1] - margin, bbox[2] + margin, bbox[3] + margin)
    scan = Scan(proj, params)
    ids = array("q")
    lats = array("i")
    lngs = array("i")
    demand_cell = params["demand_cell_m"]
    tall_min = params["tall_levels_min"]
    counts = scan.counts
    seen = 0
    for kind, element_id, a, b, tags in dataset_pbf.iter_elements(path, config.INTEREST_KEYS, bounds):
        seen += 1
        if progress and seen % 2000000 == 0:
            progress("pbf elements scanned: %d" % seen)
        if kind == "n":
            ids.append(element_id)
            lats.append(int(round(a * COORD_SCALE)))
            lngs.append(int(round(b * COORD_SCALE)))
            if tags:
                place = tags.get("place")
                name = tags.get("name")
                if place in config.NAMED_PLACE_TYPES and name:
                    x, y = proj.forward(a, b)
                    scan.place_nodes.append((name, place, x, y, a, b))
                    counts["place_nodes"] += 1
            continue
        counts["ways_seen"] += 1
        pts = _resolve(a, ids, lats, lngs)
        if not pts:
            counts["ways_unresolved"] += 1
            continue
        waterway = tags.get("waterway")
        if waterway in config.WATERWAY_CLASSES:
            xy = [proj.forward(la, lo) for la, lo in pts]
            token = lahar_token(tags.get("name"))
            scan.rivers_all.add_polyline(xy, (waterway, token))
            counts["waterway_ways"] += 1
            counts["waterway_ways_" + waterway] = counts.get("waterway_ways_" + waterway, 0) + 1
            if token:
                scan.rivers_lahar.add_polyline(xy, (waterway, token))
                counts["lahar_waterway_ways"] += 1
            if waterway in config.CHANNEL_WATERWAY_CLASSES:
                scan.rivers_channel.add_polyline(xy, (waterway, token))
                scan.channel_ways.append((xy[0][0], xy[0][1], token))
                counts["channel_ways"] = counts.get("channel_ways", 0) + 1
                if token:
                    counts["channel_ways_named_lahar"] = counts.get("channel_ways_named_lahar", 0) + 1
                elif tags.get("name"):
                    counts["channel_ways_named_other"] = counts.get("channel_ways_named_other", 0) + 1
                else:
                    counts["channel_ways_unnamed"] = counts.get("channel_ways_unnamed", 0) + 1
        highway = tags.get("highway")
        if highway in config.ROAD_CLASSES:
            scan.roads.add_polyline([proj.forward(la, lo) for la, lo in pts])
            counts["road_ways"] += 1
        building = tags.get("building")
        mean_lat = sum(p[0] for p in pts) / len(pts)
        mean_lng = sum(p[1] for p in pts) / len(pts)
        inside = bbox[0] <= mean_lng <= bbox[2] and bbox[1] <= mean_lat <= bbox[3]
        if building and inside:
            counts["building_ways"] += 1
            x, y = proj.forward(mean_lat, mean_lng)
            key = (int(math.floor(x / demand_cell)), int(math.floor(y / demand_cell)))
            scan.demand_cells[key] = scan.demand_cells.get(key, 0) + 1
            levels = leading_int(tags.get("building:levels"))
            if levels is not None and levels >= tall_min:
                scan.tall.add(x, y, "way/%d" % element_id)
                counts["tall_buildings"] += 1
        if not inside:
            continue
        is_candidate = dataset_osm.classify(tags) is not None or match_extra_kind(tags) is not None
        if not is_candidate:
            continue
        closed = len(a) >= 4 and a[0] == a[-1]
        area = None
        lat = mean_lat
        lng = mean_lng
        centroid_inside = None
        if closed and len(pts) == len(a):
            xy = [proj.forward(la, lo) for la, lo in pts]
            result = polygon_area_centroid(xy)
            if result is not None:
                area, cx, cy = result
                lat, lng = proj.inverse(cx, cy)
                centroid_inside = point_in_polygon(cx, cy, xy)
                counts["closed_ways_with_area"] += 1
                if not centroid_inside:
                    counts["centroid_outside_polygon"] = counts.get("centroid_outside_polygon", 0) + 1
        scan.geoms["way/%d" % element_id] = {
            "area_m2": area,
            "centroid_inside": centroid_inside,
            "lat": lat,
            "lng": lng,
            "tags": {k: tags[k] for k in KEEP_TAGS if k in tags},
        }
    counts["nodes_indexed"] = len(ids)
    scan.place_nodes.sort()
    return scan
