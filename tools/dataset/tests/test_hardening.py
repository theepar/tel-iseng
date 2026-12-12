import contextlib
import csv
import gzip
import hashlib
import io
import json
import os
import sqlite3
import tempfile
import unittest
import urllib.parse
from unittest import mock

from dataset import cli, http, sources
from dataset.errors import (
    CircuitOpen,
    DatasetError,
    HostBlocked,
    HostDenied,
    NetworkError,
    OfflineMiss,
    RedirectRefused,
    RequestCapReached,
    ResponseTooLarge,
    RetryAfterTooLong,
    SourceLimitExceeded,
)
from dataset.http import PoliteClient
from dataset.sources import BLOCKED, BLOCKED_HOSTS, bmkg, diy, osm, sleman, usgs
from dataset.store import CSV_FORMULA_PREFIXES, Store, csv_safe, dumps, redact_body
from dataset.util import (
    hazard_of,
    leading_float,
    leading_int,
    normalize_token,
    plausible_elevation,
    role_of,
)

from .support import FakeServer, FakeTime

BBOX = (110.15, -7.85, 110.6, -7.35)


def make_client(store=None, fake=None, **kwargs):
    options = {"min_interval": 0.0, "respect_robots": False, "use_env_proxy": False}
    if fake is not None:
        options["sleep"] = fake.sleep
        options["clock"] = fake.clock
    options.update(kwargs)
    return PoliteClient(store, **options)


class Base(unittest.TestCase):
    def setUp(self):
        self.server = FakeServer().start()
        self.addCleanup(self.server.stop)
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.dbpath = os.path.join(self.tmp.name, "h.db")
        self.now = [1797000000.0]

    def store(self):
        store = Store(self.dbpath, time_func=lambda: self.now[0])
        self.addCleanup(store.close)
        return store

    def url(self, path):
        return self.server.base + path


class TestTransactionsKeepCache(Base):
    def route(self, fail_year=None):
        def handler(request):
            query = urllib.parse.parse_qs(request.path.partition("?")[2])
            year = int(query["starttime"][0][:4])
            if year == fail_year:
                return 500, {}, b""
            feature = {
                "type": "Feature",
                "id": "ev%d" % year,
                "properties": {"mag": 4.0, "time": 1700000000000, "type": "earthquake", "magType": "mb"},
                "geometry": {"coordinates": [110.4, -7.5, 10]},
            }
            return 200, {}, json.dumps({"features": [feature]}).encode("utf-8")

        return handler

    def limits(self):
        return sources.source_limits(
            "usgs",
            {"base_urls": {"usgs": self.server.base + "/fdsnws/event/1/"}, "usgs_start_year": 2024, "usgs_page_size": 2000},
        )

    def setUp(self):
        super().setUp()
        self.server.add_json("/fdsnws/event/1/count", {"count": 5000})

    def test_failure_keeps_pages_already_fetched(self):
        store = self.store()
        self.server.add("/fdsnws/event/1/query", self.route(fail_year=2026))
        client = make_client(store, FakeTime())
        with self.assertRaises(CircuitOpen):
            usgs.collect(client, store, BBOX, self.limits())
        self.assertEqual(store.count("events", "usgs"), 2)
        self.assertEqual(store.count("raw_fetch"), 3)
        hits_before = len(self.server.hits("/fdsnws/event/1/query"))
        self.now[0] += 2000
        self.server.add("/fdsnws/event/1/query", self.route())
        client = make_client(store, FakeTime())
        result = usgs.collect(client, store, BBOX, self.limits())
        self.assertEqual(result["events"], 3)
        self.assertEqual(len(self.server.hits("/fdsnws/event/1/query")) - hits_before, 1)
        self.assertEqual(len(self.server.hits("/fdsnws/event/1/count")), 1)

    def test_request_cap_makes_progress(self):
        store = self.store()
        self.server.add("/fdsnws/event/1/query", self.route())
        with self.assertRaises(RequestCapReached):
            usgs.collect(make_client(store, FakeTime(), max_requests=3), store, BBOX, self.limits())
        self.assertEqual(store.count("events", "usgs"), 2)
        usgs.collect(make_client(store, FakeTime(), max_requests=3), store, BBOX, self.limits())
        self.assertEqual(store.count("events", "usgs"), 3)
        self.assertEqual(len(self.server.hits("/fdsnws/event/1/query")), 3)

    def test_diy_paging_keeps_pages(self):
        store = self.store()

        def feature(n):
            return {"attributes": {"OBJECTID": n, "x": 110.4, "y": -7.5, "jns_kjdn": "Banjir"}}

        def route(request):
            offset = int(urllib.parse.parse_qs(request.path.partition("?")[2])["resultOffset"][0])
            if offset == 2 and self.fail_diy:
                return 500, {}, b""
            body = {"features": [feature(offset + 1), feature(offset + 2)], "exceededTransferLimit": offset < 4}
            return 200, {}, json.dumps(body).encode("utf-8")

        self.fail_diy = True
        self.server.add("/q", route)
        limits = sources.source_limits("diy", {"base_urls": {"diy": self.server.base + "/q"}, "diy_page_size": 2})
        with self.assertRaises(CircuitOpen):
            diy.collect(make_client(store, FakeTime()), store, BBOX, limits)
        self.assertEqual(store.count("events", "diy"), 2)
        self.now[0] += 2000
        self.fail_diy = False
        diy.collect(make_client(store, FakeTime()), store, BBOX, limits)
        self.assertEqual(store.count("events", "diy"), 6)
        zero = [h for h in self.server.hits("/q") if "resultOffset=0" in h["query"]]
        self.assertEqual(len(zero), 1)


