import contextlib
import csv
import hashlib
import json
import math
import os
import re
import sqlite3
import time

from .errors import StoreError
from .util import haversine_km, hazard_of, role_of, utc_iso, valid_latlng

SCHEMA_VERSION = 2
DEFAULT_DB = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "data", "dataset.db")

SCHEMA = """
CREATE TABLE IF NOT EXISTS meta (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS raw_fetch (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    source TEXT NOT NULL,
    url TEXT NOT NULL,
    fetched_at TEXT NOT NULL,
    status INTEGER NOT NULL,
    etag TEXT,
    last_modified TEXT,
    sha256 TEXT NOT NULL,
    body BLOB,
    path TEXT,
    fetch_seq INTEGER NOT NULL DEFAULT 0,
    final_url TEXT,
    redacted INTEGER NOT NULL DEFAULT 0,
    UNIQUE (url, sha256)
);
CREATE INDEX IF NOT EXISTS raw_fetch_url ON raw_fetch (url, fetch_seq);
CREATE TABLE IF NOT EXISTS places (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    source TEXT NOT NULL,
    source_id TEXT NOT NULL,
    kind TEXT NOT NULL,
    name TEXT,
    lat REAL NOT NULL,
    lng REAL NOT NULL,
    elevation_m REAL,
    capacity INTEGER,
    facilities_json TEXT,
    address TEXT,
    tags_json TEXT,
    fetched_at TEXT NOT NULL,
    license TEXT,
    first_seen TEXT,
    snapshot_date TEXT,
    role TEXT,
    capacity_unit TEXT,
    capacity_source TEXT,
    capacity_verified INTEGER NOT NULL DEFAULT 0,
    duplicate_of INTEGER,
    UNIQUE (source, source_id)
);
CREATE INDEX IF NOT EXISTS places_kind ON places (kind);
CREATE TABLE IF NOT EXISTS hazard_zones (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    source TEXT NOT NULL,
    source_id TEXT NOT NULL,
    name TEXT,
    kind TEXT NOT NULL,
    geometry_json TEXT NOT NULL,
    props_json TEXT,
    fetched_at TEXT NOT NULL,
    license TEXT,
    UNIQUE (source, source_id)
);
CREATE TABLE IF NOT EXISTS events (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    source TEXT NOT NULL,
    source_id TEXT NOT NULL,
    type TEXT NOT NULL,
    start_ts INTEGER,
    end_ts INTEGER,
    lat REAL,
    lng REAL,
    magnitude REAL,
    depth_km REAL,
    region TEXT,
    props_json TEXT,
    fetched_at TEXT NOT NULL,
    license TEXT,
    start_date TEXT,
    ts_precision TEXT,
    mag_type TEXT,
    hazard TEXT,
    event_group_id TEXT,
    UNIQUE (source, source_id)
);
CREATE INDEX IF NOT EXISTS events_type ON events (type, start_ts);
CREATE TABLE IF NOT EXISTS road_cells (
    cell_id TEXT PRIMARY KEY,
    lat REAL NOT NULL,
    lng REAL NOT NULL,
    highway_counts_json TEXT NOT NULL,
    fetched_at TEXT NOT NULL,
    source TEXT NOT NULL,
    license TEXT
);
CREATE TABLE IF NOT EXISTS host_state (
    host TEXT PRIMARY KEY,
    blocked_until REAL,
    reason TEXT,
    last_end REAL
);
CREATE TABLE IF NOT EXISTS sources (
    source TEXT PRIMARY KEY,
    url TEXT,
    license TEXT,
    attribution TEXT,
    terms_note TEXT,
    last_run TEXT,
    rows INTEGER NOT NULL DEFAULT 0
);
"""

ADDED_COLUMNS = (
    ("raw_fetch", "final_url", "TEXT"),
    ("raw_fetch", "redacted", "INTEGER NOT NULL DEFAULT 0"),
    ("places", "first_seen", "TEXT"),
    ("places", "snapshot_date", "TEXT"),
    ("places", "role", "TEXT"),
    ("places", "capacity_unit", "TEXT"),
    ("places", "capacity_source", "TEXT"),
    ("places", "capacity_verified", "INTEGER NOT NULL DEFAULT 0"),
    ("places", "duplicate_of", "INTEGER"),
    ("events", "start_date", "TEXT"),
    ("events", "ts_precision", "TEXT"),
    ("events", "mag_type", "TEXT"),
    ("events", "hazard", "TEXT"),
    ("events", "event_group_id", "TEXT"),
    ("road_cells", "license", "TEXT"),
)

