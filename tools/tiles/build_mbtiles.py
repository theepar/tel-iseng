#!/usr/bin/env python3
"""Package a directory of rendered z/x/y.png tiles into an MBTiles 1.3 file. Standard library only.

Build:
    python -I build_mbtiles.py TILES_DIR --output out.mbtiles --name "Magelang + Sleman" \
        --bbox 110.15 -7.90 110.55 -7.35 --verify
Verify an existing file:
    python -I build_mbtiles.py --output out.mbtiles --verify

Tile rows are stored TMS-flipped as required by the MBTiles spec:
    tile_row = 2**zoom - 1 - y_xyz
"""

import argparse
import os
import re
import sqlite3
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tile_math  # noqa: E402

PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
DEFAULT_ATTRIBUTION = "© OpenStreetMap contributors"
REQUIRED_METADATA = ("name", "format", "bounds", "minzoom", "maxzoom", "attribution", "type", "version")
BATCH = 500

SCHEMA = (
    "CREATE TABLE metadata (name text, value text)",
    "CREATE TABLE tiles (zoom_level integer, tile_column integer, tile_row integer, tile_data blob)",
)
TILE_INDEX_SQL = "CREATE UNIQUE INDEX tile_index ON tiles (zoom_level, tile_column, tile_row)"


class MBTilesError(Exception):
    pass


def xyz_to_tms_row(z, y):
    return (1 << z) - 1 - y


def tms_row_to_xyz(z, row):
    return (1 << z) - 1 - row


def _fmt(v):
    return ("%.6f" % v).rstrip("0").rstrip(".")


def scan_tiles(tiles_dir):
    """Yield (z, x, y, path) for every <z>/<x>/<y>.png under tiles_dir, validating coordinates."""
    if not os.path.isdir(tiles_dir):
        raise MBTilesError("not a directory: %s" % tiles_dir)
    for zname in sorted((e for e in os.scandir(tiles_dir) if e.is_dir() and e.name.isdigit()), key=lambda e: int(e.name)):
        z = int(zname.name)
        if z > tile_math.MAX_ZOOM:
            raise MBTilesError("zoom out of range: %s" % zname.path)
        n = 1 << z
        for xname in os.scandir(zname.path):
            if not (xname.is_dir() and xname.name.isdigit()):
                continue
            x = int(xname.name)
            for f in os.scandir(xname.path):
                m = re.fullmatch(r"(\d+)\.png", f.name)
                if not (m and f.is_file()):
                    continue
                y = int(m.group(1))
                if x >= n or y >= n:
                    raise MBTilesError("tile coordinates out of range for zoom %d: %s" % (z, f.path))
                yield z, x, y, f.path


def derive_bounds(coords):
    """Bounds [w, s, e, n] of the max-zoom tiles in coords (iterable of (z, x, y))."""
    coords = list(coords)
    if not coords:
        raise MBTilesError("no tiles found")
    zmax = max(c[0] for c in coords)
    xs = [c[1] for c in coords if c[0] == zmax]
    ys = [c[2] for c in coords if c[0] == zmax]
    west, north = tile_math.tile_to_lonlat(min(xs), min(ys), zmax)
    east, south = tile_math.tile_to_lonlat(max(xs) + 1, max(ys) + 1, zmax)
    return [west, south, east, north]


def build_metadata(name, bounds, minzoom, maxzoom, attribution=DEFAULT_ATTRIBUTION,
                   description="", version="1", center=None, extra=None):
    bounds = tile_math.validate_bbox(bounds)
    if center is None:
        z = min(max(minzoom, 12), maxzoom)
        center = ((bounds[0] + bounds[2]) / 2.0, (bounds[1] + bounds[3]) / 2.0, z)
    meta = {
        "name": name,
        "format": "png",
        "bounds": ",".join(_fmt(v) for v in bounds),
        "center": "%s,%s,%d" % (_fmt(center[0]), _fmt(center[1]), int(center[2])),
        "minzoom": str(int(minzoom)),
        "maxzoom": str(int(maxzoom)),
        "attribution": attribution,
        "type": "baselayer",
        "version": str(version),
    }
    if description:
        meta["description"] = description
    if extra:
        meta.update({str(k): str(v) for k, v in extra.items()})
    return meta


