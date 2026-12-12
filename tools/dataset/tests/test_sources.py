import json
import os
import tempfile
import unittest
import urllib.parse

from dataset import pbf, sources
from dataset.errors import DryRunSkip, PbfError, RestrictedSource, SourceLimitExceeded, SourceNotConfigured
from dataset.http import PoliteClient
from dataset.sources import bmkg, diy, gvp, osm, sleman, usgs
from dataset.store import Store

from .pbf_builder import build_pbf
from .support import FakeServer, FakeTime, fixture_bytes, fixture_json

BBOX = (110.15, -7.85, 110.6, -7.35)


class SourceTestCase(unittest.TestCase):
    def setUp(self):
        self.server = FakeServer().start()
        self.addCleanup(self.server.stop)
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.store = Store(os.path.join(self.tmp.name, "s.db"), time_func=lambda: 1797000000.0)
        self.addCleanup(self.store.close)
        self.fake = FakeTime()
        self.client = PoliteClient(self.store, min_interval=0.0, use_env_proxy=False, sleep=self.fake.sleep, clock=self.fake.clock)

    def limits(self, name, **extra):
        values = {"base_urls": {name: self.server.base + extra.pop("path", "/")}}
        values.update(extra)
        return values

    def rows(self, sql, *args):
        return self.store.conn.execute(sql, args).fetchall()


class TestUsgs(SourceTestCase):
    def test_parse_feature(self):
        events = usgs.parse_collection(fixture_json("usgs_events.json"))
        self.assertEqual(len(events), 2)
        first = events[0]
        self.assertEqual(first["source_id"], "fixture-us-2016a")
        self.assertEqual((first["lat"], first["lng"], first["depth_km"], first["magnitude"]), (-7.55, 110.2483, 12.01, 4.4))
        self.assertEqual(first["start_ts"], 1468796344)
        self.assertEqual(first["props"]["magType"], "mb")
        self.assertIsNone(events[1]["depth_km"])

    def test_collect_single_page(self):
        data = fixture_bytes("usgs_events.json")
        self.server.add_json("/fdsnws/event/1/count", {"count": 2, "maxAllowed": 20000})
        self.server.add("/fdsnws/event/1/query", (200, {}, data))
        result = usgs.collect(self.client, self.store, BBOX, sources.source_limits("usgs", {"base_urls": {"usgs": self.server.base + "/fdsnws/event/1/"}}))
        self.assertEqual(result["events"], 2)
        self.assertEqual(self.store.count("events", "usgs"), 2)
        query = urllib.parse.parse_qs(self.server.hits("/fdsnws/event/1/query")[0]["query"])
        self.assertEqual(query["minlongitude"], ["108.1500"])
        self.assertEqual(query["orderby"], ["time-asc"])
        self.assertEqual(len(self.server.hits("/fdsnws/event/1/count")), 1)

    def test_collect_pages_by_year(self):
        self.server.add_json("/fdsnws/event/1/count", {"count": 3, "maxAllowed": 20000})

        def query(handler):
            params = urllib.parse.parse_qs(handler.path.partition("?")[2])
            year = params["starttime"][0][:4]
            if params["offset"][0] != "1":
                body = {"type": "FeatureCollection", "features": []}
            else:
                body = {
                    "type": "FeatureCollection",
                    "features": [
                        {"type": "Feature", "id": "ev-" + year, "properties": {"mag": 3.0, "time": 1700000000000, "type": "earthquake"}, "geometry": {"type": "Point", "coordinates": [110.3, -7.6, 10]}}
                    ],
                }
            return 200, {}, json.dumps(body).encode("utf-8")

        self.server.add("/fdsnws/event/1/query", query)
        limits = sources.source_limits(
            "usgs", {"base_urls": {"usgs": self.server.base + "/fdsnws/event/1/"}, "usgs_page_size": 1, "usgs_start_year": 2024}
        )
        result = usgs.collect(self.client, self.store, BBOX, limits)
        self.assertEqual(result["events"], 3)
        ids = {r["source_id"] for r in self.rows("SELECT source_id FROM events")}
        self.assertEqual(ids, {"ev-2024", "ev-2025", "ev-2026"})
        self.assertEqual(len(self.server.hits("/fdsnws/event/1/query")), 6)

    def test_collect_refuses_above_max(self):
        self.server.add_json("/fdsnws/event/1/count", {"count": 50000})
        limits = sources.source_limits("usgs", {"base_urls": {"usgs": self.server.base + "/fdsnws/event/1/"}})
        with self.assertRaises(SourceLimitExceeded):
            usgs.collect(self.client, self.store, BBOX, limits)
        self.assertEqual(self.server.hits("/fdsnws/event/1/query"), [])

    def test_collect_is_idempotent(self):
        self.server.add_json("/fdsnws/event/1/count", {"count": 2})
        self.server.add("/fdsnws/event/1/query", (200, {}, fixture_bytes("usgs_events.json")))
        limits = sources.source_limits("usgs", {"base_urls": {"usgs": self.server.base + "/fdsnws/event/1/"}})
        usgs.collect(self.client, self.store, BBOX, limits)
        usgs.collect(self.client, self.store, BBOX, limits)
        self.assertEqual(self.store.count("events"), 2)