class TestHostState(Base):
    def test_long_retry_after_blocks_host_in_run(self):
        self.server.add("/a", (429, {"Retry-After": "3600"}, b""))
        self.server.add("/b", (200, {}, b"ok"))
        client = make_client(fake=FakeTime())
        with self.assertRaises(RetryAfterTooLong):
            client.fetch(self.url("/a"))
        with self.assertRaises(HostBlocked):
            client.fetch(self.url("/b"))
        self.assertEqual(self.server.hits("/b"), [])

    def test_long_retry_after_survives_new_client(self):
        store = self.store()
        self.server.add("/a", (429, {"Retry-After": "3600"}, b""))
        self.server.add("/b", (200, {}, b"ok"))
        with self.assertRaises(RetryAfterTooLong):
            make_client(store, FakeTime()).fetch(self.url("/a"))
        for _ in range(2):
            with self.assertRaises(HostBlocked):
                make_client(store, FakeTime()).fetch(self.url("/a"))
        self.assertEqual(len(self.server.hits("/a")), 1)
        self.now[0] += 3601
        self.assertEqual(make_client(store, FakeTime()).fetch(self.url("/b")).body, b"ok")

    def test_breaker_survives_new_client(self):
        store = self.store()
        self.server.add("/a", (500, {}, b""))
        self.server.add("/b", (200, {}, b"ok"))
        with self.assertRaises(CircuitOpen):
            make_client(store, FakeTime(), breaker_threshold=3).fetch(self.url("/a"))
        hits = len(self.server.hits())
        with self.assertRaises(HostBlocked):
            make_client(store, FakeTime()).fetch(self.url("/b"))
        self.assertEqual(len(self.server.hits()), hits)
        self.now[0] += 901
        self.assertEqual(make_client(store, FakeTime()).fetch(self.url("/b")).body, b"ok")

    def test_exit_code_for_blocked_host_is_circuit(self):
        self.assertEqual(cli.exit_code_for(HostBlocked("x")), cli.EXIT_CIRCUIT)

    def test_interval_measured_from_response_end(self):
        fake = FakeTime()

        def slow(request):
            fake.now += 0.5
            return 200, {}, b"x"

        self.server.add("/a", slow)
        self.server.add("/b", (200, {}, b"x"))
        client = make_client(fake=fake, min_interval=1.0)
        client.fetch(self.url("/a"))
        client.fetch(self.url("/b"))
        self.assertEqual(len(fake.slept), 1)
        self.assertAlmostEqual(fake.slept[0], 1.0, places=3)

    def test_interval_persisted_between_clients(self):
        store = self.store()
        self.server.add("/a", (200, {}, b"x"))
        self.server.add("/b", (200, {}, b"x"))
        make_client(store, FakeTime(), min_interval=2.0).fetch(self.url("/a"))
        self.now[0] += 0.5
        second = FakeTime()
        make_client(store, second, min_interval=2.0).fetch(self.url("/b"))
        self.assertEqual(len(second.slept), 1)
        self.assertAlmostEqual(second.slept[0], 1.5, places=3)
        self.now[0] += 10
        third = FakeTime()
        self.server.add("/c", (200, {}, b"x"))
        make_client(store, third, min_interval=2.0).fetch(self.url("/c"))
        self.assertEqual(third.slept, [])


class TestRedirectsAndDenylist(Base):
    def test_cross_host_redirect_refused_by_default(self):
        other = FakeServer().start()
        self.addCleanup(other.stop)
        other.add("/data", (200, {}, b"foreign"))
        self.server.add("/r", (302, {"Location": other.base + "/data"}, b""))
        client = make_client()
        with self.assertRaises(RedirectRefused):
            client.fetch(self.url("/r"))
        self.assertEqual(other.log, [])
        self.assertEqual(client.redirect_log, [(self.url("/r"), other.base + "/data", "refused")])

    def test_allowed_redirect_records_final_url(self):
        store = self.store()
        other = FakeServer().start()
        self.addCleanup(other.stop)
        other.add("/data", (200, {}, b"foreign"))
        self.server.add("/r", (302, {"Location": other.base + "/data"}, b""))
        client = make_client(store, allowed_redirect_hosts=[other.netloc])
        client.fetch(self.url("/r"), source="usgs")
        row = store.conn.execute("SELECT url, final_url, source FROM raw_fetch").fetchone()
        self.assertEqual(row["url"], self.url("/r"))
        self.assertEqual(row["final_url"], other.base + "/data")

    def test_redirect_to_blocked_host_refused(self):
        self.server.add("/r", (302, {"Location": "http://magma.esdm.go.id/x"}, b""))
        client = make_client(allowed_redirect_hosts=["magma.esdm.go.id"])
        with self.assertRaises(HostDenied):
            client.fetch(self.url("/r"))

    def test_blocked_host_refused_without_request(self):
        client = make_client(blocked_hosts=["127.0.0.1"])
        with self.assertRaises(HostDenied):
            client.fetch(self.url("/a"))
        self.assertEqual(self.server.log, [])
        self.assertEqual(client.requests_made, 0)

    def test_blocked_host_refused_in_dry_run(self):
        client = make_client(blocked_hosts=["127.0.0.1"], dry_run=True)
        with self.assertRaises(HostDenied):
            client.fetch(self.url("/a"))

    def test_explicit_override_allows_blocked_host(self):
        self.server.add("/a", (200, {}, b"ok"))
        client = make_client(blocked_hosts=["127.0.0.1"], allow_hosts=["127.0.0.1"])
        self.assertEqual(client.fetch(self.url("/a")).body, b"ok")

    def test_default_denylist_blocks_real_hosts(self):
        client = make_client()
        for host in ("magma.esdm.go.id", "tanahair.indonesia.go.id", "gis.bnpb.go.id"):
            with self.assertRaises(HostDenied):
                client.fetch("https://%s/x" % host)
        self.assertEqual(client.requests_made, 0)

    def test_denylist_consistent_with_documentation_and_sources(self):
        text = " ".join(name for name, _ in BLOCKED)
        for host in BLOCKED_HOSTS:
            self.assertIn(host, text)
        for name in sources.NAMES:
            module = sources.load(name)
            base = getattr(module, "DEFAULT_BASE", "")
            if base:
                self.assertNotIn(urllib.parse.urlsplit(base).hostname, BLOCKED_HOSTS)

    def test_cli_base_url_to_blocked_host_is_refused(self):
        out, err = io.StringIO(), io.StringIO()

        def build(store, args):
            return PoliteClient(
                store, min_interval=0.0, use_env_proxy=False, max_requests=args.max_requests, allow_hosts=args.allow_host
            )

        with contextlib.redirect_stderr(err):
            code = cli.main(
                ["--db", self.dbpath, "collect", "usgs", "--base-url", "usgs=https://magma.esdm.go.id/"],
                client_factory=build,
                out=out,
            )
        self.assertEqual(code, cli.EXIT_REFUSED)
        self.assertIn("HostDenied", err.getvalue())


