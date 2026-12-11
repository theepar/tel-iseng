import http.server
import os
import sys
import tempfile
import threading
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_mbtiles  # noqa: E402
import render_tiles  # noqa: E402
import tile_math  # noqa: E402
from support import make_png  # noqa: E402


class HostGuardTests(unittest.TestCase):
    def test_allows_local_hosts(self):
        for url in ("http://127.0.0.1:8080", "http://localhost:8080/", "http://[::1]:8080",
                    "https://localhost", "http://LOCALHOST:9000"):
            self.assertEqual(render_tiles.assert_local_url(url), url)
        self.assertEqual(render_tiles.check_server_url("http://127.0.0.1:8080/"), "http://127.0.0.1:8080")

    def test_refuses_openstreetmap(self):
        for url in ("https://tile.openstreetmap.org", "https://a.tile.openstreetmap.org/",
                    "http://tile.openstreetmap.org:80", "https://www.openstreetmap.org",
                    "https://tile.openstreetmap.org./", "https://tile.osm.org"):
            with self.assertRaises(render_tiles.HostRefused) as ctx:
                render_tiles.check_server_url(url)
            self.assertIn("OSM", str(ctx.exception).upper())

    def test_refuses_other_hosts_and_tricks(self):
        for url in ("https://example.com", "http://10.0.0.5:8080", "http://192.168.1.2", "http://0.0.0.0:8080",
                    "http://localhost.evil.com", "http://127.0.0.1.evil.com", "http://evil.com/127.0.0.1",
                    "http://127.0.0.1@evil.com", "http://localhost:80@evil.com", "http://user:pw@localhost",
                    "ftp://127.0.0.1", "file:///etc/passwd", "127.0.0.1:8080", "", "http://127.0.0.1:notaport"):
            with self.assertRaises(render_tiles.HostRefused, msg=url):
                render_tiles.check_server_url(url)

    def test_template_cannot_escape_localhost(self):
        with self.assertRaises(render_tiles.HostRefused):
            render_tiles.build_tile_url("http://127.0.0.1:8080", "https://tile.openstreetmap.org/{z}/{x}/{y}.png",
                                        "s", 1, 0, 0)
        url = render_tiles.build_tile_url("http://127.0.0.1:8080", render_tiles.DEFAULT_TEMPLATE, "osm-bright", 3, 4, 5)
        self.assertEqual(url, "http://127.0.0.1:8080/styles/osm-bright/3/4/5.png")

    def test_fetch_tile_refuses_remote_before_any_network(self):
        with self.assertRaises(render_tiles.HostRefused):
            render_tiles.fetch_tile(render_tiles.make_opener(), "https://tile.openstreetmap.org/0/0/0.png")

    def test_cli_refuses_osm(self):
        rc = render_tiles.main(["magelang-sleman", "--server", "https://tile.openstreetmap.org", "--dry-run"])
        self.assertEqual(rc, 2)
        rc = render_tiles.main(["magelang-sleman", "--server", "http://127.0.0.1:1", "--dry-run"])
        self.assertEqual(rc, 0)

    def test_cli_unknown_region(self):
        self.assertEqual(render_tiles.main(["no-such-region", "--dry-run"]), 2)

    def test_worker_limit(self):
        with self.assertRaises(ValueError):
            render_tiles.render_region([110.3, -7.6, 110.31, -7.59], 10, 10, "http://127.0.0.1:1",
                                       render_tiles.DEFAULT_TEMPLATE, "s", tempfile.gettempdir(),
                                       workers=render_tiles.MAX_WORKERS + 1)


class _Handler(http.server.BaseHTTPRequestHandler):
    hits = []
    redirect = False

    def do_GET(self):  # noqa: N802
        type(self).hits.append(self.path)
        if type(self).redirect:
            self.send_response(302)
            self.send_header("Location", "https://tile.openstreetmap.org/0/0/0.png")
            self.end_headers()
            return
        parts = self.path.strip("/").split("/")
        if len(parts) != 5 or parts[0] != "styles":
            self.send_error(404)
            return
        z, x, y = (int(p.split(".")[0]) for p in parts[2:])
        body = make_png(color=(x % 256, y % 256, z), size=2)
        self.send_response(200)
        self.send_header("Content-Type", "image/png")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