class TestBmkg(SourceTestCase):
    def test_parse_event(self):
        events = bmkg.parse_feed(fixture_json("bmkg_latest.json"))
        self.assertEqual(len(events), 1)
        event = events[0]
        self.assertEqual((event["lat"], event["lng"]), (4.72, 96.80))
        self.assertEqual(event["magnitude"], 3.8)
        self.assertEqual(event["depth_km"], 3.0)
        self.assertEqual(event["start_ts"], 1796977567)
        self.assertEqual(event["source_id"], "2026-12-11T08:26:07+00:00|4.72,96.80")
        self.assertEqual(event["props"]["shakemap"], "20261211152607.mmi.jpg")

    def test_parse_array_feed_and_bad_rows(self):
        data = {"Infogempa": {"gempa": [{"Coordinates": "bad", "DateTime": "2026-01-01T00:00:00+00:00"}, {"Coordinates": "-7,110", "DateTime": "nope"}]}}
        self.assertEqual(bmkg.parse_feed(data), [])
        self.assertEqual(bmkg.parse_feed({}), [])

    def test_collect_filters_and_merges(self):
        self.server.add("/publik/gempa", (200, {}, fixture_bytes("bmkg_latest.json")))
        self.server.add("/publik/gempa/m5", (200, {}, fixture_bytes("bmkg_m5.json")))
        self.server.add("/publik/gempa/dirasakan", (200, {}, fixture_bytes("bmkg_felt.json")))
        limits = sources.source_limits("bmkg", {"base_urls": {"bmkg": self.server.base + "/publik/gempa"}})
        result = bmkg.collect(self.client, self.store, BBOX, limits)
        self.assertEqual(self.store.count("events", "bmkg"), 1)
        self.assertEqual(result["events"], 2)
        row = self.rows("SELECT * FROM events")[0]
        props = json.loads(row["props_json"])
        self.assertEqual(props["potential"], "Tidak berpotensi tsunami")
        self.assertEqual(props["felt"], "III Pacitan")
        self.assertTrue(props["in_feed_m5"] and props["in_feed_felt"])
        self.assertEqual(row["magnitude"], 5.3)

    def test_collect_zero_buffer_keeps_nothing_outside(self):
        for path, name in (("/publik/gempa", "bmkg_latest.json"), ("/publik/gempa/m5", "bmkg_m5.json"), ("/publik/gempa/dirasakan", "bmkg_felt.json")):
            self.server.add(path, (200, {}, fixture_bytes(name)))
        limits = sources.source_limits("bmkg", {"base_urls": {"bmkg": self.server.base + "/publik/gempa"}, "buffer_deg": 0.0})
        bmkg.collect(self.client, self.store, BBOX, limits)
        self.assertEqual(self.store.count("events"), 0)