class TestResponseHandling(Base):
    def test_gzip_bomb_refused(self):
        bomb = gzip.compress(b"\0" * (6 * 1024 * 1024))
        self.assertLess(len(bomb), 100000)
        self.server.add("/a", (200, {"Content-Encoding": "gzip"}, bomb))
        with self.assertRaises(ResponseTooLarge):
            make_client(max_body_bytes=1024 * 1024).fetch(self.url("/a"))

    def test_gzip_under_cap_accepted(self):
        self.server.add("/a", (200, {"Content-Encoding": "gzip"}, gzip.compress(b"hello" * 100)))
        self.assertEqual(make_client(max_body_bytes=1024 * 1024).fetch(self.url("/a")).body, b"hello" * 100)

    def test_truncated_gzip_is_network_error(self):
        data = gzip.compress(b"hello" * 1000)
        self.server.add("/a", (200, {"Content-Encoding": "gzip"}, data[:-8]))
        with self.assertRaises(NetworkError):
            make_client(fake=FakeTime(), max_retries=0).fetch(self.url("/a"))

    def test_user_agent_has_contact_and_env_override(self):
        self.assertIn("+https://", http.DEFAULT_USER_AGENT)
        with mock.patch.dict(os.environ, {http.USER_AGENT_ENV: "tel-iseng-dataset/1.0 (+mailto:ops@example.org)"}):
            self.assertEqual(http.resolve_user_agent(), "tel-iseng-dataset/1.0 (+mailto:ops@example.org)")
        with mock.patch.dict(os.environ, {http.USER_AGENT_ENV: "curl/8"}):
            self.assertEqual(http.resolve_user_agent(), http.DEFAULT_USER_AGENT)
        with mock.patch.dict(os.environ, {}, clear=False):
            os.environ.pop(http.USER_AGENT_ENV, None)
            self.assertEqual(http.resolve_user_agent(), http.DEFAULT_USER_AGENT)

    def test_offline_never_touches_network(self):
        store = self.store()
        self.server.add("/a", (200, {}, b"cached"))
        make_client(store).fetch(self.url("/a"))
        hits = len(self.server.log)
        self.now[0] += 10 ** 7
        client = make_client(store, offline=True)
        self.assertEqual(client.fetch(self.url("/a")).body, b"cached")
        with self.assertRaises(OfflineMiss):
            client.fetch(self.url("/missing"))
        self.assertEqual(len(self.server.log), hits)


class TestRawBodyRedaction(Base):
    def test_body_redacted_before_save_but_caller_gets_original(self):
        store = self.store()
        payload = {
            "features": [
                {
                    "attributes": {
                        "objectid": 1,
                        "penjaga": "Suwondo",
                        "sdm_libat": "3 orang",
                        "ket_detail": "free text",
                        "jns_kjdn": "Banjir",
                        "note": "call 081234567890",
                    }
                }
            ]
        }
        body = json.dumps(payload).encode("utf-8")
        self.server.add("/a", (200, {}, body))
        response = make_client(store).fetch(self.url("/a"))
        self.assertIn(b"Suwondo", response.body)
        row = store.conn.execute("SELECT body, redacted, sha256 FROM raw_fetch").fetchone()
        stored = bytes(row["body"]).decode("utf-8")
        for secret in ("Suwondo", "sdm_libat", "ket_detail", "free text", "081234567890", "penjaga"):
            self.assertNotIn(secret, stored)
        self.assertIn("Banjir", stored)
        self.assertEqual(row["redacted"], 1)
        self.assertEqual(row["sha256"], hashlib.sha256(body).hexdigest())
        self.assertEqual(store.conn.execute("SELECT COUNT(*) FROM raw_fetch WHERE body LIKE '%penjaga%'").fetchone()[0], 0)

    def test_non_json_body_untouched(self):
        self.assertEqual(redact_body(b"User-agent: *\n"), (b"User-agent: *\n", False))
        self.assertEqual(redact_body(b"{broken"), (b"{broken", False))
        self.assertEqual(redact_body(b""), (b"", False))

    def test_redacted_nan_becomes_null(self):
        body, did = redact_body(b'{"a": NaN, "b": [1, 2]}')
        self.assertTrue(did)
        self.assertEqual(json.loads(body), {"a": None, "b": [1, 2]})

    def test_cached_body_still_parses(self):
        store = self.store()
        data = {"features": [{"attributes": {"OBJECTID": 5, "x": 110.4, "y": -7.5, "jns_kjdn": "Banjir", "sdm_libat": "2"}}]}
        self.server.add("/q", (200, {}, json.dumps(data).encode("utf-8")))
        limits = sources.source_limits("diy", {"base_urls": {"diy": self.server.base + "/q"}})
        diy.collect(make_client(store, FakeTime()), store, BBOX, limits)
        diy.collect(make_client(store, FakeTime()), store, BBOX, limits)
        self.assertEqual(len(self.server.hits("/q")), 1)
        self.assertEqual(store.count("events", "diy"), 1)

    def test_migration_redacts_existing_rows_and_adds_columns(self):
        conn = sqlite3.connect(self.dbpath)
        conn.executescript(
            """
            CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
            INSERT INTO meta VALUES('schema_version','1');
            CREATE TABLE raw_fetch (id INTEGER PRIMARY KEY AUTOINCREMENT, source TEXT NOT NULL, url TEXT NOT NULL,
              fetched_at TEXT NOT NULL, status INTEGER NOT NULL, etag TEXT, last_modified TEXT, sha256 TEXT NOT NULL,
              body BLOB, path TEXT, fetch_seq INTEGER NOT NULL DEFAULT 0, UNIQUE (url, sha256));
            CREATE TABLE places (id INTEGER PRIMARY KEY AUTOINCREMENT, source TEXT NOT NULL, source_id TEXT NOT NULL,
              kind TEXT NOT NULL, name TEXT, lat REAL NOT NULL, lng REAL NOT NULL, elevation_m REAL, capacity INTEGER,
              facilities_json TEXT, address TEXT, tags_json TEXT, fetched_at TEXT NOT NULL, license TEXT,
              UNIQUE (source, source_id));
            CREATE TABLE events (id INTEGER PRIMARY KEY AUTOINCREMENT, source TEXT NOT NULL, source_id TEXT NOT NULL,
              type TEXT NOT NULL, start_ts INTEGER, end_ts INTEGER, lat REAL, lng REAL, magnitude REAL, depth_km REAL,
              region TEXT, props_json TEXT, fetched_at TEXT NOT NULL, license TEXT, UNIQUE (source, source_id));
            CREATE TABLE road_cells (cell_id TEXT PRIMARY KEY, lat REAL NOT NULL, lng REAL NOT NULL,
              highway_counts_json TEXT NOT NULL, fetched_at TEXT NOT NULL, source TEXT NOT NULL);
            INSERT INTO raw_fetch(source,url,fetched_at,status,sha256,body) VALUES('sleman','u','2026-01-01T00:00:00Z',200,'abc',
              '{"features":[{"properties":{"penjaga":"Suwondo","nama":"x"}}]}');
            INSERT INTO places(source,source_id,kind,name,lat,lng,fetched_at) VALUES('sleman','a','titik_kumpul','n',-7.6,110.4,'2026-01-01T00:00:00Z');
            INSERT INTO places(source,source_id,kind,name,lat,lng,fetched_at) VALUES('sleman','b','ews','n',-7.6,110.4,'2026-01-01T00:00:00Z');
            INSERT INTO events(source,source_id,type,fetched_at) VALUES('diy','1','gempa_bumi','2026-01-01T00:00:00Z');
            INSERT INTO events(source,source_id,type,fetched_at) VALUES('diy','2','angin_kencang','2026-01-01T00:00:00Z');
            """
        )
        conn.commit()
        conn.close()
        store = self.store()
        self.assertEqual(store.schema_version(), 2)
        body = bytes(store.conn.execute("SELECT body FROM raw_fetch").fetchone()["body"]).decode("utf-8")
        self.assertNotIn("Suwondo", body)
        roles = {r["source_id"]: r["role"] for r in store.conn.execute("SELECT source_id, role FROM places")}
        self.assertEqual(roles, {"a": "assembly", "b": "siren"})
        hazards = {r["source_id"]: r["hazard"] for r in store.conn.execute("SELECT source_id, hazard FROM events")}
        self.assertEqual(hazards, {"1": "earthquake", "2": "extreme_weather"})
        firsts = [r["first_seen"] for r in store.conn.execute("SELECT first_seen FROM places")]
        self.assertEqual(firsts, ["2026-01-01T00:00:00Z"] * 2)
        columns = {r["name"] for r in store.conn.execute("PRAGMA table_info(road_cells)")}
        self.assertIn("license", columns)


