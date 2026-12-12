import json
import shutil
import sqlite3
from dataclasses import dataclass, field
from pathlib import Path

import numpy as np
import pandas as pd

from . import geo
from .constants import FACILITY_VOCAB, REGION_BBOX, REGION_SLUG, SUMMIT_LAT, SUMMIT_LNG, TYPES
from .dem import load_dem_from_snapshot

PACKAGE_ROOT = Path(__file__).resolve().parent.parent
REPO_ROOT = PACKAGE_ROOT.parent.parent
DEFAULT_SOURCE_DB = REPO_ROOT / "tools" / "dataset" / "data" / "dataset.db"
DEFAULT_PACK_DIR = REPO_ROOT / "backend" / "data" / "regions" / REGION_SLUG
DEFAULT_DATA_DIR = PACKAGE_ROOT / "data"
SNAPSHOT_NAME = "dataset_snapshot.db"

OPEN_EXCLUSION_KM = 5.0
ROLE_TO_TYPE = {"shelter": "shelter", "assembly": "assembly_point"}
ABSENT_WORDS = {"", "-", "tidak ada", "tidak", "none", "no", "null"}

CANDIDATE_COLUMNS = [
    "cand_id",
    "name",
    "type",
    "lat",
    "lng",
    "elevation_m",
    "slope_deg",
    "capacity",
    "capacity_verified",
    "capacity_suspect_default",
    "facilities",
    "facilities_known",
    "krb_zone",
    "summit_km",
    "source",
    "source_id",
    "license",
    "snapshot_date",
]


@dataclass
class Context:
    bbox: tuple
    summit: tuple
    candidates: pd.DataFrame
    krb_rings: dict
    dem: object
    road_cells: pd.DataFrame = field(default_factory=pd.DataFrame)
    pack_hazard_rings: list = field(default_factory=list)
    notes: list = field(default_factory=list)

    @property
    def krb3_rings(self):
        return self.krb_rings.get(3, [])

    def candidate(self, cand_id):
        row = self.candidates[self.candidates["cand_id"] == cand_id]
        if row.empty:
            raise KeyError(cand_id)
        return row.iloc[0]


def snapshot_copy(src=None, dst_dir=None, refresh=False):
    src = Path(src) if src else DEFAULT_SOURCE_DB
    dst_dir = Path(dst_dir) if dst_dir else DEFAULT_DATA_DIR
    dst_dir.mkdir(parents=True, exist_ok=True)
    dst = dst_dir / SNAPSHOT_NAME
    if dst.exists() and not refresh:
        return dst
    if not src.exists():
        raise FileNotFoundError(str(src))
    shutil.copy2(src, dst)
    wal = Path(str(src) + "-wal")
    if wal.exists() and wal.stat().st_size > 0:
        shutil.copy2(wal, Path(str(dst) + "-wal"))
    return dst


def _open_snapshot(snapshot_db):
    conn = sqlite3.connect(str(snapshot_db))
    conn.row_factory = sqlite3.Row
    return conn


def facilities_from_record(raw):
    if not raw:
        return []
    try:
        data = json.loads(raw) if isinstance(raw, str) else dict(raw)
    except (TypeError, ValueError):
        return []
    found = []
    mapping = {"air": "water", "mck": "toilet", "listrik": "power"}
    for key, facility in mapping.items():
        value = data.get(key)
        if value is None:
            continue
        if str(value).strip().lower() in ABSENT_WORDS:
            continue
        found.append(facility)
    return sorted(set(found))


def exterior_rings(geometry):
    if isinstance(geometry, str):
        geometry = json.loads(geometry)
    kind = geometry.get("type")
    coords = geometry.get("coordinates", [])
    if kind == "Polygon":
        polys = [coords]
    elif kind == "MultiPolygon":
        polys = coords
    else:
        polys = []
    rings = []
    for poly in polys:
        if poly and len(poly[0]) >= 4:
            rings.append(np.asarray(poly[0], dtype=float)[:, :2])
    return rings