class TestSleman(SourceTestCase):
    def test_krb_radius_parsing(self):
        self.assertEqual(sleman.parse_krb_radius("KRB III_13 km"), ("krb_3", 13.0))
        self.assertEqual(sleman.parse_krb_radius("Non KRB_14 km"), ("non_krb", 14.0))
        self.assertEqual(sleman.parse_krb_radius("Non KRB 13 km"), ("non_krb", 13.0))
        self.assertEqual(sleman.parse_krb_radius("KRB II_5 km"), ("krb_2", 5.0))
        self.assertEqual(sleman.parse_krb_radius("KRB I_2,5 km"), ("krb_1", 2.5))
        self.assertEqual(sleman.parse_krb_radius(None), (None, None))
        self.assertEqual(sleman.parse_krb_radius("tidak ada"), (None, None))

    def test_parse_barak(self):
        feature = fixture_json("sleman_barak.json")["features"][0]
        parsed = sleman.parse_barak(feature)
        self.assertEqual(parsed["capacity"], 300)
        self.assertEqual(parsed["name"], "Barak Gayam")
        self.assertEqual((parsed["lat"], parsed["lng"]), (-7.65973607, 110.46993924))
        self.assertEqual(parsed["tags"]["krb_zone"], "krb_3")
        self.assertEqual(parsed["tags"]["radius_km"], 13.0)
        self.assertEqual(parsed["facilities"]["gudang_log"], "Ada")
        self.assertNotIn("koord_x", json.dumps(parsed))

    def serve_layers(self):
        names = {
            "a__3404_50kb_pt_sebaran_barak_pengungsian_2020": "sleman_barak.json",
            "a__3404_50kb_pt_sebaran_titik_kumpul_2020": "sleman_titik_kumpul.json",
            "a__3404_50kb_pt_sebaran_ews_sleman_2018_2020": "sleman_ews.json",
            "a__3404_50kb_ln_jaringan_jalan_evakuasi_2020": "sleman_route.json",
            "krb_i_merapi_ar": "sleman_krb_i.json",
            "krb_ii_merapi_ar": "sleman_krb_ii.json",
            "krb_iii_merapi_ar": "sleman_krb_iii.json",
        }

        def route(handler):
            params = urllib.parse.parse_qs(handler.path.partition("?")[2])
            typename = params["typename"][0].split(":", 1)[1]
            return 200, {"Content-Type": "application/json"}, fixture_bytes(names[typename])

        self.server.add("/geoserver/ows", route)

    def test_collect_all_layers_and_idempotent(self):
        self.serve_layers()
        limits = sources.source_limits("sleman", {"base_urls": {"sleman": self.server.base + "/geoserver/ows"}})
        result = sleman.collect(self.client, self.store, BBOX, limits)
        self.assertEqual(result["barak"], 2)
        self.assertEqual(self.store.count("places", "sleman"), 2 + 1 + 1)
        self.assertEqual(self.store.count("hazard_zones", "sleman"), 4)
        kinds = {r["kind"] for r in self.rows("SELECT kind FROM hazard_zones")}
        self.assertEqual(kinds, {"krb_1", "krb_2", "krb_3", "evacuation_route"})
        ews = self.rows("SELECT * FROM places WHERE kind = 'ews'")[0]
        self.assertNotIn("Fiktif", json.dumps(dict(ews)))
        self.assertNotIn("penjaga", ews["tags_json"])
        sleman.collect(self.client, self.store, BBOX, limits)
        self.assertEqual(self.store.count("places", "sleman"), 4)
        self.assertEqual(self.store.count("hazard_zones", "sleman"), 4)
        barak = self.rows("SELECT * FROM places WHERE name = 'Barak Gayam'")[0]
        self.assertEqual(barak["capacity"], 300)
        self.assertEqual(barak["license"], sleman.LICENSE)

    def test_request_parameters(self):
        self.serve_layers()
        limits = sources.source_limits("sleman", {"base_urls": {"sleman": self.server.base + "/geoserver/ows"}})
        sleman.collect(self.client, self.store, BBOX, limits)
        params = urllib.parse.parse_qs(self.server.hits("/geoserver/ows")[0]["query"])
        self.assertEqual(params["srsName"], ["EPSG:4326"])
        self.assertEqual(params["outputFormat"], ["json"])
        self.assertEqual(params["maxFeatures"], ["5001"])
        self.assertEqual(len(self.server.hits("/geoserver/ows")), 7)
        self.assertEqual(len([s for s in self.fake.slept if abs(s - 3.0) < 0.01]), 7)

    def test_feature_cap(self):
        self.serve_layers()
        limits = sources.source_limits("sleman", {"base_urls": {"sleman": self.server.base + "/geoserver/ows"}, "max_features": 1})
        with self.assertRaises(SourceLimitExceeded):
            sleman.collect(self.client, self.store, BBOX, limits)