class TestStoreIntegrity(Base):
    def test_road_cell_carries_license_and_scrubs_nan(self):
        store = self.store()
        store.upsert_road_cell("c1", -7.5, 110.4, {"primary": 2, "bad": float("nan")}, "osm", license="ODbL 1.0")
        row = store.conn.execute("SELECT * FROM road_cells").fetchone()
        self.assertEqual(row["license"], "ODbL 1.0")
        self.assertTrue(store.conn.execute("SELECT json_valid(highway_counts_json) FROM road_cells").fetchone()[0])
        self.assertEqual(json.loads(row["highway_counts_json"]), {"primary": 2})
        buffer = io.StringIO()
        store.export_csv("road_cells", buffer)
        header = next(csv.reader(io.StringIO(buffer.getvalue())))
        self.assertIn("license", header)

    def test_dumps_rejects_nan_and_geometry_with_nan(self):
        with self.assertRaises(ValueError):
            dumps({"a": float("nan")})
        store = self.store()
        with self.assertRaises(ValueError):
            store.upsert_hazard_zone("s", "1", "n", "krb_1", {"type": "Point", "coordinates": [float("inf"), 1]})

    def test_csv_formula_prefixes_escaped(self):
        store = self.store()
        store.upsert_place("osm", "n/1", "shelter", '=HYPERLINK("http://x")', -7.6, 110.4)
        store.upsert_place("osm", "n/2", "shelter", "+SUM(1)", -7.6, 110.4)
        store.upsert_place("osm", "n/3", "shelter", "Plain", -7.6, 110.4)
        buffer = io.StringIO()
        store.export_csv("places", buffer)
        text = buffer.getvalue()
        self.assertIn("'=HYPERLINK", text)
        self.assertIn("'+SUM(1)", text)
        self.assertNotIn(",=HYPERLINK", text)
        self.assertEqual(csv_safe("Plain"), "Plain")
        self.assertEqual(csv_safe(-7.5), -7.5)
        self.assertEqual(csv_safe("@a"), "'@a")
        self.assertIn("=", CSV_FORMULA_PREFIXES)

    def test_place_snapshot_first_seen_role_and_capacity_flags(self):
        store = self.store()
        store.upsert_place(
            "sleman", "b:1", "barak", "A", -7.6, 110.4, capacity=300, capacity_source="sleman:kapasitas",
            capacity_unit="people", snapshot_date="2020",
        )
        first = store.conn.execute("SELECT * FROM places").fetchone()
        self.assertEqual(first["role"], "shelter")
        self.assertEqual(first["snapshot_date"], "2020")
        self.assertEqual(first["capacity_unit"], "people")
        self.assertEqual(first["capacity_verified"], 0)
        self.now[0] += 86400
        store.upsert_place(
            "sleman", "b:1", "barak", "A", -7.6, 110.4, capacity=None, capacity_source="x", capacity_unit="people",
            snapshot_date="2020",
        )
        second = store.conn.execute("SELECT * FROM places").fetchone()
        self.assertEqual(second["first_seen"], first["first_seen"])
        self.assertNotEqual(second["fetched_at"], first["fetched_at"])
        self.assertIsNone(second["capacity_source"])
        self.assertIsNone(second["capacity_unit"])

    def test_role_and_hazard_mapping(self):
        kinds = ("barak", "titik_kumpul", "ews", "shelter", "assembly_point", "school")
        self.assertEqual(
            [role_of(k) for k in kinds], ["shelter", "assembly", "siren", "shelter", "assembly", "facility"]
        )
        self.assertEqual(hazard_of("gempa_bumi"), "earthquake")
        self.assertEqual(hazard_of("Quarry Blast"), "explosion")
        self.assertEqual(hazard_of("nonsense"), "other")
        self.assertEqual(hazard_of(None), "other")
        self.assertEqual(normalize_token(" Quarry  Blast "), "quarry_blast")

    def test_duplicate_places_marked(self):
        store = self.store()
        store.upsert_place("sleman", "t:1", "titik_kumpul", "Titik Kumpul X", -7.6, 110.4)
        store.upsert_place("sleman", "t:2", "titik_kumpul", "titik kumpul x ", -7.6000001, 110.4)
        store.upsert_place("sleman", "t:3", "titik_kumpul", "Titik Kumpul Y", -7.6, 110.4)
        store.upsert_place("sleman", "t:4", "titik_kumpul", None, -7.6, 110.4)
        store.upsert_place("sleman", "t:5", "titik_kumpul", None, -7.6, 110.4)
        self.assertEqual(store.mark_duplicate_places("sleman"), 1)
        rows = {r["source_id"]: r["duplicate_of"] for r in store.conn.execute("SELECT source_id, duplicate_of FROM places")}
        first_id = store.conn.execute("SELECT id FROM places WHERE source_id = 't:1'").fetchone()["id"]
        self.assertEqual(rows["t:2"], first_id)
        self.assertIsNone(rows["t:1"])
        self.assertIsNone(rows["t:3"])
        self.assertEqual(store.mark_duplicate_places("sleman"), 1)

    def test_event_groups_link_same_quake_across_sources(self):
        store = self.store()
        store.upsert_event("usgs", "u1", "earthquake", start_ts=1000, lat=-8.0, lng=111.0, magnitude=5.0, mag_type="mb")
        store.upsert_event(
            "bmkg", "b1", "earthquake", start_ts=1002, lat=-8.1, lng=111.1, magnitude=5.3, mag_type="unspecified"
        )
        store.upsert_event("usgs", "u2", "earthquake", start_ts=1050, lat=-8.0, lng=111.0)
        store.upsert_event("usgs", "u3", "earthquake", start_ts=900000, lat=-8.0, lng=111.0)
        store.upsert_event("diy", "d1", "banjir", start_ts=1001, lat=-8.0, lng=111.0)
        store.link_event_groups()
        rows = store.conn.execute("SELECT source_id, event_group_id, hazard FROM events").fetchall()
        groups = {r["source_id"]: r["event_group_id"] for r in rows}
        self.assertEqual(groups["u1"], groups["b1"])
        self.assertNotEqual(groups["u2"], groups["u1"])
        self.assertNotEqual(groups["u3"], groups["u1"])
        self.assertIsNone(groups["d1"])
        self.assertEqual(len({v for v in groups.values() if v}), 3)
        self.assertEqual({r["source_id"]: r["hazard"] for r in rows}["d1"], "flood")

    def test_run_links_groups_after_collect(self):
        store = self.store()
        store.upsert_event("usgs", "u1", "earthquake", start_ts=1000, lat=-8.0, lng=111.0)
        store.upsert_event("bmkg", "b1", "earthquake", start_ts=1001, lat=-8.0, lng=111.0)
        self.server.add_json("/count", {"count": 0})
        limits = {"base_urls": {"usgs": self.server.base + "/"}}
        sources.run("usgs", make_client(store, FakeTime()), store, BBOX, limits)
        groups = {r["event_group_id"] for r in store.conn.execute("SELECT event_group_id FROM events")}
        self.assertEqual(len(groups), 1)
        self.assertNotIn(None, groups)