INDEXES = (
    "CREATE INDEX IF NOT EXISTS places_role ON places (role)",
    "CREATE INDEX IF NOT EXISTS events_hazard ON events (hazard, start_ts)",
    "CREATE INDEX IF NOT EXISTS events_group ON events (event_group_id)",
)

RAW_DROP_KEYS = frozenset(
    {"ket_detail", "tindak_ljt", "rekomendas", "pngn_akhir", "sdm_libat", "keterangan", "remark", "penjaga"}
)
EVENT_GROUP_WINDOW_S = 120
EVENT_GROUP_RADIUS_KM = 100.0
CSV_FORMULA_PREFIXES = ("=", "+", "-", "@", "\t", "\r")

DATA_TABLES = ("places", "hazard_zones", "events", "road_cells")
EXPORT_TABLES = ("places", "hazard_zones", "events", "road_cells", "sources", "raw_fetch")

BLOCKED_KEY = re.compile(
    r"phone|telepon|telp|email|e-mail|fax|contact|whatsapp|ktp|penjaga|petugas|password|token|secret|"
    r"website|facebook|instagram|twitter|tiktok|youtube|(?:^|[:_])(?:nik|wa|url)(?:$|[:_])",
    re.I,
)
BLOCKED_VALUE = re.compile(
    r"[\w.+-]+@[\w-]+\.[\w.-]+|(?<![\d.,-])(?:\+62|62|0)[\s-]?\d{2,4}[\s-]?\d{3,4}[\s-]?\d{3,5}(?!\d)"
)


def default_db_path():
    return os.environ.get("DATASET_DB") or DEFAULT_DB


def clean_text(value):
    if value is None:
        return None
    text = str(value).strip()
    if not text or BLOCKED_VALUE.search(text):
        return None
    return text


def scrub(value):
    if isinstance(value, dict):
        out = {}
        for key, item in value.items():
            if BLOCKED_KEY.search(str(key)):
                continue
            cleaned = scrub(item)
            if cleaned is None:
                continue
            out[str(key)] = cleaned
        return out
    if isinstance(value, (list, tuple)):
        items = [scrub(v) for v in value]
        return [v for v in items if v is not None]
    if isinstance(value, str):
        return value if not BLOCKED_VALUE.search(value) else None
    if isinstance(value, float) and not math.isfinite(value):
        return None
    return value


def dumps(value):
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"), sort_keys=True, allow_nan=False)


def redact(value):
    if isinstance(value, dict):
        return {
            str(k): redact(v)
            for k, v in value.items()
            if not BLOCKED_KEY.search(str(k)) and str(k).lower() not in RAW_DROP_KEYS
        }
    if isinstance(value, list):
        return [redact(v) for v in value]
    if isinstance(value, str):
        return None if BLOCKED_VALUE.search(value) else value
    if isinstance(value, float) and not math.isfinite(value):
        return None
    return value