class TestDiy(SourceTestCase):
    def test_parse_timestamp_wib(self):
        self.assertEqual(diy.parse_timestamp("01/01/2025", "14:30"), 1735716600)
        self.assertEqual(diy.parse_timestamp("01/01/2025", None), 1735664400)
        self.assertIsNone(diy.parse_timestamp("2025-01-01", None))
        self.assertIsNone(diy.parse_timestamp("31/02/2025", None))

    def test_parse_feature_drops_free_text(self):
        parsed = diy.parse_feature(fixture_json("diy_titikbencana.json")["features"][0])
        self.assertEqual(parsed["type"], "gempa_bumi")
        self.assertEqual(parsed["source_id"], "101")
        self.assertEqual(parsed["props"], {"kategori": "default", "bcn_non": "Non bencana", "penyebab": "Aktivitas lempeng", "jumlah": 2})
        self.assertNotIn("0812", json.dumps(parsed))

    def test_collect_filters_bbox(self):
        self.server.add("/q", (200, {}, fixture_bytes("diy_titikbencana.json")))
        limits = sources.source_limits("diy", {"base_urls": {"diy": self.server.base + "/q"}})
        result = diy.collect(self.client, self.store, BBOX, limits)
        self.assertEqual(result["events"], 2)
        self.assertEqual(self.store.count("events", "diy"), 2)
        params = urllib.parse.parse_qs(self.server.hits("/q")[0]["query"])
        self.assertEqual(params["geometryType"], ["esriGeometryEnvelope"])
        self.assertEqual(params["resultOffset"], ["0"])

    def test_collect_pages_with_offset(self):
        full = fixture_json("diy_titikbencana.json")
        first = dict(full, features=full["features"][:2], exceededTransferLimit=True)
        second = dict(full, features=full["features"][2:], exceededTransferLimit=False)

        def route(handler):
            params = urllib.parse.parse_qs(handler.path.partition("?")[2])
            body = first if params["resultOffset"][0] == "0" else second
            return 200, {}, json.dumps(body).encode("utf-8")

        self.server.add("/q", route)
        limits = sources.source_limits("diy", {"base_urls": {"diy": self.server.base + "/q"}})
        result = diy.collect(self.client, self.store, BBOX, limits)
        self.assertEqual(result["pages"], 2)
        offsets = [urllib.parse.parse_qs(h["query"])["resultOffset"][0] for h in self.server.hits("/q")]
        self.assertEqual(offsets, ["0", "2"])

    def test_page_limit(self):
        full = fixture_json("diy_titikbencana.json")
        full["exceededTransferLimit"] = True
        self.server.add("/q", (200, {}, json.dumps(full).encode("utf-8")))
        limits = sources.source_limits("diy", {"base_urls": {"diy": self.server.base + "/q"}, "diy_max_pages": 1})
        with self.assertRaises(SourceLimitExceeded):
            diy.collect(self.client, self.store, BBOX, limits)


class TestGvp(SourceTestCase):
    def test_event_ts(self):
        self.assertEqual(gvp.event_ts(2010, 10, 26), 1288051200)
        self.assertEqual(gvp.event_ts(-3550, 0, 0), None)
        self.assertEqual(gvp.event_ts(2006, 0, 0), 1136073600)
        self.assertIsNone(gvp.event_ts(None, 1, 1))

    def test_restricted_without_flag(self):
        with self.assertRaises(RestrictedSource):
            sources.run("gvp", self.client, self.store, BBOX, {"base_urls": {"gvp": self.server.base + "/wfs"}})
        self.assertEqual(self.server.log, [])
        self.assertEqual(self.store.count("sources"), 0)

    def test_collect_with_flag(self):
        def route(handler):
            params = urllib.parse.parse_qs(handler.path.partition("?")[2])
            name = "gvp_volcano.json" if params["typeName"][0].endswith("Volcanoes") else "gvp_eruptions.json"
            self.assertEqual(params["CQL_FILTER"], ["Volcano_Number=263250"])
            return 200, {}, fixture_bytes(name)

        self.server.add("/wfs", route)
        result = sources.run(
            "gvp", self.client, self.store, BBOX, {"allow_restricted": True, "base_urls": {"gvp": self.server.base + "/wfs"}}
        )
        self.assertEqual(result, {"events": 4, "volcano": 1})
        volcano = self.rows("SELECT * FROM places")[0]
        self.assertEqual((volcano["name"], volcano["elevation_m"], volcano["kind"]), ("Merapi", 2910, "volcano"))
        e2010 = self.rows("SELECT * FROM events WHERE source_id = '15925'")[0]
        self.assertEqual(json.loads(e2010["props_json"])["vei"], 4)
        self.assertEqual(e2010["start_ts"], 1288051200)
        self.assertEqual(e2010["end_ts"], 1290988800)
        ongoing = self.rows("SELECT * FROM events WHERE source_id = '22381'")[0]
        self.assertIsNone(ongoing["end_ts"])
        bce = self.rows("SELECT * FROM events WHERE source_id = '99999'")[0]
        self.assertIsNone(bce["start_ts"])
        self.assertEqual(self.store.source_rows()[0]["rows"], 5)