class TestNumericParsing(unittest.TestCase):
    def test_leading_float_thousands_and_decimal(self):
        self.assertEqual(leading_float("1,200"), 1200.0)
        self.assertEqual(leading_float("1,200 m"), 1200.0)
        self.assertEqual(leading_float("1,200.5"), 1200.5)
        self.assertEqual(leading_float("12,5"), 12.5)
        self.assertEqual(leading_float("-1,200"), -1200.0)
        self.assertEqual(leading_float("2930"), 2930.0)

    def test_non_finite_rejected(self):
        self.assertIsNone(leading_float(float("nan")))
        self.assertIsNone(leading_float(float("inf")))
        self.assertIsNone(leading_int(float("nan")))
        self.assertIsNone(leading_int(float("inf")))
        self.assertIsNone(leading_int(float("-inf")))

    def test_ranges(self):
        self.assertIsNone(plausible_elevation("99999"))
        self.assertIsNone(plausible_elevation("-500"))
        self.assertEqual(plausible_elevation("1,200"), 1200.0)
        self.assertEqual(plausible_elevation(2910), 2910.0)
        self.assertIsNone(leading_int("1000000", maximum=100000))
        self.assertEqual(leading_int("300 orang", maximum=100000), 300)

    def test_osm_build_place_numbers(self):
        place = osm.build_place("node", 1, -7.6, 110.4, {"amenity": "shelter", "ele": "1,200"})
        self.assertEqual(place["elevation_m"], 1200.0)
        place = osm.build_place("node", 1, -7.6, 110.4, {"amenity": "shelter", "ele": "99999", "capacity": "9999999"})
        self.assertIsNone(place["elevation_m"])
        self.assertIsNone(place["capacity"])
        self.assertTrue(place["tags"]["ele_unparsed"])
        self.assertTrue(place["tags"]["capacity_unparsed"])


