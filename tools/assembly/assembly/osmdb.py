import json
import os
import sqlite3


def open_readonly(path):
    uri = "file:%s?mode=ro" % os.path.abspath(path).replace("\\", "/")
    return sqlite3.connect(uri, uri=True)


def load_places(path):
    conn = open_readonly(path)
    try:
        rows = conn.execute(
            "SELECT source_id, kind, name, lat, lng, elevation_m, capacity, facilities_json, address, tags_json "
            "FROM places WHERE source = 'osm' ORDER BY source_id"
        ).fetchall()
    finally:
        conn.close()
    places = []
    for source_id, kind, name, lat, lng, elevation, capacity, facilities_json, address, tags_json in rows:
        tags = json.loads(tags_json) if tags_json else {}
        facilities = json.loads(facilities_json) if facilities_json else {}
        places.append(
            {
                "id": source_id,
                "kind": kind,
                "name": name,
                "lat": float(lat),
                "lng": float(lng),
                "elevation_m": elevation,
                "capacity": capacity,
                "facilities": facilities,
                "address": address,
                "tags": tags,
            }
        )
    return places