def build_mbtiles(tiles_dir, output, name, bounds=None, minzoom=None, maxzoom=None,
                  attribution=DEFAULT_ATTRIBUTION, description="", version="1",
                  center=None, overwrite=False, progress=None):
    """Write tiles_dir/z/x/y.png into an MBTiles file. Returns (metadata dict, tile count)."""
    coords = []
    for z, x, y, _ in scan_tiles(tiles_dir):
        coords.append((z, x, y))
    if not coords:
        raise MBTilesError("no z/x/y.png tiles found in %s" % tiles_dir)
    zooms = [c[0] for c in coords]
    minzoom = min(zooms) if minzoom is None else minzoom
    maxzoom = max(zooms) if maxzoom is None else maxzoom
    if minzoom > min(zooms) or maxzoom < max(zooms):
        raise MBTilesError("tiles exist outside requested zoom range %d-%d" % (minzoom, maxzoom))
    if bounds is None:
        bounds = derive_bounds(coords)
    meta = build_metadata(name, bounds, minzoom, maxzoom, attribution, description, version, center)

    if os.path.exists(output):
        if not overwrite:
            raise MBTilesError("output exists (use --force to overwrite): %s" % output)
    out_dir = os.path.dirname(os.path.abspath(output))
    os.makedirs(out_dir, exist_ok=True)
    tmp = output + ".part"
    if os.path.exists(tmp):
        os.remove(tmp)

    conn = sqlite3.connect(tmp)
    try:
        conn.execute("PRAGMA synchronous=OFF")
        conn.execute("PRAGMA journal_mode=OFF")
        for stmt in SCHEMA:
            conn.execute(stmt)
        conn.executemany("INSERT INTO metadata (name, value) VALUES (?, ?)", sorted(meta.items()))
        count = 0
        batch = []
        for z, x, y, path in scan_tiles(tiles_dir):
            with open(path, "rb") as fh:
                data = fh.read()
            if not data.startswith(PNG_SIGNATURE):
                raise MBTilesError("not a PNG file: %s" % path)
            batch.append((z, x, xyz_to_tms_row(z, y), sqlite3.Binary(data)))
            if len(batch) >= BATCH:
                conn.executemany("INSERT INTO tiles VALUES (?, ?, ?, ?)", batch)
                count += len(batch)
                batch = []
                if progress:
                    progress(count, len(coords))
        if batch:
            conn.executemany("INSERT INTO tiles VALUES (?, ?, ?, ?)", batch)
            count += len(batch)
        conn.execute(TILE_INDEX_SQL)
        conn.commit()
        conn.execute("VACUUM")
    except BaseException:
        conn.close()
        if os.path.exists(tmp):
            os.remove(tmp)
        raise
    conn.close()
    os.replace(tmp, output)
    return meta, count


class VerifyReport:
    def __init__(self):
        self.errors = []
        self.warnings = []
        self.info = {}

    @property
    def ok(self):
        return not self.errors


def verify_mbtiles(path, integrity=True):
    """Check structure, metadata and tile rows of an MBTiles file. Returns VerifyReport."""
    rep = VerifyReport()
    if not os.path.isfile(path):
        rep.errors.append("file not found: %s" % path)
        return rep
    uri = "file:" + os.path.abspath(path).replace("\\", "/").replace("?", "%3f").replace("#", "%23") + "?mode=ro"
    try:
        conn = sqlite3.connect(uri, uri=True)
    except sqlite3.Error as exc:
        rep.errors.append("cannot open: %s" % exc)
        return rep
    try:
        try:
            tables = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        except sqlite3.DatabaseError as exc:
            rep.errors.append("not a SQLite database: %s" % exc)
            return rep
        for t in ("metadata", "tiles"):
            if t not in tables:
                rep.errors.append("missing table: %s" % t)
        if rep.errors:
            return rep

        cols = [r[1] for r in conn.execute("PRAGMA table_info(tiles)")]
        if cols != ["zoom_level", "tile_column", "tile_row", "tile_data"]:
            rep.errors.append("unexpected tiles columns: %s" % cols)

        unique_ok = False
        for idx in conn.execute("PRAGMA index_list(tiles)").fetchall():
            if idx[2]:
                icols = [r[2] for r in conn.execute("PRAGMA index_info(%s)" % idx[1].replace('"', ""))]
                if icols == ["zoom_level", "tile_column", "tile_row"]:
                    unique_ok = True
        if not unique_ok:
            rep.errors.append("missing unique index on tiles (zoom_level, tile_column, tile_row)")

        meta = dict(conn.execute("SELECT name, value FROM metadata").fetchall())
        rep.info["metadata"] = meta
        for key in REQUIRED_METADATA:
            if not meta.get(key):
                rep.errors.append("missing metadata: %s" % key)
        if meta.get("format") and meta["format"] != "png":
            rep.errors.append("metadata format must be png, got %r" % meta["format"])
        if meta.get("type") and meta["type"] != "baselayer":
            rep.warnings.append("metadata type is %r, expected baselayer" % meta["type"])

        bounds = None
        if meta.get("bounds"):
            try:
                bounds = tile_math.validate_bbox([float(v) for v in meta["bounds"].split(",")])
            except ValueError as exc:
                rep.errors.append("bad bounds %r: %s" % (meta["bounds"], exc))
        mz = xz = None
        try:
            mz, xz = int(meta["minzoom"]), int(meta["maxzoom"])
        except (KeyError, ValueError):
            rep.errors.append("minzoom/maxzoom must be integers")

        total = conn.execute("SELECT COUNT(*) FROM tiles").fetchone()[0]
        rep.info["tiles"] = total
        if total == 0:
            rep.errors.append("tiles table is empty")
            return rep

        amin, amax = conn.execute("SELECT MIN(zoom_level), MAX(zoom_level) FROM tiles").fetchone()
        rep.info["zoom_range"] = (amin, amax)
        if mz is not None and xz is not None:
            if amin < mz or amax > xz:
                rep.errors.append("tiles at zoom %d-%d fall outside metadata zoom %d-%d" % (amin, amax, mz, xz))
            elif (amin, amax) != (mz, xz):
                rep.warnings.append("metadata zoom %d-%d but tiles only cover %d-%d" % (mz, xz, amin, amax))

        bad_rows = conn.execute(
            "SELECT COUNT(*) FROM tiles WHERE zoom_level < 0 OR zoom_level > ? "
            "OR tile_column < 0 OR tile_column >= (1 << zoom_level) "
            "OR tile_row < 0 OR tile_row >= (1 << zoom_level)", (tile_math.MAX_ZOOM,)).fetchone()[0]
        if bad_rows:
            rep.errors.append("%d tiles have out-of-range column/row (TMS flip wrong?)" % bad_rows)

        bad_png = conn.execute(
            "SELECT COUNT(*) FROM tiles WHERE tile_data IS NULL OR substr(tile_data, 1, 8) != ?",
            (sqlite3.Binary(PNG_SIGNATURE),)).fetchone()[0]
        if bad_png:
            rep.errors.append("%d tiles are not PNG data" % bad_png)

        if bounds is not None:
            missing = []
            for z in range(amin, amax + 1):
                x0, x1, y0, y1 = tile_math.tile_range(bounds, z)
                expected = (x1 - x0 + 1) * (y1 - y0 + 1)
                actual = conn.execute(
                    "SELECT COUNT(*) FROM tiles WHERE zoom_level=? AND tile_column BETWEEN ? AND ? "
                    "AND tile_row BETWEEN ? AND ?",
                    (z, x0, x1, (1 << z) - 1 - y1, (1 << z) - 1 - y0)).fetchone()[0]
                if actual < expected:
                    missing.append("z%d: %d/%d" % (z, actual, expected))
            if missing:
                rep.warnings.append("incomplete coverage of bounds (tiles present/expected): " + ", ".join(missing))

        if integrity:
            res = conn.execute("PRAGMA integrity_check").fetchone()[0]
            if res != "ok":
                rep.errors.append("integrity_check: %s" % res)
    except sqlite3.Error as exc:
        rep.errors.append("sqlite error: %s" % exc)
    finally:
        conn.close()
    rep.info["size_mb"] = os.path.getsize(path) / (1024.0 * 1024.0)
    return rep


