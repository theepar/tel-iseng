import gzip
import json
import math
import os
import sqlite3
import struct

from assembly import config
from assembly._dataset import dataset_osm

from .pbf_builder import build_pbf

ORIGIN_LAT = -7.79
ORIGIN_LNG = 110.32
SUMMIT = (-7.5413, 110.4462)
DEM_SIDE = 121
DEM_SOUTH = -8
DEM_WEST = 110


def at(dx, dy, lat0=ORIGIN_LAT, lng0=ORIGIN_LNG):
    lat = lat0 + dy / 111195.0
    lng = lng0 + dx / (111195.0 * math.cos(math.radians(lat0)))
    return lat, lng


def square(cx, cy, size, lat0=ORIGIN_LAT, lng0=ORIGIN_LNG):
    half = size / 2.0
    return [at(cx - half, cy - half, lat0, lng0), at(cx + half, cy - half, lat0, lng0), at(cx + half, cy + half, lat0, lng0), at(cx - half, cy + half, lat0, lng0)]


class Builder:
    def __init__(self):
        self.nodes = []
        self.ways = []
        self.next_node = 1000
        self.next_way = 5000
        self.db_rows = []

    def node(self, lat, lng, tags=None):
        nid = self.next_node
        self.next_node += 1
        self.nodes.append((nid, lat, lng, dict(tags or {})))
        return nid

    def way(self, coords, tags, closed=False, in_db=False):
        refs = [self.node(la, lo) for la, lo in coords]
        if closed:
            refs.append(refs[0])
        wid = self.next_way
        self.next_way += 1
        self.ways.append((wid, refs, dict(tags)))
        if in_db:
            lat = sum(c[0] for c in coords) / len(coords)
            lng = sum(c[1] for c in coords) / len(coords)
            self.db_row("way", wid, lat, lng, tags)
        return wid

    def db_row(self, kind, element_id, lat, lng, tags):
        place = dataset_osm.build_place(kind, element_id, lat, lng, tags)
        if place is not None:
            self.db_rows.append(place)
        return place

    def tagged_node(self, lat, lng, tags, in_db=True):
        nid = self.node(lat, lng, tags)
        if in_db:
            self.db_row("node", nid, lat, lng, tags)
        return nid


def build_world(out_dir):
    b = Builder()
    for ix in range(-16, 30):
        for iy in range(-14, 12):
            b.way(square(ix * 60.0, iy * 60.0, 10.0, ORIGIN_LAT, ORIGIN_LNG), {"building": "house"}, closed=True)
    b.way([at(-800, 240), at(0, 240), at(800, 240), at(1800, 240)], {"highway": "residential"})
    b.way([at(-800, -1000), at(-800, 1000)], {"highway": "tertiary"})
    b.way([at(1500, -800), at(1500, 0), at(1500, 800)], {"waterway": "river", "name": "Kali Biasa"})
    b.tagged_node(*at(100, 100), {"place": "hamlet", "name": "Kasihan"}, in_db=False)
    b.way(square(0, 300, 100), {"leisure": "pitch", "sport": "soccer", "name": "Lapangan Utama"}, closed=True, in_db=True)
    b.way(square(-700, -400, 90), {"leisure": "pitch"}, closed=True, in_db=True)
    b.way(square(1560, 300, 100), {"leisure": "pitch", "name": "Lapangan Tepi Sungai"}, closed=True, in_db=True)
    b.way(square(1510, 100, 100), {"leisure": "pitch", "name": "Lapangan Di Sungai"}, closed=True, in_db=True)
    b.way(square(900, 300, 20), {"leisure": "pitch", "name": "Lapangan Kecil"}, closed=True, in_db=True)
    b.way(square(1100, -400, 600), {"leisure": "park", "name": "Taman Raksasa"}, closed=True, in_db=True)
    b.way(square(-300, 300, 15), {"amenity": "place_of_worship", "religion": "muslim", "building": "mosque"}, closed=True, in_db=True)
    b.way(square(400, 0, 30), {"landuse": "grass"}, closed=True, in_db=False)
    b.way(square(20, 300, 10), {"building": "apartments", "building:levels": "5"}, closed=True)
    b.tagged_node(*at(700, 200), {"emergency": "assembly_point", "name": "TK Warga"})
    b.tagged_node(*at(-800, -100), {"amenity": "school", "name": "SD Contoh"})
    b.tagged_node(*at(-300, -700), {"amenity": "hospital", "name": "RS Contoh"})
    south_lat = SUMMIT[0] - 0.02
    b.way(square(0, 0, 100, south_lat, SUMMIT[1]), {"leisure": "pitch", "name": "Lapangan Dekat Puncak"}, closed=True, in_db=True)
    mid_lat = SUMMIT[0] - 0.054
    b.way(square(0, 0, 100, mid_lat, SUMMIT[1]), {"leisure": "pitch", "name": "Lapangan Tepi Boyong"}, closed=True, in_db=True)
    b.way([at(50, -500, mid_lat, SUMMIT[1]), at(50, 0, mid_lat, SUMMIT[1]), at(50, 500, mid_lat, SUMMIT[1])], {"waterway": "stream", "name": "Kali Boyong"})
    steep_lat = -7.845
    b.way(square(0, 0, 100, steep_lat, 110.32), {"leisure": "pitch", "name": "Lapangan Lereng"}, closed=True, in_db=True)
    b.db_rows.append(
        {"source_id": "node/900001", "kind": "volcano", "name": "Gunung Merapi", "lat": SUMMIT[0], "lng": SUMMIT[1], "elevation_m": 2930.0, "capacity": None, "facilities": None, "address": None, "tags": {"natural": "volcano", "name": "Gunung Merapi"}}
    )
    b.db_rows.append(
        {"source_id": "node/900002", "kind": "volcano", "name": "Gunung Merbabu", "lat": -7.4542, "lng": 110.4397, "elevation_m": 3145.0, "capacity": None, "facilities": None, "address": None, "tags": {"natural": "volcano", "name": "Gunung Merbabu"}}
    )
    nodes = sorted(b.nodes, key=lambda n: n[0])
    paths = {
        "pbf": os.path.join(out_dir, "world.osm.pbf"),
        "osm_db": os.path.join(out_dir, "osm.db"),
        "dem": os.path.join(out_dir, "S08E110.hgt"),
        "facts": os.path.join(out_dir, "facts.json"),
        "out": os.path.join(out_dir, "out"),
    }
    build_pbf(paths["pbf"], nodes, b.ways)
    write_osm_db(paths["osm_db"], b.db_rows)
    write_dem(paths["dem"])
    write_facts(paths["facts"])
    return paths