class TestUsgsParser(Base):
    def feature(self, coords, **props):
        base = {"time": 1000, "type": "earthquake"}
        base.update(props)
        return {"id": "x", "properties": base, "geometry": {"coordinates": coords}}

    def test_bad_coordinates_skipped(self):
        self.assertIsNone(usgs.parse_feature(self.feature([None, 1])))
        self.assertIsNone(usgs.parse_feature(self.feature([110, 95, 5])))
        self.assertIsNone(usgs.parse_feature(self.feature([float("nan"), 1])))
        self.assertIsNone(usgs.parse_feature(self.feature(["a", "b"])))
        self.assertIsNone(usgs.parse_feature(None))
        self.assertIsNone(usgs.parse_feature({"id": "x", "geometry": None}))

    def test_skipped_counted(self):
        stats = {}
        data = {"features": [self.feature([110, 95]), None, self.feature([110.4, -7.5, 5]), {"id": 3}]}
        events = usgs.parse_collection(data, stats)
        self.assertEqual(len(events), 1)
        self.assertEqual(stats["skipped"], 3)
        self.assertEqual(usgs.parse_collection([]), [])

    def test_type_normalised_and_mag_type(self):
        parsed = usgs.parse_feature(self.feature([110.4, -7.5, 5], type="Quarry Blast", magType="mb", mag=4.5))
        self.assertEqual(parsed["type"], "quarry_blast")
        self.assertEqual(parsed["mag_type"], "mb")
        self.assertEqual(parsed["start_date"], "1970-01-01")
        self.assertEqual(hazard_of(parsed["type"]), "explosion")

    def test_collect_skips_bad_row_and_stores_precision(self):
        store = self.store()
        good = {
            "id": "g",
            "properties": {"time": 1468796344000, "type": "earthquake", "magType": "mb", "mag": 4.4},
            "geometry": {"coordinates": [110.2, -7.5, 10]},
        }
        bad = {"id": "bad", "properties": {"time": 1}, "geometry": {"coordinates": [110, 95, 5]}}
        self.server.add_json("/count", {"count": 2})
        self.server.add_json("/query", {"features": [good, bad]})
        limits = sources.source_limits("usgs", {"base_urls": {"usgs": self.server.base + "/"}})
        result = usgs.collect(make_client(store, FakeTime()), store, BBOX, limits)
        self.assertEqual(result["events"], 1)
        self.assertEqual(result["skipped"], 1)
        row = store.conn.execute("SELECT * FROM events").fetchone()
        self.assertEqual(
            (row["mag_type"], row["ts_precision"], row["hazard"], row["start_date"]),
            ("mb", "second", "earthquake", "2016-07-17"),
        )


class TestDiyParser(unittest.TestCase):
    def test_placeholders_not_stored(self):
        attrs = {
            "OBJECTID": 1, "x": 110.3, "y": -7.7, "jns_kjdn": "Banjir", "kategori": "default", "pemicu": "-",
            "jumlah": " ", "nominal": " ", "kal_kel": " ", "kap_kem": " ", "bcn_non": "-", "penyebab": "-",
            "kab_kot": "Sleman",
        }
        parsed = diy.parse_feature({"attributes": attrs})
        self.assertEqual(parsed["props"], {"kategori": "default"})
        self.assertEqual(parsed["type"], "banjir")
        self.assertEqual(parsed["region"], "Sleman")

    def test_blank_type_falls_back(self):
        base = {"OBJECTID": 1, "x": 110.3, "y": -7.7}
        self.assertEqual(diy.parse_feature({"attributes": dict(base, jns_kjdn=" ", kategori="Banjir")})["type"], "banjir")
        self.assertEqual(diy.parse_feature({"attributes": dict(base, jns_kjdn=" ", kategori="default")})["type"], "unknown")
        self.assertEqual(diy.parse_feature({"attributes": dict(base, jns_kjdn="-", kategori=" ")})["type"], "unknown")
        self.assertEqual(diy.parse_feature({"attributes": dict(base, jns_kjdn=5, kategori=None)})["type"], "unknown")
        self.assertEqual(diy.parse_feature({"attributes": dict(base, jns_kjdn="Tanah Longsor")})["type"], "tanah_longsor")

    def test_time_precision(self):
        base = {"OBJECTID": 1, "x": 110.3, "y": -7.7, "jns_kjdn": "Banjir", "tanggal": "08/01/2025"}
        midnight = diy.parse_feature({"attributes": dict(base, waktu="00:00")})
        self.assertEqual((midnight["ts_precision"], midnight["start_date"]), ("day", "2025-01-08"))
        missing = diy.parse_feature({"attributes": dict(base)})
        self.assertEqual(missing["ts_precision"], "day")
        timed = diy.parse_feature({"attributes": dict(base, waktu="02:15")})
        self.assertEqual((timed["ts_precision"], timed["start_date"]), ("minute", "2025-01-08"))
        self.assertIsNone(diy.parse_feature({"attributes": dict(base, tanggal="x")})["start_date"])

    def test_null_xy_falls_back_to_geometry(self):
        feature = {
            "attributes": {"OBJECTID": 1, "x": None, "y": None, "jns_kjdn": "Banjir"},
            "geometry": {"x": 110.3, "y": -7.7},
        }
        parsed = diy.parse_feature(feature)
        self.assertEqual((parsed["lat"], parsed["lng"]), (-7.7, 110.3))

    def test_non_dict_inputs(self):
        good = {"attributes": {"OBJECTID": 1, "x": 110.3, "y": -7.7}}
        self.assertEqual(diy.parse_response({"features": [None, 5, "x", good]})[0]["source_id"], "1")
        self.assertEqual(diy.parse_response({"features": None}), [])
        self.assertEqual(diy.parse_response([]), [])
        self.assertIsNone(diy.parse_feature({"attributes": None, "geometry": None}))

    def test_lowercase_objectid_and_stable_hash_id(self):
        self.assertEqual(diy.parse_feature({"attributes": {"objectid": 7, "x": 110.3, "y": -7.7}})["source_id"], "7")
        with_text = diy.parse_feature({"attributes": {"x": 110.3, "y": -7.7, "jns_kjdn": "Banjir", "ket_detail": "free"}})
        without = diy.parse_feature({"attributes": {"x": 110.3, "y": -7.7, "jns_kjdn": "Banjir"}})
        self.assertTrue(with_text["source_id"].startswith("h"))
        self.assertEqual(with_text["source_id"], without["source_id"])