class LocalServerTests(unittest.TestCase):
    def setUp(self):
        _Handler.hits = []
        _Handler.redirect = False
        self.httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), _Handler)
        self.thread = threading.Thread(target=self.httpd.serve_forever, daemon=True)
        self.thread.start()
        self.addCleanup(self._stop)
        self.server = "http://127.0.0.1:%d" % self.httpd.server_address[1]
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.bbox = [110.30, -7.60, 110.34, -7.56]

    def _stop(self):
        self.httpd.shutdown()
        self.httpd.server_close()

    def test_render_resume_and_package(self):
        out_dir = os.path.join(self.tmp.name, "tiles")
        fetched, skipped, failed = render_tiles.render_region(
            self.bbox, 10, 12, self.server, render_tiles.DEFAULT_TEMPLATE, "osm-bright", out_dir,
            workers=2, log=lambda *_: None)
        expected = sum(tile_math.count_tiles(self.bbox, z) for z in (10, 11, 12))
        self.assertEqual((fetched, skipped, failed), (expected, 0, []))
        hits_first = len(_Handler.hits)

        # Resume: nothing re-fetched.
        fetched, skipped, failed = render_tiles.render_region(
            self.bbox, 10, 12, self.server, render_tiles.DEFAULT_TEMPLATE, "osm-bright", out_dir,
            workers=2, log=lambda *_: None)
        self.assertEqual((fetched, skipped, failed), (0, expected, []))
        self.assertEqual(len(_Handler.hits), hits_first)

        # A truncated file is re-fetched.
        z, x, y = next(tile_math.iter_tiles(self.bbox, 10, 10))
        p = os.path.join(out_dir, str(z), str(x), "%d.png" % y)
        with open(p, "wb") as fh:
            fh.write(b"bad")
        fetched, skipped, failed = render_tiles.render_region(
            self.bbox, 10, 12, self.server, render_tiles.DEFAULT_TEMPLATE, "osm-bright", out_dir,
            workers=2, log=lambda *_: None)
        self.assertEqual((fetched, failed), (1, []))

        out = os.path.join(self.tmp.name, "r.mbtiles")
        meta, count = build_mbtiles.build_mbtiles(out_dir, out, "R", bounds=self.bbox, minzoom=10, maxzoom=12)
        self.assertEqual(count, expected)
        rep = build_mbtiles.verify_mbtiles(out)
        self.assertTrue(rep.ok, rep.errors)
        self.assertEqual(rep.warnings, [])
        self.assertFalse([f for _, _, fs in os.walk(out_dir) for f in fs if f.endswith(".part")])

    def test_redirect_to_other_host_is_refused(self):
        _Handler.redirect = True
        out_dir = os.path.join(self.tmp.name, "tiles")
        fetched, skipped, failed = render_tiles.render_region(
            self.bbox, 10, 10, self.server, render_tiles.DEFAULT_TEMPLATE, "s", out_dir,
            workers=1, log=lambda *_: None)
        self.assertEqual(fetched, 0)
        self.assertGreater(len(failed), 0)
        self.assertIn("redirect refused", failed[0][1])

    def test_failed_tiles_reported(self):
        out_dir = os.path.join(self.tmp.name, "tiles")
        fetched, skipped, failed = render_tiles.render_region(
            self.bbox, 10, 10, self.server, "{server}/wrong/{style}/{z}/{x}/{y}.png", "s", out_dir,
            workers=1, log=lambda *_: None)
        self.assertEqual(fetched, 0)
        self.assertEqual(len(failed), tile_math.count_tiles(self.bbox, 10))


if __name__ == "__main__":
    unittest.main()