class TestOsm(SourceTestCase):
    NODES = [
        (1, -7.68667, 110.40979, {"emergency": "assembly_point", "name": "Assembly Point"}),
        (2, -7.6, 110.3, {"amenity": "school", "name": "SD Contoh", "capacity": "200 orang", "ele": "123 m", "addr:street": "Jl. Contoh", "phone": "0274123456"}),
        (3, -9.0, 112.0, {"amenity": "shelter"}),
        (4, -7.62, 110.32, {}),
        (5, -7.62, 110.322, {}),
        (6, -7.621, 110.322, {}),
        (7, -7.621, 110.32, {}),
        (8, -7.7, 110.35, {"amenity": "community_centre", "name": "Balai Dusun", "note": "hubungi 081234567890", "amenity2": "x"}),
        (9, -7.75, 110.5, {"amenity": "shelter", "building": "public", "capacity": "banyak"}),
    ]
    WAYS = [
        (100, [4, 5, 6], {"highway": "residential"}),
        (101, [4, 5, 6, 7, 4], {"amenity": "place_of_worship", "building": "mosque", "religion": "muslim", "name": "Masjid Contoh"}),
        (102, [4, 7], {"highway": "service"}),
        (103, [4, 5], {"building": "yes"}),
        (104, [90, 91], {"highway": "residential"}),
    ]

    def build(self, sorted_flag=True):
        path = os.path.join(self.tmp.name, "t.osm.pbf")
        build_pbf(path, self.NODES, self.WAYS, sorted_flag=sorted_flag)
        return path

    def limits(self, path, **extra):
        values = {"osm_pbf": path}
        values.update(extra)
        return sources.source_limits("osm", values)

    def test_reader_roundtrip(self):
        path = self.build()
        elements = list(pbf.iter_elements(path, osm.INTEREST_KEYS))
        nodes = [e for e in elements if e[0] == "n"]
        ways = [e for e in elements if e[0] == "w"]
        self.assertEqual(len(nodes), 9)
        self.assertAlmostEqual(nodes[0][2], -7.68667, places=6)
        self.assertAlmostEqual(nodes[0][3], 110.40979, places=6)
        self.assertEqual(nodes[0][4], {"emergency": "assembly_point", "name": "Assembly Point"})
        self.assertIsNone(nodes[3][4])
        by_id = {w[1]: w for w in ways}
        self.assertEqual(sorted(by_id), [100, 101, 102, 103, 104])
        self.assertEqual(by_id[101][2], [4, 5, 6, 7, 4])
        self.assertEqual(by_id[100][4], {"highway": "residential"})

    def test_reader_bounds(self):
        path = self.build()
        elements = list(pbf.iter_elements(path, osm.INTEREST_KEYS, bounds=BBOX))
        self.assertNotIn(3, [e[1] for e in elements if e[0] == "n"])

    def test_unsorted_pbf_refused(self):
        path = self.build(sorted_flag=False)
        with self.assertRaises(PbfError):
            list(pbf.iter_elements(path, osm.INTEREST_KEYS))

    def test_truncated_pbf_refused(self):
        path = self.build()
        with open(path, "rb") as handle:
            data = handle.read()
        with open(path, "wb") as handle:
            handle.write(data[: len(data) - 10])
        with self.assertRaises(PbfError):
            list(pbf.iter_elements(path, osm.INTEREST_KEYS))

    def test_classify(self):
        self.assertEqual(osm.classify({"amenity": "shelter", "building": "public"}), ("shelter", ["public_building"]))
        self.assertEqual(osm.classify({"building": "mosque"}), ("place_of_worship", []))
        self.assertEqual(osm.classify({"amenity": "doctors"}), ("clinic", []))
        self.assertIsNone(osm.classify({"building": "yes"}))
        self.assertIsNone(osm.classify({"amenity": "bench"}))

    def test_collect_places(self):
        result = osm.collect(self.client, self.store, BBOX, self.limits(self.build()))
        self.assertEqual(result["places"], 5)
        kinds = {r["source_id"]: r["kind"] for r in self.rows("SELECT source_id, kind FROM places")}
        self.assertEqual(
            kinds,
            {"node/1": "assembly_point", "node/2": "school", "node/8": "community_centre", "node/9": "shelter", "way/101": "place_of_worship"},
        )
        school = self.rows("SELECT * FROM places WHERE source_id = 'node/2'")[0]
        self.assertEqual(school["capacity"], 200)
        self.assertEqual(school["elevation_m"], 123.0)
        self.assertEqual(school["address"], "Jl. Contoh")
        self.assertNotIn("phone", school["tags_json"])
        self.assertEqual(school["license"], osm.LICENSE)
        hall = self.rows("SELECT * FROM places WHERE source_id = 'node/8'")[0]
        self.assertNotIn("hubungi", hall["tags_json"] or "")
        odd = self.rows("SELECT * FROM places WHERE source_id = 'node/9'")[0]
        self.assertIsNone(odd["capacity"])
        self.assertIn("capacity_unparsed", odd["tags_json"])
        self.assertIn("public_building", odd["tags_json"])
        mosque = self.rows("SELECT * FROM places WHERE source_id = 'way/101'")[0]
        self.assertAlmostEqual(mosque["lat"], -7.6206, places=3)
        self.assertAlmostEqual(mosque["lng"], 110.3212, places=3)

    def test_collect_road_cells(self):
        osm.collect(self.client, self.store, BBOX, self.limits(self.build()))
        cells = self.rows("SELECT * FROM road_cells")
        self.assertEqual(len(cells), 1)
        cell = cells[0]
        self.assertEqual(cell["cell_id"], "g0.05_3_4")
        data = json.loads(cell["highway_counts_json"])
        self.assertEqual(data["counts"], {"residential": 1, "service": 1})
        self.assertGreater(data["length_km"]["residential"], 0.0)
        self.assertAlmostEqual(cell["lat"], -7.625, places=6)
        self.assertAlmostEqual(cell["lng"], 110.325, places=6)

    def test_collect_idempotent(self):
        path = self.build()
        for _ in range(2):
            osm.collect(self.client, self.store, BBOX, self.limits(path))
        self.assertEqual(self.store.count("places"), 5)
        self.assertEqual(self.store.count("road_cells"), 1)

    def test_place_limit_writes_nothing(self):
        with self.assertRaises(SourceLimitExceeded):
            osm.collect(self.client, self.store, BBOX, self.limits(self.build(), max_places=2))
        self.assertEqual(self.store.count("places"), 0)

    def test_not_configured(self):
        with self.assertRaises(SourceNotConfigured):
            osm.collect(self.client, self.store, BBOX, self.limits(None))
        with self.assertRaises(SourceNotConfigured):
            osm.collect(self.client, self.store, BBOX, self.limits(os.path.join(self.tmp.name, "missing.pbf")))

    def test_dry_run(self):
        client = PoliteClient(self.store, dry_run=True, use_env_proxy=False)
        with self.assertRaises(DryRunSkip):
            osm.collect(client, self.store, BBOX, self.limits(self.build()))
        self.assertEqual(self.store.count("places"), 0)
        self.assertEqual(client.planned[0][1], "file")

    def test_run_registers_source_with_odbl(self):
        sources.run("osm", self.client, self.store, BBOX, {"osm_pbf": self.build()})
        row = self.store.source_rows()[0]
        self.assertEqual(row["source"], "osm")
        self.assertEqual(row["license"], "ODbL 1.0")
        self.assertIn("OpenStreetMap contributors", row["attribution"])
        self.assertEqual(row["rows"], 6)


class TestRegistry(unittest.TestCase):
    def test_every_source_has_complete_meta(self):
        for name in sources.NAMES:
            meta = sources.load(name).META
            for key in ("name", "title", "url", "license", "attribution", "terms_note", "restricted", "min_interval"):
                self.assertIn(key, meta, "%s missing %s" % (name, key))
            self.assertEqual(meta["name"], name)
            self.assertTrue(callable(sources.load(name).collect))

    def test_odbl_recorded_for_osm(self):
        self.assertEqual(sources.load("osm").META["license"], "ODbL 1.0")

    def test_only_gvp_restricted(self):
        restricted = [n for n in sources.NAMES if sources.load(n).META["restricted"]]
        self.assertEqual(restricted, ["gvp"])

    def test_unknown_limits_do_not_leak(self):
        merged = sources.source_limits("usgs", {"base_urls": {"usgs": "http://x/"}})
        self.assertEqual(merged["base_url"], "http://x/")
        self.assertIsNone(sources.source_limits("osm", {})["base_url"])


if __name__ == "__main__":
    unittest.main()
