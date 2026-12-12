import csv
import io
import os
import tempfile
import unittest
import contextlib

from dataset import cli
from dataset.http import PoliteClient

from .support import FakeServer, FakeTime, fixture_bytes


def factory(fake=None):
    def build(store, args):
        options = {"min_interval": 0.0, "max_requests": args.max_requests, "dry_run": args.dry_run, "use_env_proxy": False}
        if fake is not None:
            options["sleep"] = fake.sleep
            options["clock"] = fake.clock
        return PoliteClient(store, **options)

    return build


class CliTestCase(unittest.TestCase):
    def setUp(self):
        self.server = FakeServer().start()
        self.addCleanup(self.server.stop)
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.db = os.path.join(self.tmp.name, "c.db")

    def run_cli(self, *argv, fake=None):
        out = io.StringIO()
        err = io.StringIO()
        with contextlib.redirect_stderr(err):
            code = cli.main(["--db", self.db] + list(argv), client_factory=factory(fake or FakeTime()), out=out)
        return code, out.getvalue(), err.getvalue()

    def serve_usgs(self):
        self.server.add_json("/fdsnws/event/1/count", {"count": 2})
        self.server.add("/fdsnws/event/1/query", (200, {}, fixture_bytes("usgs_events.json")))
        return "usgs=%s/fdsnws/event/1/" % self.server.base


class TestCollect(CliTestCase):
    def test_collect_usgs_then_stats_and_export(self):
        base = self.serve_usgs()
        code, out, _ = self.run_cli("collect", "usgs", "--base-url", base)
        self.assertEqual(code, cli.EXIT_OK)
        self.assertIn("usgs: ok", out)
        code, out, _ = self.run_cli("stats")
        self.assertEqual(code, 0)
        self.assertIn("events: 2 rows", out)
        self.assertIn("earthquake", out)
        self.assertIn("Public domain", out)
        path = os.path.join(self.tmp.name, "events.csv")
        code, out, _ = self.run_cli("export-csv", "events", "--out", path)
        self.assertEqual(code, 0)
        with open(path, encoding="utf-8", newline="") as handle:
            rows = list(csv.DictReader(handle))
        self.assertEqual(len(rows), 2)
        self.assertEqual({r["source"] for r in rows}, {"usgs"})

    def test_export_to_stdout(self):
        base = self.serve_usgs()
        self.run_cli("collect", "usgs", "--base-url", base)
        code, out, _ = self.run_cli("export-csv", "sources")
        self.assertEqual(code, 0)
        self.assertTrue(out.startswith("source,url,license"))

    def test_second_run_uses_cache(self):
        base = self.serve_usgs()
        self.run_cli("collect", "usgs", "--base-url", base)
        before = len(self.server.log)
        code, out, _ = self.run_cli("collect", "usgs", "--base-url", base)
        self.assertEqual(code, 0)
        self.assertEqual(len(self.server.log), before)
        self.assertIn("requests made: 0", out)

    def test_dry_run_makes_no_request_and_writes_no_rows(self):
        code, out, _ = self.run_cli("collect", "all", "--dry-run")
        self.assertEqual(code, 0)
        self.assertEqual(self.server.log, [])
        self.assertIn("would fetch", out)
        self.assertIn("osm: skipped", out)
        self.assertIn("gvp: skipped", out)
        self.assertFalse(os.path.exists(self.db))

    def test_request_cap_exit_code(self):
        base = self.serve_usgs()
        code, _, err = self.run_cli("collect", "usgs", "--base-url", base, "--max-requests", "1")
        self.assertEqual(code, cli.EXIT_CAP)
        self.assertIn("RequestCapReached", err)

    def test_robots_disallow_exit_code(self):
        base = self.serve_usgs()
        self.server.add("/robots.txt", (200, {}, b"User-agent: *\nDisallow: /\n"))
        code, _, err = self.run_cli("collect", "usgs", "--base-url", base)
        self.assertEqual(code, cli.EXIT_REFUSED)
        self.assertEqual(self.server.hits("/fdsnws/event/1/count"), [])

    def test_circuit_open_exit_code(self):
        self.server.add("/fdsnws/event/1/count", (500, {}, b""))
        code, _, err = self.run_cli("collect", "usgs", "--base-url", "usgs=%s/fdsnws/event/1/" % self.server.base)
        self.assertEqual(code, cli.EXIT_CIRCUIT)

    def test_restricted_source_needs_flag(self):
        code, _, err = self.run_cli("collect", "gvp")
        self.assertEqual(code, cli.EXIT_REFUSED)
        self.assertIn("RestrictedSource", err)
        self.assertEqual(self.server.log, [])

    def test_osm_without_pbf(self):
        code, _, err = self.run_cli("collect", "osm")
        self.assertEqual(code, cli.EXIT_NOT_CONFIGURED)

    def test_unknown_source_is_usage_error(self):
        code, _, _ = self.run_cli("collect", "nonsense")
        self.assertEqual(code, cli.EXIT_USAGE)

    def test_bad_options(self):
        self.assertEqual(self.run_cli("collect", "usgs", "--bbox", "3,2,1,4")[0], cli.EXIT_USAGE)
        self.assertEqual(self.run_cli("collect", "usgs", "--max-requests", "0")[0], cli.EXIT_USAGE)
        self.assertEqual(self.run_cli("collect", "usgs", "--base-url", "bogus")[0], cli.EXIT_USAGE)
        self.assertEqual(self.run_cli("export-csv", "meta")[0], cli.EXIT_USAGE)

    def test_http_error_is_generic_failure(self):
        self.server.add("/fdsnws/event/1/count", (404, {}, b""))
        code, _, _ = self.run_cli("collect", "usgs", "--base-url", "usgs=%s/fdsnws/event/1/" % self.server.base)
        self.assertEqual(code, cli.EXIT_ERROR)

    def test_default_client_floor_is_two_seconds(self):
        args = cli.build_parser().parse_args(["collect", "usgs", "--min-interval", "0.1"])
        client = cli.default_client_factory(None, args)
        self.assertEqual(client.min_interval, 2.0)


class TestTerms(CliTestCase):
    def test_check_terms_prints_odbl_and_attribution(self):
        code, out, _ = self.run_cli("check-terms")
        self.assertEqual(code, 0)
        self.assertIn("ODbL 1.0", out)
        self.assertIn("(c) OpenStreetMap contributors", out)
        self.assertIn("https://www.openstreetmap.org/copyright", out)
        self.assertIn("BMKG", out)
        self.assertIn("USGS", out)
        self.assertIn("BPBD", out)
        self.assertIn("overpass-api.de", out)

    def test_stats_on_empty_database(self):
        code, out, _ = self.run_cli("stats")
        self.assertEqual(code, 0)
        self.assertIn("places: 0 rows", out)
        self.assertIn("journal wal", out)


if __name__ == "__main__":
    unittest.main()