class TestDiyCollectBranches(Base):
    def test_arcgis_error_branch(self):
        store = self.store()
        self.server.add_json("/q", {"error": {"code": 400, "message": "bad query"}})
        limits = sources.source_limits("diy", {"base_urls": {"diy": self.server.base + "/q"}})
        with self.assertRaises(DatasetError):
            diy.collect(make_client(store, FakeTime()), store, BBOX, limits)

    def test_max_events_branch(self):
        store = self.store()
        feats = [{"attributes": {"OBJECTID": n, "x": 110.4, "y": -7.5, "jns_kjdn": "Banjir"}} for n in range(5)]
        self.server.add_json("/q", {"features": feats})
        limits = sources.source_limits("diy", {"base_urls": {"diy": self.server.base + "/q"}, "max_events": 3})
        with self.assertRaises(SourceLimitExceeded):
            diy.collect(make_client(store, FakeTime()), store, BBOX, limits)

    def test_stored_precision_and_clean_props(self):
        store = self.store()
        attrs = {
            "OBJECTID": 1, "x": 110.4, "y": -7.5, "jns_kjdn": " ", "kategori": "default", "pemicu": "-",
            "tanggal": "08/01/2025", "waktu": "00:00",
        }
        self.server.add_json("/q", {"features": [{"attributes": attrs}]})
        limits = sources.source_limits("diy", {"base_urls": {"diy": self.server.base + "/q"}})
        diy.collect(make_client(store, FakeTime()), store, BBOX, limits)
        row = store.conn.execute("SELECT * FROM events").fetchone()
        self.assertEqual(
            (row["type"], row["ts_precision"], row["start_date"], row["hazard"]), ("unknown", "day", "2025-01-08", "other")
        )
        self.assertNotIn("pemicu", row["props_json"])


class TestBmkgParser(Base):
    def test_naive_timestamp_is_utc(self):
        coords = "-8.89,111.44"
        naive = bmkg.parse_event({"DateTime": "2026-12-09T18:01:21", "Coordinates": coords})
        aware = bmkg.parse_event({"DateTime": "2026-12-09T18:01:21+00:00", "Coordinates": coords})
        zulu = bmkg.parse_event({"DateTime": "2026-12-09T18:01:21Z", "Coordinates": coords})
        self.assertEqual(naive["start_ts"], 1796839281)
        self.assertEqual(aware["start_ts"], naive["start_ts"])
        self.assertEqual(zulu["start_ts"], naive["start_ts"])
        self.assertEqual(naive["start_date"], "2026-12-09")

    def test_offset_respected(self):
        wib = bmkg.parse_event({"DateTime": "2026-12-10T01:01:21+07:00", "Coordinates": "-8.89,111.44"})
        self.assertEqual(wib["start_ts"], 1796839281)

    def test_invalid_rows_dropped(self):
        stamp = "2026-12-09T18:01:21Z"
        self.assertIsNone(bmkg.parse_event({"DateTime": "not a date", "Coordinates": "-8.89,111.44"}))
        self.assertIsNone(bmkg.parse_event({"DateTime": stamp, "Coordinates": "-8.89"}))
        self.assertIsNone(bmkg.parse_event({"DateTime": stamp, "Coordinates": "a,b"}))
        self.assertIsNone(bmkg.parse_event({"DateTime": stamp, "Coordinates": "95,111"}))
        self.assertIsNone(bmkg.parse_event({"DateTime": None, "Coordinates": "-8.89,111.44"}))
        self.assertIsNone(bmkg.parse_event(None))

    def test_feed_robust_to_non_dicts(self):
        self.assertEqual(bmkg.parse_feed({"Infogempa": {"gempa": [None, 5]}}), [])
        self.assertEqual(bmkg.parse_feed({"Infogempa": "x"}), [])
        self.assertEqual(bmkg.parse_feed([]), [])
        self.assertEqual(bmkg.parse_feed({"Infogempa": {"gempa": None}}), [])

    def test_license_wording_matches_meta(self):
        self.assertEqual(bmkg.LICENSE, "No formal open licence, credit BMKG")

    def test_collect_stores_mag_type(self):
        store = self.store()
        item = {
            "DateTime": "2026-12-09T18:01:21+00:00", "Coordinates": "-7.6,110.4", "Magnitude": "5.3", "Kedalaman": "10 km",
        }
        self.server.add_json("/gempa", {"Infogempa": {"gempa": item}})
        self.server.add_json("/gempa/m5", {"Infogempa": {"gempa": [item]}})
        self.server.add_json("/gempa/dirasakan", {"Infogempa": {"gempa": [None]}})
        limits = sources.source_limits("bmkg", {"base_urls": {"bmkg": self.server.base + "/gempa"}})
        bmkg.collect(make_client(store, FakeTime()), store, BBOX, limits)
        row = store.conn.execute("SELECT * FROM events").fetchone()
        self.assertEqual((row["mag_type"], row["ts_precision"], row["hazard"]), ("unspecified", "second", "earthquake"))