def load_krb_rings(snapshot_db):
    conn = _open_snapshot(snapshot_db)
    try:
        rows = conn.execute(
            "SELECT kind, geometry_json FROM hazard_zones WHERE kind IN ('krb_1','krb_2','krb_3')"
        ).fetchall()
    finally:
        conn.close()
    out = {1: [], 2: [], 3: []}
    for row in rows:
        zone = int(row["kind"].split("_")[1])
        out[zone].extend(exterior_rings(row["geometry_json"]))
    return out


def krb_zone_of(krb_rings, lat, lng):
    for zone in (3, 2, 1):
        rings = krb_rings.get(zone, [])
        if rings and geo.point_in_any(rings, lat, lng):
            return zone
    return 0


def load_road_cells(snapshot_db):
    conn = _open_snapshot(snapshot_db)
    try:
        rows = conn.execute("SELECT cell_id, lat, lng, highway_counts_json FROM road_cells").fetchall()
    finally:
        conn.close()
    if not rows:
        return pd.DataFrame(columns=["cell_id", "lat", "lng", "road_count"])
    out = []
    for row in rows:
        try:
            counts = json.loads(row["highway_counts_json"] or "{}")
        except ValueError:
            counts = {}
        total = 0
        for value in counts.values():
            if isinstance(value, dict):
                total += int(value.get("count", 0) or 0)
            else:
                try:
                    total += int(value)
                except (TypeError, ValueError):
                    pass
        out.append({"cell_id": row["cell_id"], "lat": row["lat"], "lng": row["lng"], "road_count": total})
    return pd.DataFrame(out)


def load_region_pack(pack_dir=None):
    pack_dir = Path(pack_dir) if pack_dir else DEFAULT_PACK_DIR
    region = {}
    path = pack_dir / "region.json"
    if path.exists():
        region = json.loads(path.read_text(encoding="utf-8"))
    shelters = []
    path = pack_dir / "shelters.json"
    if path.exists():
        data = json.loads(path.read_text(encoding="utf-8"))
        if isinstance(data, list):
            shelters = data
    zones = []
    path = pack_dir / "hazard_zones.geojson"
    if path.exists():
        data = json.loads(path.read_text(encoding="utf-8"))
        zones = data.get("features", []) if isinstance(data, dict) else []
    return region, shelters, zones


def pack_route_rings(zones):
    rings = []
    for feature in zones:
        props = feature.get("properties", {})
        if props.get("kind") in {"krb3", "lahar", "landslide", "tsunami"}:
            rings.extend(exterior_rings(feature["geometry"]))
    return rings


def _is_dummy(entry):
    text = " ".join(str(entry.get(k, "")) for k in ("id", "name", "address", "description")).lower()
    return "dummy" in text


def _snapshot_candidates(conn, dem, krb_rings):
    rows = conn.execute(
        "SELECT id, source, source_id, kind, role, name, lat, lng, elevation_m, capacity, capacity_verified, "
        "facilities_json, tags_json, snapshot_date, license FROM places "
        "WHERE role IN ('shelter','assembly') AND duplicate_of IS NULL ORDER BY id"
    ).fetchall()
    out = []
    for row in rows:
        lat, lng = float(row["lat"]), float(row["lng"])
        tags = {}
        if row["tags_json"]:
            try:
                tags = json.loads(row["tags_json"])
            except ValueError:
                tags = {}
        elevation = row["elevation_m"]
        if elevation is None and dem is not None:
            elevation = dem.elevation(lat, lng)
        slope = tags.get("dem_slope_deg")
        if slope is None and dem is not None:
            slope = dem.slope_deg(lat, lng)
        capacity = int(row["capacity"]) if row["capacity"] else 0
        facilities = facilities_from_record(row["facilities_json"])
        out.append(
            {
                "cand_id": "p%d" % row["id"],
                "name": row["name"],
                "type": ROLE_TO_TYPE[row["role"]],
                "lat": lat,
                "lng": lng,
                "elevation_m": None if elevation is None else float(elevation),
                "slope_deg": None if slope is None else float(slope),
                "capacity": capacity,
                "capacity_verified": bool(row["capacity_verified"]),
                "capacity_suspect_default": capacity == 300,
                "facilities": facilities,
                "facilities_known": bool(row["facilities_json"]),
                "krb_zone": krb_zone_of(krb_rings, lat, lng),
                "summit_km": float(geo.haversine_m(SUMMIT_LAT, SUMMIT_LNG, lat, lng)) / 1000.0,
                "source": "dataset:%s:%s" % (row["source"], row["kind"]),
                "source_id": row["source_id"],
                "license": row["license"],
                "snapshot_date": row["snapshot_date"],
            }
        )
    return out


