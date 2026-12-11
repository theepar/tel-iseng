#!/usr/bin/env python3
"""Fetch rendered raster tiles for a region from a LOCAL tile server and package them as .mbtiles.

Standard library only. Tiles are fetched ONLY from localhost / 127.0.0.1 / ::1 (e.g. a
tileserver-gl instance rendering our own OSM extract). Any other host is refused, in
particular openstreetmap.org: the OSM tile usage policy forbids bulk downloads.

    python -I render_tiles.py magelang-sleman --server http://127.0.0.1:8080 --style osm-bright
    python -I render_tiles.py magelang-sleman --dry-run          # estimate only, no network
"""

import argparse
import concurrent.futures
import itertools
import os
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_mbtiles  # noqa: E402
import tile_math  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
ALLOWED_HOSTS = frozenset({"localhost", "127.0.0.1", "::1"})
DEFAULT_TEMPLATE = "{server}/styles/{style}/{z}/{x}/{y}.png"
DEFAULT_WORKERS = 4
MAX_WORKERS = 16
PNG_SIGNATURE = build_mbtiles.PNG_SIGNATURE


class HostRefused(ValueError):
    """Raised when a URL does not point at the local machine."""


def assert_local_url(url):
    """Return url if it is http(s) on localhost/127.0.0.1/::1, else raise HostRefused."""
    try:
        parts = urllib.parse.urlsplit(url)
        host = (parts.hostname or "").lower().rstrip(".")
        parts.port  # noqa: B018 - raises ValueError on a malformed port
    except ValueError as exc:
        raise HostRefused("malformed URL %r: %s" % (url, exc))
    if parts.scheme not in ("http", "https"):
        raise HostRefused("refused %r: only http/https URLs are allowed" % url)
    if host.endswith("openstreetmap.org") or host.endswith("osm.org"):
        raise HostRefused(
            "refused %r: bulk-downloading from OpenStreetMap tile servers violates the OSM tile usage "
            "policy. Render tiles from our own OSM extract with a local renderer." % host)
    if parts.username is not None or parts.password is not None or "@" in parts.netloc:
        raise HostRefused("refused %r: credentials/userinfo in URL are not allowed" % url)
    if host not in ALLOWED_HOSTS:
        raise HostRefused("refused host %r: only localhost, 127.0.0.1 and ::1 are allowed" % host)
    return url


def check_server_url(server):
    """Validate the base server URL and return it without a trailing slash."""
    return assert_local_url(server).rstrip("/")