def print_report(rep, path):
    print("verify %s" % path)
    info = rep.info
    if "tiles" in info:
        print("  tiles: %d  zoom: %s  size: %.2f MB" % (info["tiles"], info.get("zoom_range"), info.get("size_mb", 0.0)))
    for w in rep.warnings:
        print("  WARN: %s" % w)
    for e in rep.errors:
        print("  ERROR: %s" % e)
    print("  result: %s" % ("OK" if rep.ok else "FAILED"))


def parse_args(argv=None):
    p = argparse.ArgumentParser(description="Build / verify an MBTiles 1.3 raster tileset from z/x/y.png tiles.")
    p.add_argument("tiles_dir", nargs="?", help="directory with z/x/y.png (omit with --verify to check an existing file)")
    p.add_argument("-o", "--output", required=True, help="output .mbtiles path")
    p.add_argument("--name", help="tileset name (metadata)")
    p.add_argument("--bbox", nargs=4, type=float, metavar=("MINLNG", "MINLAT", "MAXLNG", "MAXLAT"),
                   help="bounds; derived from the max-zoom tiles if omitted")
    p.add_argument("--min-zoom", type=int)
    p.add_argument("--max-zoom", type=int)
    p.add_argument("--center", nargs=3, type=float, metavar=("LNG", "LAT", "ZOOM"))
    p.add_argument("--attribution", default=DEFAULT_ATTRIBUTION)
    p.add_argument("--description", default="")
    p.add_argument("--tileset-version", default="1", help="metadata 'version' value (default 1)")
    p.add_argument("--force", action="store_true", help="overwrite an existing output file")
    p.add_argument("--verify", action="store_true", help="verify the file (after building, or an existing one if no tiles_dir)")
    return p.parse_args(argv)


def main(argv=None):
    args = parse_args(argv)
    try:
        if args.tiles_dir:
            name = args.name or os.path.splitext(os.path.basename(args.output))[0]

            def progress(done, total):
                print("  packed %d/%d" % (done, total), end="\r", flush=True)

            meta, count = build_mbtiles(
                args.tiles_dir, args.output, name, bounds=args.bbox, minzoom=args.min_zoom,
                maxzoom=args.max_zoom, attribution=args.attribution, description=args.description,
                version=args.tileset_version, center=args.center, overwrite=args.force, progress=progress)
            print("wrote %s: %d tiles, %.2f MB" % (args.output, count, os.path.getsize(args.output) / (1024.0 * 1024.0)))
        elif not args.verify:
            print("error: give tiles_dir to build, or --verify to check an existing file", file=sys.stderr)
            return 2
        if args.verify:
            rep = verify_mbtiles(args.output)
            print_report(rep, args.output)
            return 0 if rep.ok else 1
    except (MBTilesError, ValueError, OSError) as exc:
        print("error: %s" % exc, file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