def _pack_candidates(shelters, dem, krb_rings):
    out = []
    for entry in shelters:
        if not entry.get("active", True) or entry.get("type") not in TYPES or _is_dummy(entry):
            continue
        lat, lng = float(entry["lat"]), float(entry["lng"])
        facilities = [f for f in entry.get("facilities", []) if f in FACILITY_VOCAB]
        capacity = int(entry.get("capacity", 0) or 0)
        out.append(
            {
                "cand_id": "b%s" % entry["id"],
                "name": entry.get("name", ""),
                "type": entry["type"],
                "lat": lat,
                "lng": lng,
                "elevation_m": None if dem is None else dem.elevation(lat, lng),
                "slope_deg": None if dem is None else dem.slope_deg(lat, lng),
                "capacity": capacity,
                "capacity_verified": False,
                "capacity_suspect_default": capacity == 300,
                "facilities": sorted(set(facilities)),
                "facilities_known": bool(entry.get("facilities")),
                "krb_zone": krb_zone_of(krb_rings, lat, lng),
                "summit_km": float(geo.haversine_m(SUMMIT_LAT, SUMMIT_LNG, lat, lng)) / 1000.0,
                "source": "backend_pack",
                "source_id": str(entry["id"]),
                "license": "backend region pack",
                "snapshot_date": "",
            }
        )
    return out


def summit_circle(radius_km, steps=72):
    angles = np.linspace(0.0, 2.0 * np.pi, steps + 1)
    dlat = radius_km / 111.32
    dlng = dlat / np.cos(np.radians(SUMMIT_LAT))
    return np.column_stack([SUMMIT_LNG + dlng * np.cos(angles), SUMMIT_LAT + dlat * np.sin(angles)])


def load_context(snapshot_db=None, pack_dir=None, data_dir=None, refresh=False, open_only=True):
    snapshot_db = Path(snapshot_db) if snapshot_db else snapshot_copy(dst_dir=data_dir, refresh=refresh)
    data_dir = Path(data_dir) if data_dir else DEFAULT_DATA_DIR
    region, shelters, zones = load_region_pack(pack_dir)
    bbox = tuple(region.get("bbox", REGION_BBOX))
    dem = load_dem_from_snapshot(snapshot_db, cache_dir=data_dir)
    if open_only:
        krb_rings = {1: [], 2: [], 3: [summit_circle(OPEN_EXCLUSION_KM)]}
        rows = []
    else:
        krb_rings = load_krb_rings(snapshot_db)
        shelters = [s for s in shelters if not str(s.get("id", "")).startswith("tk-")]
        conn = _open_snapshot(snapshot_db)
        try:
            rows = _snapshot_candidates(conn, dem, krb_rings)
        finally:
            conn.close()
    pack_rows = _pack_candidates(shelters, dem, krb_rings)
    frame = pd.DataFrame(rows + pack_rows, columns=CANDIDATE_COLUMNS)
    inside = [geo.in_bbox(bbox, r.lat, r.lng) for r in frame.itertuples()]
    frame = frame[inside].reset_index(drop=True)
    notes = []
    if not pack_rows:
        notes.append("backend region pack holds no real posko or shelter entries, so there are no posko candidates")
    if dem is None:
        notes.append("no DEM tile in the snapshot, origin elevations are unavailable")
    return Context(
        bbox=bbox,
        summit=(SUMMIT_LAT, SUMMIT_LNG),
        candidates=frame,
        krb_rings=krb_rings,
        dem=dem,
        road_cells=load_road_cells(snapshot_db),
        pack_hazard_rings=pack_route_rings(zones),
        notes=notes,
    )