def build_tile_url(server, template, style, z, x, y):
    url = template.format(server=server, style=style, z=z, x=x, y=y)
    return assert_local_url(url)


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    """A local server must not bounce us to another host."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise urllib.error.HTTPError(req.full_url, code, "redirect refused -> %s" % newurl, headers, fp)


def make_opener():
    # Empty ProxyHandler: ignore HTTP(S)_PROXY env vars so requests go straight to localhost.
    return urllib.request.build_opener(urllib.request.ProxyHandler({}), _NoRedirect())


def is_valid_png_file(path):
    try:
        if os.path.getsize(path) <= len(PNG_SIGNATURE):
            return False
        with open(path, "rb") as fh:
            return fh.read(8) == PNG_SIGNATURE
    except OSError:
        return False


def fetch_tile(opener, url, timeout=30.0, retries=3):
    """GET url (already validated as local) and return PNG bytes. Retries on 5xx/network errors."""
    assert_local_url(url)
    last = None
    for attempt in range(retries + 1):
        try:
            with opener.open(urllib.request.Request(url, headers={"User-Agent": "esdm-tiles/1.0 (local render)"}),
                             timeout=timeout) as resp:
                data = resp.read()
            if not data.startswith(PNG_SIGNATURE):
                raise ValueError("response is not a PNG")
            return data
        except urllib.error.HTTPError as exc:
            last = exc
            if exc.code < 500:  # 4xx / refused redirect: retrying will not help
                break
        except (urllib.error.URLError, OSError, ValueError) as exc:
            last = exc
        time.sleep(0.5 * (2 ** attempt))
    raise RuntimeError("%s: %s" % (url, last))


def _batched(iterable, n):
    it = iter(iterable)
    while True:
        chunk = list(itertools.islice(it, n))
        if not chunk:
            return
        yield chunk


def render_region(bbox, min_zoom, max_zoom, server, template, style, out_dir,
                  workers=DEFAULT_WORKERS, delay=0.0, timeout=30.0, log=print):
    """Download all tiles into out_dir/z/x/y.png, skipping existing valid ones (resume).

    Returns (fetched, skipped, failed_list).
    """
    server = check_server_url(server)
    if not (1 <= workers <= MAX_WORKERS):
        raise ValueError("workers must be 1..%d" % MAX_WORKERS)
    opener = make_opener()
    total = sum(tile_math.count_tiles(bbox, z) for z in range(min_zoom, max_zoom + 1))
    counters = {"fetched": 0, "skipped": 0}
    failed = []
    lock = threading.Lock()
    started = time.time()

    def work(tile):
        z, x, y = tile
        path = os.path.join(out_dir, str(z), str(x), "%d.png" % y)
        if is_valid_png_file(path):
            with lock:
                counters["skipped"] += 1
            return
        url = build_tile_url(server, template, style, z, x, y)
        try:
            data = fetch_tile(opener, url, timeout=timeout)
            os.makedirs(os.path.dirname(path), exist_ok=True)
            tmp = path + ".part"
            with open(tmp, "wb") as fh:
                fh.write(data)
            os.replace(tmp, path)
            with lock:
                counters["fetched"] += 1
        except Exception as exc:  # noqa: BLE001 - report and continue
            with lock:
                failed.append((tile, str(exc)))
        if delay:
            time.sleep(delay)

    done = 0
    last_log = 0.0
    with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as pool:
        try:
            for chunk in _batched(tile_math.iter_tiles(bbox, min_zoom, max_zoom), workers * 16):
                list(pool.map(work, chunk))
                done += len(chunk)
                now = time.time()
                if now - last_log >= 2.0 or done == total:
                    last_log = now
                    log("  %d/%d tiles (fetched %d, skipped %d, failed %d) %.0fs" % (
                        done, total, counters["fetched"], counters["skipped"], len(failed), now - started))
        except KeyboardInterrupt:
            pool.shutdown(wait=True, cancel_futures=True)
            log("interrupted; re-run the same command to resume")
            raise
    return counters["fetched"], counters["skipped"], failed


def probe_server(server, template, style, bbox, min_zoom, opener=None):
    """Fetch one tile at the bbox centre to fail fast when the server/style is wrong."""
    lng = (bbox[0] + bbox[2]) / 2.0
    lat = (bbox[1] + bbox[3]) / 2.0
    x, y = tile_math.lonlat_to_tile(lng, lat, min_zoom)
    url = build_tile_url(server, template, style, min_zoom, x, y)
    fetch_tile(opener or make_opener(), url, timeout=30.0, retries=0)


def parse_args(argv=None):
    p = argparse.ArgumentParser(
        description="Render a region from a LOCAL tile server (localhost only) into z/x/y.png and package .mbtiles.")
    p.add_argument("slug", help="region slug from regions.json")
    p.add_argument("--regions-file", default=tile_math.REGIONS_FILE)
    p.add_argument("--server", default="http://127.0.0.1:8080", help="local tile server base URL (localhost only)")
    p.add_argument("--style", default="osm-bright", help="style id on the tile server (default osm-bright)")
    p.add_argument("--url-template", default=DEFAULT_TEMPLATE,
                   help="tile URL template with {server} {style} {z} {x} {y} (default %s)" % DEFAULT_TEMPLATE)
    p.add_argument("--tiles-dir", help="where z/x/y.png are written (default tools/tiles/work/<slug>/tiles)")
    p.add_argument("--output", help="output .mbtiles (default tools/tiles/out/<slug>.mbtiles)")
    p.add_argument("--workers", type=int, default=DEFAULT_WORKERS, help="concurrent requests (default %d, max %d)" % (DEFAULT_WORKERS, MAX_WORKERS))
    p.add_argument("--delay", type=float, default=0.0, help="seconds each worker sleeps after a request")
    p.add_argument("--timeout", type=float, default=30.0)
    p.add_argument("--avg-kb", type=float, help="override avg KB per tile for the size estimate")
    p.add_argument("--tileset-version", default="1")
    p.add_argument("--allow-missing", action="store_true", help="package even if some tiles failed")
    p.add_argument("--no-build", action="store_true", help="only fetch tiles, skip .mbtiles packaging")
    p.add_argument("--force", action="store_true", help="overwrite existing .mbtiles")
    p.add_argument("--dry-run", action="store_true", help="print the tile/size estimate and exit (no network)")
    return p.parse_args(argv)


def main(argv=None):
    args = parse_args(argv)
    try:
        region = tile_math.get_region(args.slug, args.regions_file)
        bbox = tile_math.validate_bbox(region["bbox"])
        min_zoom, max_zoom = int(region["min_zoom"]), int(region["max_zoom"])
        avg_kb = args.avg_kb if args.avg_kb is not None else float(region.get("avg_tile_kb", tile_math.DEFAULT_AVG_TILE_KB))
        server = check_server_url(args.server)
        build_tile_url(server, args.url_template, args.style, 0, 0, 0)  # validate template early
    except (KeyError, ValueError, OSError) as exc:
        print("error: %s" % exc, file=sys.stderr)
        return 2

    est = tile_math.estimate(bbox, min_zoom, max_zoom, avg_kb)
    print("region %s  bbox %s  zoom %d-%d" % (args.slug, bbox, min_zoom, max_zoom))
    print(tile_math.format_estimate(est))
    limit = region.get("max_size_mb")
    if limit and est["size_mb"] > float(limit):
        print("WARNING: estimated %.1f MB exceeds max_size_mb=%s (PocketBase upload limit); "
              "shrink the bbox or lower max_zoom." % (est["size_mb"], limit))
    if args.dry_run:
        return 0

    tiles_dir = args.tiles_dir or os.path.join(HERE, "work", args.slug, "tiles")
    output = args.output or os.path.join(HERE, "out", "%s.mbtiles" % args.slug)
    print("server %s (style %s) -> %s" % (server, args.style, tiles_dir))

    try:
        probe_server(server, args.url_template, args.style, bbox, min_zoom)
    except (RuntimeError, HostRefused) as exc:
        print("error: tile server probe failed: %s" % exc, file=sys.stderr)
        return 2

    try:
        fetched, skipped, failed = render_region(
            bbox, min_zoom, max_zoom, server, args.url_template, args.style, tiles_dir,
            workers=args.workers, delay=args.delay, timeout=args.timeout)
    except (ValueError, HostRefused) as exc:
        print("error: %s" % exc, file=sys.stderr)
        return 2
    except KeyboardInterrupt:
        return 130
    print("fetched %d, skipped (resume) %d, failed %d" % (fetched, skipped, len(failed)))
    if failed:
        for tile, msg in failed[:10]:
            print("  failed z/x/y=%s: %s" % ("/".join(map(str, tile)), msg), file=sys.stderr)
        if not args.allow_missing:
            print("error: %d tiles failed; re-run to retry (existing tiles are kept) or use --allow-missing" % len(failed),
                  file=sys.stderr)
            return 1
    if args.no_build:
        return 0

    try:
        meta, count = build_mbtiles.build_mbtiles(
            tiles_dir, output, region.get("name", args.slug), bounds=bbox, minzoom=min_zoom, maxzoom=max_zoom,
            description=region.get("description", ""), version=args.tileset_version, overwrite=args.force)
    except (build_mbtiles.MBTilesError, ValueError, OSError) as exc:
        print("error: %s" % exc, file=sys.stderr)
        return 2
    size_mb = os.path.getsize(output) / (1024.0 * 1024.0)
    print("wrote %s: %d tiles, %.2f MB" % (output, count, size_mb))
    if limit and size_mb > float(limit):
        print("WARNING: %.1f MB exceeds max_size_mb=%s" % (size_mb, limit))
    rep = build_mbtiles.verify_mbtiles(output)
    build_mbtiles.print_report(rep, output)
    print("set regions.tiles_size_mb = %.1f when uploading" % size_mb)
    return 0 if rep.ok else 1


if __name__ == "__main__":
    sys.exit(main())