def write_osm_db(path, rows):
    conn = sqlite3.connect(path)
    conn.execute(
        "CREATE TABLE places (id INTEGER PRIMARY KEY AUTOINCREMENT, source TEXT NOT NULL, source_id TEXT NOT NULL, kind TEXT NOT NULL, "
        "name TEXT, lat REAL NOT NULL, lng REAL NOT NULL, elevation_m REAL, capacity INTEGER, facilities_json TEXT, address TEXT, tags_json TEXT)"
    )
    for row in rows:
        conn.execute(
            "INSERT INTO places (source, source_id, kind, name, lat, lng, elevation_m, capacity, facilities_json, address, tags_json) VALUES ('osm', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            (
                row["source_id"], row["kind"], row["name"], row["lat"], row["lng"], row["elevation_m"], row["capacity"],
                json.dumps(row["facilities"]) if row["facilities"] else None, row["address"], json.dumps(row["tags"]),
            ),
        )
    conn.commit()
    conn.close()


def dem_elevation(row):
    if row >= 100:
        return 100 + 300 * (row - 100)
    return 100


def dem_bytes():
    values = []
    for row in range(DEM_SIDE):
        values.extend([dem_elevation(row)] * DEM_SIDE)
    return struct.pack(">%dh" % len(values), *values)


def write_dem(path):
    with open(path, "wb") as handle:
        handle.write(dem_bytes())


def write_facts(path):
    items = {}
    ids = ("e1", "e3", "e6", "z1", "z2", "z3", "z4", "r1", "r2", "f1", "h1", "h2")
    data = {"section": [{"id": fid, "source_url": "https://example.invalid/%s" % fid, "confidence": "high"} for fid in ids]}
    with open(path, "w", encoding="utf-8") as handle:
        json.dump(data, handle)


def write_reference_db(path, points):
    conn = sqlite3.connect(path)
    conn.execute("CREATE TABLE places (source TEXT, source_id TEXT, kind TEXT, name TEXT, lat REAL, lng REAL)")
    for i, (lat, lng, name) in enumerate(points):
        conn.execute("INSERT INTO places VALUES ('sleman', ?, 'titik_kumpul', ?, ?, ?)", ("ref%d" % i, name, lat, lng))
    conn.commit()
    conn.close()


def write_dem_cache_db(path, body, url=None):
    conn = sqlite3.connect(path)
    conn.execute("CREATE TABLE raw_fetch (id INTEGER PRIMARY KEY AUTOINCREMENT, url TEXT, body BLOB, status INTEGER, fetch_seq INTEGER DEFAULT 0)")
    conn.execute("INSERT INTO raw_fetch (url, body, status) VALUES (?, ?, 200)", (url or "https://x.invalid" + config.DEM_URL_SUFFIX, gzip.compress(body)))
    conn.commit()
    conn.close()
