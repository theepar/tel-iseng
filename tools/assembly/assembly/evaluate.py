import json
import os
import statistics

from . import config, osmdb
from .geo import haversine_m

DEFAULT_THRESHOLDS = (300.0, 500.0, 1000.0)


def load_reference(path, bbox=config.BBOX):
    conn = osmdb.open_readonly(path)
    try:
        rows = conn.execute("SELECT lat, lng FROM places WHERE source = 'sleman' AND kind = 'titik_kumpul'").fetchall()
    finally:
        conn.close()
    return [(float(a), float(b)) for a, b in rows if bbox[0] <= b <= bbox[2] and bbox[1] <= a <= bbox[3]]


def load_selected(geojson_path):
    with open(geojson_path, "r", encoding="utf-8") as handle:
        data = json.load(handle)
    out = []
    for feature in data["features"]:
        lng, lat = feature["geometry"]["coordinates"]
        out.append((lat, lng))
    return out


def evaluate_points(reference, selected, thresholds=DEFAULT_THRESHOLDS):
    if not reference:
        return {"reference_count": 0}
    if not selected:
        return {"reference_count": len(reference), "selected_count": 0}
    nearest = []
    for lat, lng in reference:
        nearest.append(min(haversine_m(lat, lng, s[0], s[1]) for s in selected))
    result = {"reference_count": len(reference), "selected_count": len(selected)}
    for t in thresholds:
        result["share_within_%dm" % int(t)] = round(sum(1 for d in nearest if d <= t) / len(nearest), 4)
        result["count_within_%dm" % int(t)] = sum(1 for d in nearest if d <= t)
    result["median_distance_m"] = round(statistics.median(nearest), 1)
    reverse = []
    for s in selected:
        reverse.append(min(haversine_m(s[0], s[1], lat, lng) for lat, lng in reference))
    for t in thresholds:
        result["selected_share_with_reference_within_%dm" % int(t)] = round(sum(1 for d in reverse if d <= t) / len(reverse), 4)
    return result


def run_evaluate(reference_db, out_dir, thresholds=DEFAULT_THRESHOLDS):
    geojson = os.path.join(out_dir, "titik_kumpul.geojson")
    reference = load_reference(reference_db)
    selected = load_selected(geojson)
    return evaluate_points(reference, selected, thresholds)