def redact_body(body):
    if not body:
        return body, False
    head = body.lstrip()[:1]
    if head not in (b"{", b"["):
        return body, False
    try:
        data = json.loads(body.decode("utf-8"))
    except (ValueError, UnicodeDecodeError):
        return body, False
    cleaned = redact(data)
    text = json.dumps(cleaned, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
    return text.encode("utf-8"), True


def csv_safe(value):
    if isinstance(value, str) and value.startswith(CSV_FORMULA_PREFIXES):
        return "'" + value
    return value


def _json_or_none(value):
    if value is None:
        return None
    cleaned = scrub(value)
    if cleaned in ({}, []):
        return None
    return dumps(cleaned)


class Store:
    def __init__(self, path=None, time_func=time.time):
        self.path = path or default_db_path()
        self._time = time_func
        if self.path != ":memory:":
            folder = os.path.dirname(os.path.abspath(self.path))
            os.makedirs(folder, exist_ok=True)
        self.conn = sqlite3.connect(self.path, isolation_level=None)
        self.conn.row_factory = sqlite3.Row
        self.conn.execute("PRAGMA journal_mode=WAL")
        self.conn.execute("PRAGMA foreign_keys=ON")
        self.conn.execute("PRAGMA busy_timeout=5000")
        self._depth = 0
        try:
            self._migrate()
        except BaseException:
            self.conn.close()
            raise

    def _migrate(self):
        self.conn.executescript(SCHEMA)
        row = self.conn.execute("SELECT value FROM meta WHERE key='schema_version'").fetchone()
        previous = None
        if row is not None:
            previous = int(row["value"])
            if previous > SCHEMA_VERSION:
                raise StoreError("database schema %s is newer than supported %d" % (row["value"], SCHEMA_VERSION))
        for table, column, decl in ADDED_COLUMNS:
            existing = {r["name"] for r in self.conn.execute("PRAGMA table_info(%s)" % table)}
            if column not in existing:
                self.conn.execute("ALTER TABLE %s ADD COLUMN %s %s" % (table, column, decl))
        for statement in INDEXES:
            self.conn.execute(statement)
        if previous is None:
            self.conn.execute("INSERT INTO meta(key, value) VALUES('schema_version', ?)", (str(SCHEMA_VERSION),))
        elif previous < SCHEMA_VERSION:
            self._upgrade_data()
            self.conn.execute("UPDATE meta SET value = ? WHERE key = 'schema_version'", (str(SCHEMA_VERSION),))

    def _upgrade_data(self):
        self.conn.execute("UPDATE places SET first_seen = fetched_at WHERE first_seen IS NULL")
        for (kind,) in self.conn.execute("SELECT DISTINCT kind FROM places").fetchall():
            self.conn.execute("UPDATE places SET role = ? WHERE kind = ? AND role IS NULL", (role_of(kind), kind))
        for (kind,) in self.conn.execute("SELECT DISTINCT type FROM events").fetchall():
            self.conn.execute("UPDATE events SET hazard = ? WHERE type = ? AND hazard IS NULL", (hazard_of(kind), kind))
        self.conn.execute("UPDATE road_cells SET license = ? WHERE license IS NULL AND source = 'osm'", ("ODbL 1.0 (c) OpenStreetMap contributors",))
        self.redact_raw_fetch()
        self.conn.execute("VACUUM")
        self.conn.execute("PRAGMA wal_checkpoint(TRUNCATE)")

    def redact_raw_fetch(self):
        changed = 0
        rows = self.conn.execute("SELECT id FROM raw_fetch WHERE redacted = 0 AND body IS NOT NULL").fetchall()
        for row in rows:
            body = self.conn.execute("SELECT body FROM raw_fetch WHERE id = ?", (row["id"],)).fetchone()["body"]
            cleaned, did = redact_body(body.encode("utf-8") if isinstance(body, str) else bytes(body))
            if did:
                self.conn.execute("UPDATE raw_fetch SET body = ?, redacted = 1 WHERE id = ?", (cleaned, row["id"]))
                changed += 1
        return changed

    def schema_version(self):
        return int(self.conn.execute("SELECT value FROM meta WHERE key='schema_version'").fetchone()["value"])

    def journal_mode(self):
        return self.conn.execute("PRAGMA journal_mode").fetchone()[0]

    def epoch(self):
        return self._time()

    def now_iso(self):
        return utc_iso(self._time())

    def close(self):
        self.conn.close()

    @contextlib.contextmanager
    def transaction(self):
        if self._depth == 0:
            self.conn.execute("BEGIN")
        self._depth += 1
        try:
            yield
        except BaseException:
            self._depth -= 1
            if self._depth == 0:
                self.conn.execute("ROLLBACK")
            raise
        else:
            self._depth -= 1
            if self._depth == 0:
                self.conn.execute("COMMIT")

    def latest_fetch(self, url):
        return self.conn.execute(
            "SELECT id, source, url, fetched_at, status, etag, last_modified, sha256, body, final_url FROM raw_fetch "
            "WHERE url = ? ORDER BY fetch_seq DESC, id DESC LIMIT 1",
            (url,),
        ).fetchone()

    def save_fetch(self, source, url, status, etag, last_modified, body, final_url=None):
        sha = hashlib.sha256(body).hexdigest()
        stored, redacted = redact_body(body)
        self.conn.execute(
            "INSERT INTO raw_fetch(source, url, fetched_at, status, etag, last_modified, sha256, body, fetch_seq, "
            "final_url, redacted) "
            "VALUES(?,?,?,?,?,?,?,?,(SELECT COALESCE(MAX(fetch_seq), 0) + 1 FROM raw_fetch),?,?) "
            "ON CONFLICT(url, sha256) DO UPDATE SET "
            "fetched_at=excluded.fetched_at, status=excluded.status, etag=excluded.etag, "
            "last_modified=excluded.last_modified, source=excluded.source, fetch_seq=excluded.fetch_seq, "
            "final_url=excluded.final_url",
            (source, url, self.now_iso(), status, etag, last_modified, sha, stored, final_url, 1 if redacted else 0),
        )
        return sha

    def host_state(self, host):
        return self.conn.execute("SELECT host, blocked_until, reason, last_end FROM host_state WHERE host = ?", (host,)).fetchone()

    def block_host(self, host, until_epoch, reason):
        self.conn.execute(
            "INSERT INTO host_state(host, blocked_until, reason) VALUES(?,?,?) "
            "ON CONFLICT(host) DO UPDATE SET blocked_until = MAX(COALESCE(host_state.blocked_until, 0), excluded.blocked_until), "
            "reason = excluded.reason",
            (host, float(until_epoch), reason),
        )

    def unblock_host(self, host):
        self.conn.execute("UPDATE host_state SET blocked_until = NULL, reason = NULL WHERE host = ?", (host,))

    def record_request_end(self, host, epoch):
        self.conn.execute(
            "INSERT INTO host_state(host, last_end) VALUES(?,?) ON CONFLICT(host) DO UPDATE SET last_end = excluded.last_end",
            (host, float(epoch)),
        )

    def touch_fetch(self, fetch_id):
        self.conn.execute(
            "UPDATE raw_fetch SET fetched_at = ?, fetch_seq = (SELECT COALESCE(MAX(fetch_seq), 0) + 1 FROM raw_fetch) "
            "WHERE id = ?",
            (self.now_iso(), fetch_id),
        )

    def upsert_place(
        self,
        source,
        source_id,
        kind,
        name,
        lat,
        lng,
        elevation_m=None,
        capacity=None,
        facilities=None,
        address=None,
        tags=None,
        license=None,
        snapshot_date=None,
        capacity_unit=None,
        capacity_source=None,
        capacity_verified=False,
        role=None,
    ):
        if not valid_latlng(lat, lng):
            raise ValueError("invalid coordinates for %s/%s" % (source, source_id))
        if capacity is None:
            capacity_unit = capacity_source = None
            capacity_verified = False
        now = self.now_iso()
        self.conn.execute(
            "INSERT INTO places(source, source_id, kind, name, lat, lng, elevation_m, capacity, facilities_json, "
            "address, tags_json, fetched_at, license, first_seen, snapshot_date, role, capacity_unit, capacity_source, "
            "capacity_verified) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?) "
            "ON CONFLICT(source, source_id) DO UPDATE SET kind=excluded.kind, name=excluded.name, lat=excluded.lat, "
            "lng=excluded.lng, elevation_m=excluded.elevation_m, capacity=excluded.capacity, "
            "facilities_json=excluded.facilities_json, address=excluded.address, tags_json=excluded.tags_json, "
            "fetched_at=excluded.fetched_at, license=excluded.license, "
            "first_seen=COALESCE(places.first_seen, excluded.first_seen), snapshot_date=excluded.snapshot_date, "
            "role=excluded.role, capacity_unit=excluded.capacity_unit, capacity_source=excluded.capacity_source, "
            "capacity_verified=excluded.capacity_verified",
            (
                source,
                str(source_id),
                kind,
                clean_text(name),
                float(lat),
                float(lng),
                elevation_m,
                capacity,
                _json_or_none(facilities),
                clean_text(address),
                _json_or_none(tags),
                now,
                license,
                now,
                snapshot_date,
                role or role_of(kind),
                capacity_unit,
                capacity_source,
                1 if capacity_verified else 0,
            ),
        )

    def mark_duplicate_places(self, source):
        self.conn.execute("UPDATE places SET duplicate_of = NULL WHERE source = ?", (source,))
        rows = self.conn.execute(
            "SELECT id, kind, name, lat, lng FROM places WHERE source = ? AND name IS NOT NULL ORDER BY id", (source,)
        ).fetchall()
        first = {}
        duplicates = 0
        for row in rows:
            key = (row["kind"], row["name"].strip().lower(), round(row["lat"], 5), round(row["lng"], 5))
            canonical = first.get(key)
            if canonical is None:
                first[key] = row["id"]
                continue
            self.conn.execute("UPDATE places SET duplicate_of = ? WHERE id = ?", (canonical, row["id"]))
            duplicates += 1
        return duplicates

    def upsert_hazard_zone(self, source, source_id, name, kind, geometry, props=None, license=None):
        self.conn.execute(
            "INSERT INTO hazard_zones(source, source_id, name, kind, geometry_json, props_json, fetched_at, license) "
            "VALUES(?,?,?,?,?,?,?,?) ON CONFLICT(source, source_id) DO UPDATE SET name=excluded.name, "
            "kind=excluded.kind, geometry_json=excluded.geometry_json, props_json=excluded.props_json, "
            "fetched_at=excluded.fetched_at, license=excluded.license",
            (
                source,
                str(source_id),
                clean_text(name),
                kind,
                dumps(geometry),
                _json_or_none(props),
                self.now_iso(),
                license,
            ),
        )

    def upsert_event(
        self,
        source,
        source_id,
        type,
        start_ts=None,
        end_ts=None,
        lat=None,
        lng=None,
        magnitude=None,
        depth_km=None,
        region=None,
        props=None,
        license=None,
        merge_props=False,
        start_date=None,
        ts_precision=None,
        mag_type=None,
        hazard=None,
    ):
        if lat is not None and lng is not None and not valid_latlng(lat, lng):
            raise ValueError("invalid coordinates for %s/%s" % (source, source_id))
        merged = props
        if merge_props:
            row = self.conn.execute(
                "SELECT props_json FROM events WHERE source = ? AND source_id = ?", (source, str(source_id))
            ).fetchone()
            if row is not None and row["props_json"]:
                merged = dict(json.loads(row["props_json"]))
                merged.update(props or {})
        self.conn.execute(
            "INSERT INTO events(source, source_id, type, start_ts, end_ts, lat, lng, magnitude, depth_km, region, "
            "props_json, fetched_at, license, start_date, ts_precision, mag_type, hazard) "
            "VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?) "
            "ON CONFLICT(source, source_id) DO UPDATE SET type=excluded.type, start_ts=excluded.start_ts, "
            "end_ts=excluded.end_ts, lat=excluded.lat, lng=excluded.lng, magnitude=excluded.magnitude, "
            "depth_km=excluded.depth_km, region=excluded.region, props_json=excluded.props_json, "
            "fetched_at=excluded.fetched_at, license=excluded.license, start_date=excluded.start_date, "
            "ts_precision=excluded.ts_precision, mag_type=excluded.mag_type, hazard=excluded.hazard",
            (
                source,
                str(source_id),
                type,
                start_ts,
                end_ts,
                lat,
                lng,
                magnitude,
                depth_km,
                clean_text(region),
                _json_or_none(merged),
                self.now_iso(),
                license,
                start_date,
                ts_precision,
                mag_type,
                hazard or hazard_of(type),
            ),
        )

    def link_event_groups(self):
        self.conn.execute("UPDATE events SET event_group_id = NULL WHERE hazard = 'earthquake'")
        rows = self.conn.execute(
            "SELECT id, source, start_ts, lat, lng FROM events WHERE hazard = 'earthquake' AND start_ts IS NOT NULL "
            "AND lat IS NOT NULL AND lng IS NOT NULL ORDER BY start_ts, id"
        ).fetchall()
        active = []
        assigned = []
        for row in rows:
            active = [c for c in active if row["start_ts"] - c["last_ts"] <= EVENT_GROUP_WINDOW_S]
            target = None
            for cluster in active:
                if row["source"] in cluster["sources"]:
                    continue
                if any(
                    abs(row["start_ts"] - m["start_ts"]) <= EVENT_GROUP_WINDOW_S
                    and haversine_km(row["lat"], row["lng"], m["lat"], m["lng"]) <= EVENT_GROUP_RADIUS_KM
                    for m in cluster["members"]
                ):
                    target = cluster
                    break
            if target is None:
                first = row
                target = {
                    "key": "eq-%d-%.1f-%.1f" % (first["start_ts"], first["lat"], first["lng"]),
                    "members": [],
                    "sources": set(),
                    "last_ts": row["start_ts"],
                }
                active.append(target)
            target["members"].append(row)
            target["sources"].add(row["source"])
            target["last_ts"] = row["start_ts"]
            assigned.append((target["key"], row["id"]))
        for key, event_id in assigned:
            self.conn.execute("UPDATE events SET event_group_id = ? WHERE id = ?", (key, event_id))
        return len({key for key, _ in assigned})

    def upsert_road_cell(self, cell_id, lat, lng, counts, source, license=None):
        self.conn.execute(
            "INSERT INTO road_cells(cell_id, lat, lng, highway_counts_json, fetched_at, source, license) "
            "VALUES(?,?,?,?,?,?,?) "
            "ON CONFLICT(cell_id) DO UPDATE SET lat=excluded.lat, lng=excluded.lng, "
            "highway_counts_json=excluded.highway_counts_json, fetched_at=excluded.fetched_at, source=excluded.source, "
            "license=excluded.license",
            (cell_id, lat, lng, dumps(scrub(counts)), self.now_iso(), source, license),
        )

    def register_source(self, meta):
        self.conn.execute(
            "INSERT INTO sources(source, url, license, attribution, terms_note) VALUES(?,?,?,?,?) "
            "ON CONFLICT(source) DO UPDATE SET url=excluded.url, license=excluded.license, "
            "attribution=excluded.attribution, terms_note=excluded.terms_note",
            (meta["name"], meta["url"], meta["license"], meta["attribution"], meta["terms_note"]),
        )

    def finish_source(self, name):
        rows = self.count_source_rows(name)
        self.conn.execute(
            "UPDATE sources SET last_run = ?, rows = ? WHERE source = ?", (self.now_iso(), rows, name)
        )
        return rows

    def count_source_rows(self, name):
        total = 0
        for table in DATA_TABLES:
            total += self.conn.execute("SELECT COUNT(*) FROM %s WHERE source = ?" % table, (name,)).fetchone()[0]
        return total

    def count(self, table, source=None):
        if table not in EXPORT_TABLES:
            raise ValueError("unknown table %s" % table)
        if source is None:
            return self.conn.execute("SELECT COUNT(*) FROM %s" % table).fetchone()[0]
        return self.conn.execute("SELECT COUNT(*) FROM %s WHERE source = ?" % table, (source,)).fetchone()[0]

    def counts_by_source(self, table):
        rows = self.conn.execute(
            "SELECT source, COUNT(*) AS n FROM %s GROUP BY source ORDER BY source" % table
        ).fetchall()
        return {r["source"]: r["n"] for r in rows}

    def kinds_by_source(self, table):
        column = "type" if table == "events" else "kind"
        rows = self.conn.execute(
            "SELECT source, %s AS k, COUNT(*) AS n FROM %s GROUP BY source, %s ORDER BY source, %s"
            % (column, table, column, column)
        ).fetchall()
        return [(r["source"], r["k"], r["n"]) for r in rows]

    def source_rows(self):
        return self.conn.execute("SELECT * FROM sources ORDER BY source").fetchall()

    def export_csv(self, table, fileobj):
        if table not in EXPORT_TABLES:
            raise ValueError("unknown table %s" % table)
        columns = [r["name"] for r in self.conn.execute("PRAGMA table_info(%s)" % table)]
        if table == "raw_fetch":
            columns = [c for c in columns if c not in ("body",)]
        writer = csv.writer(fileobj, lineterminator="\n")
        writer.writerow(columns)
        cursor = self.conn.execute("SELECT %s FROM %s ORDER BY 1" % (", ".join(columns), table))
        count = 0
        for row in cursor:
            writer.writerow([csv_safe(row[c]) for c in columns])
            count += 1
        return count
