from . import config
from .geo import PointIndex


def build_place_index(scan):
    index = PointIndex(500.0)
    for name, ptype, x, y, lat, lng in scan.place_nodes:
        index.add(x, y, (name, ptype))
    return index


def kind_label(cand):
    kind = cand["kind"]
    if kind == "place_of_worship":
        religion = cand["tags"].get("religion")
        if religion == "muslim" or cand["tags"].get("building") == "mosque":
            return "Halaman masjid"
        if religion == "christian" or cand["tags"].get("building") == "church":
            return "Halaman gereja"
    return config.KIND_TABLE[kind]["label"]


def place_phrase(name, ptype):
    prefix = config.PLACE_PREFIX.get(ptype)
    if prefix and not name.lower().startswith(prefix.lower() + " "):
        return "%s %s" % (prefix, name)
    return name


def resolve_name(ctx, place_index, cand, f):
    osm_name = (cand["name"] or "").strip()
    if osm_name:
        return osm_name, "osm"
    label = kind_label(cand)
    p = ctx.params
    near = place_index.nearest(f["x"], f["y"], p["name_place_search_m"])
    if near:
        name, ptype = near[3]
        return "%s dekat %s" % (label, place_phrase(name, ptype)), "derived:place"
    feature = ctx.named.nearest(f["x"], f["y"], p["name_feature_search_m"])
    if feature:
        return "%s dekat %s" % (label, feature[3][1]), "derived:feature"
    return "%s tanpa nama OSM (%s)" % (label, cand["id"]), "derived:id"
