import csv
import io
import os
import sqlite3
import tempfile
import unittest

from dataset.errors import StoreError
from dataset.store import SCHEMA_VERSION, Store, scrub


class StoreTestCase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.path = os.path.join(self.tmp.name, "s.db")
        self.store = Store(self.path)
        self.addCleanup(self.store.close)


class TestStore(StoreTestCase):
    def test_wal_and_schema_version(self):
        self.assertEqual(self.store.journal_mode(), "wal")
        self.assertEqual(self.store.schema_version(), SCHEMA_VERSION)

    def test_newer_schema_refused(self):
        self.store.conn.execute("UPDATE meta SET value = '99' WHERE key = 'schema_version'")
        with self.assertRaises(StoreError):
            Store(self.path)

    def test_tables_exist(self):
        names = {r[0] for r in self.store.conn.execute("SELECT name FROM sqlite_master WHERE type = 'table'")}
        for table in ("raw_fetch", "places", "hazard_zones", "events", "road_cells", "sources", "meta"):
            self.assertIn(table, names)

    def test_place_upsert_is_idempotent(self):
        for capacity in (100, 250):
            self.store.upsert_place("osm", "node/1", "shelter", "Balai", -7.6, 110.4, capacity=capacity, tags={"a": "b"})
        self.assertEqual(self.store.count("places"), 1)
        row = self.store.conn.execute("SELECT capacity FROM places").fetchone()
        self.assertEqual(row["capacity"], 250)
        self.store.upsert_place("sleman", "node/1", "barak", "Balai", -7.6, 110.4)
        self.assertEqual(self.store.count("places"), 2)

    def test_event_upsert_and_merge_props(self):
        self.store.upsert_event("bmkg", "e1", "earthquake", start_ts=1, lat=-7.5, lng=110.3, props={"a": 1})
        self.store.upsert_event("bmkg", "e1", "earthquake", start_ts=1, lat=-7.5, lng=110.3, props={"b": 2}, merge_props=True)
        self.assertEqual(self.store.count("events"), 1)
        row = self.store.conn.execute("SELECT props_json FROM events").fetchone()
        self.assertEqual(row["props_json"], '{"a":1,"b":2}')

    def test_hazard_zone_and_road_cell_upsert(self):
        geometry = {"type": "Point", "coordinates": [1, 2]}
        for _ in range(2):
            self.store.upsert_hazard_zone("sleman", "z1", "KRB 3", "krb_3", geometry, props={"x": 1})
            self.store.upsert_road_cell("g0.05_1_1", -7.6, 110.4, {"counts": {"residential": 2}}, "osm")
        self.assertEqual(self.store.count("hazard_zones"), 1)
        self.assertEqual(self.store.count("road_cells"), 1)

    def test_invalid_coordinates_rejected(self):
        with self.assertRaises(ValueError):
            self.store.upsert_place("osm", "n", "shelter", "x", 95.0, 110.0)
        with self.assertRaises(ValueError):
            self.store.upsert_place("osm", "n", "shelter", "x", float("nan"), 110.0)

    def test_transaction_rollback(self):
        with self.assertRaises(RuntimeError):
            with self.store.transaction():
                self.store.upsert_place("osm", "n1", "shelter", "x", -7.6, 110.4)
                raise RuntimeError("boom")
        self.assertEqual(self.store.count("places"), 0)

    def test_nested_transaction_commits_once(self):
        with self.store.transaction():
            with self.store.transaction():
                self.store.upsert_place("osm", "n1", "shelter", "x", -7.6, 110.4)
        other = sqlite3.connect(self.path)
        self.assertEqual(other.execute("SELECT COUNT(*) FROM places").fetchone()[0], 1)
        other.close()

    def test_finish_source_counts_rows(self):
        self.store.register_source(
            {"name": "osm", "url": "u", "license": "ODbL 1.0", "attribution": "a", "terms_note": "t"}
        )
        self.store.upsert_place("osm", "n1", "shelter", "x", -7.6, 110.4)
        self.store.upsert_road_cell("c1", -7.6, 110.4, {}, "osm")
        self.assertEqual(self.store.finish_source("osm"), 2)
        row = self.store.source_rows()[0]
        self.assertEqual(row["rows"], 2)
        self.assertIsNotNone(row["last_run"])

    def test_export_csv(self):
        self.store.upsert_place("osm", "n1", "shelter", "Balai, Desa", -7.6, 110.4, capacity=10)
        buffer = io.StringIO()
        self.assertEqual(self.store.export_csv("places", buffer), 1)
        rows = list(csv.DictReader(io.StringIO(buffer.getvalue())))
        self.assertEqual(rows[0]["name"], "Balai, Desa")
        self.assertEqual(rows[0]["capacity"], "10")

    def test_export_raw_fetch_without_body(self):
        self.store.save_fetch("x", "http://a/", 200, None, None, b"body")
        buffer = io.StringIO()
        self.store.export_csv("raw_fetch", buffer)
        self.assertNotIn("body", buffer.getvalue().splitlines()[0].split(","))

    def test_unknown_table_rejected(self):
        with self.assertRaises(ValueError):
            self.store.count("meta; DROP TABLE places")


class TestPrivacy(StoreTestCase):
    def test_scrub_drops_contact_keys_and_values(self):
        cleaned = scrub(
            {
                "name": "Balai Desa",
                "phone": "0274123456",
                "contact:email": "a@b.id",
                "note": "hubungi 081234567890",
                "email_note": "x",
                "description": "tempat pengungsian",
                "penjaga": "Nama Fiktif",
                "nested": {"website": "http://x", "ok": 1},
                "capacity": 300,
            }
        )
        self.assertEqual(cleaned, {"name": "Balai Desa", "description": "tempat pengungsian", "nested": {"ok": 1}, "capacity": 300})

    def test_scrub_keeps_coordinates_and_numbers(self):
        self.assertEqual(scrub({"lat": "0.46993924", "x": "-7.65973607", "range": "100-200"}), {"lat": "0.46993924", "x": "-7.65973607", "range": "100-200"})

    def test_store_scrubs_tags_and_name(self):
        self.store.upsert_place(
            "osm", "n1", "shelter", "Hubungi 081234567890", -7.6, 110.4, tags={"phone": "1", "note": "email a@b.id", "ok": "yes"}
        )
        row = self.store.conn.execute("SELECT name, tags_json FROM places").fetchone()
        self.assertIsNone(row["name"])
        self.assertEqual(row["tags_json"], '{"ok":"yes"}')


if __name__ == "__main__":
    unittest.main()