class TestSlemanParser(Base):
    def test_censored_radius(self):
        self.assertEqual(sleman.parse_krb_radius("Non KRB_>20 km"), ("non_krb", None))
        self.assertEqual(sleman.parse_krb_label("Non KRB_>20 km"), ("non_krb", 20.0, ">"))
        self.assertEqual(sleman.parse_krb_label("Non KRB_<20 km"), ("non_krb", 20.0, "<"))
        self.assertEqual(sleman.parse_krb_label("Non KRB_14 km"), ("non_krb", 14.0, None))
        self.assertEqual(sleman.parse_krb_label(None), (None, None, None))

    def test_barak_tags_for_censored_value(self):
        feature = {
            "id": "b.1",
            "geometry": {"type": "Point", "coordinates": [110.2, -7.7]},
            "properties": {
                "namobj": "Barak", "krb_radius": "Non KRB_>20 km", "kapasitas": "300 orang", "status": "barak BNPB",
            },
        }
        parsed = sleman.parse_barak(feature)
        tags = parsed["tags"]
        self.assertNotIn("radius_km", tags)
        self.assertEqual(tags["radius_km_bound"], 20.0)
        self.assertEqual(tags["radius_km_censored"], ">")
        self.assertGreater(tags["summit_km"], 20)
        self.assertEqual(parsed["capacity"], 300)
        self.assertEqual(parsed["capacity_unit"], "people")
        self.assertEqual(parsed["capacity_source"], "sleman:kapasitas")
        exact = sleman.parse_barak(dict(feature, properties={"krb_radius": "KRB III_13 km"}))
        self.assertEqual(exact["tags"]["radius_km"], 13.0)

    def test_non_point_missing_id_and_non_dict_features(self):
        store = self.store()

        def point(n):
            return {
                "id": "t.%d" % n,
                "geometry": {"type": "Point", "coordinates": [110.4, -7.6]},
                "properties": {"namobj": "Titik Kumpul A"},
            }

        collection = {
            "features": [
                point(1),
                point(2),
                None,
                7,
                {"geometry": {"type": "Point", "coordinates": [110.4, -7.6]}, "properties": {"namobj": "no id"}},
                {"id": "x.1", "geometry": {"type": "LineString", "coordinates": [[110.4, -7.6], [110.5, -7.6]]}, "properties": {}},
                {"id": "x.2", "geometry": None, "properties": None},
                {"id": "x.3", "geometry": {"type": "Point", "coordinates": [999, 999]}, "properties": {}},
            ]
        }

        def route(handler):
            params = urllib.parse.parse_qs(handler.path.partition("?")[2])
            name = params["typename"][0].split(":", 1)[1]
            body = collection if name.endswith("titik_kumpul_2020") else {"features": []}
            return 200, {}, json.dumps(body).encode("utf-8")

        self.server.add("/geoserver/ows", route)
        limits = sources.source_limits("sleman", {"base_urls": {"sleman": self.server.base + "/geoserver/ows"}})
        result = sleman.collect(make_client(store, FakeTime()), store, BBOX, limits)
        self.assertEqual(result["titik_kumpul"], 2)
        self.assertEqual(result["duplicates"], 1)
        rows = store.conn.execute("SELECT * FROM places ORDER BY source_id").fetchall()
        self.assertEqual([r["source_id"] for r in rows], ["titik_kumpul:t.1", "titik_kumpul:t.2"])
        self.assertEqual(rows[0]["role"], "assembly")
        self.assertEqual(rows[0]["snapshot_date"], "2020")
        self.assertIsNone(rows[0]["duplicate_of"])
        self.assertEqual(rows[1]["duplicate_of"], rows[0]["id"])

    def test_zone_with_non_finite_coordinates_skipped(self):
        store = self.store()
        ring_bad = [[110.4, -7.6], [float("nan"), -7.6], [110.5, -7.5], [110.4, -7.6]]
        ring_ok = [[110.4, -7.6], [110.5, -7.6], [110.5, -7.5], [110.4, -7.6]]
        bad = {"id": "k.1", "geometry": {"type": "Polygon", "coordinates": [ring_bad]}, "properties": {}}
        good = {"id": "k.2", "geometry": {"type": "Polygon", "coordinates": [ring_ok]}, "properties": {"namobj": "KRB"}}

        def route(handler):
            params = urllib.parse.parse_qs(handler.path.partition("?")[2])
            name = params["typename"][0].split(":", 1)[1]
            body = {"features": [bad, good]} if name == "krb_i_merapi_ar" else {"features": []}
            return 200, {}, json.dumps(body).encode("utf-8")

        self.server.add("/geoserver/ows", route)
        limits = sources.source_limits("sleman", {"base_urls": {"sleman": self.server.base + "/geoserver/ows"}})
        result = sleman.collect(make_client(store, FakeTime()), store, BBOX, limits)
        self.assertEqual(result["krb_i"], 1)
        self.assertEqual(result["skipped"], 1)
        self.assertTrue(store.conn.execute("SELECT MIN(json_valid(geometry_json)) FROM hazard_zones").fetchone()[0])


class TestCliOptions(Base):
    def run_cli(self, *argv):
        out, err = io.StringIO(), io.StringIO()

        def build(store, args):
            return PoliteClient(
                store,
                min_interval=0.0,
                use_env_proxy=False,
                max_requests=args.max_requests,
                allow_hosts=args.allow_host,
                offline=args.offline,
                sleep=FakeTime().sleep,
            )

        with contextlib.redirect_stderr(err):
            code = cli.main(["--db", self.dbpath] + list(argv), client_factory=build, out=out)
        return code, out.getvalue(), err.getvalue()

    def serve(self):
        self.server.add_json("/e/count", {"count": 0})
        return "usgs=%s/e/" % self.server.base

    def test_offline_collect_reparses_cache(self):
        base = self.serve()
        self.assertEqual(self.run_cli("collect", "usgs", "--base-url", base)[0], 0)
        hits = len(self.server.log)
        code, _, _ = self.run_cli("collect", "usgs", "--base-url", base, "--offline")
        self.assertEqual(code, 0)
        self.assertEqual(len(self.server.log), hits)

    def test_offline_without_cache_fails_without_requests(self):
        base = self.serve()
        code, _, err = self.run_cli("collect", "usgs", "--base-url", base, "--offline")
        self.assertEqual(code, cli.EXIT_ERROR)
        self.assertIn("OfflineMiss", err)
        self.assertEqual(self.server.log, [])

    def test_refused_redirect_reported(self):
        other = FakeServer().start()
        self.addCleanup(other.stop)
        self.server.add("/e/count", (302, {"Location": other.base + "/count"}, b""))
        code, _, err = self.run_cli("collect", "usgs", "--base-url", "usgs=%s/e/" % self.server.base)
        self.assertEqual(code, cli.EXIT_ERROR)
        self.assertIn("redirect refused", err)
        self.assertEqual(other.log, [])


if __name__ == "__main__":
    unittest.main()
