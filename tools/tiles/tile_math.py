#!/usr/bin/env python3
"""Slippy-map (XYZ) tile math and size estimation. Standard library only.

Tile scheme: XYZ, origin top-left (north-west), as used by OSM/Leaflet/flutter_map.
MBTiles stores TMS rows (origin bottom-left); see build_mbtiles.xyz_to_tms_row.

CLI (estimate before rendering):
    python -I tile_math.py --region magelang-sleman
    python -I tile_math.py --bbox 110.15 -7.90 110.55 -7.35 --min-zoom 10 --max-zoom 16 --avg-kb 15
"""

import argparse
import json
import math
import os
import sys

# Web Mercator latitude limit.
MAX_LAT = 85.0511287798066
# Average size of one rendered 256px PNG tile. Override per region ("avg_tile_kb") or via --avg-kb.
DEFAULT_AVG_TILE_KB = 15.0
MAX_ZOOM = 22

REGIONS_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "regions.json")


def clamp_lat(lat):
    return max(-MAX_LAT, min(MAX_LAT, lat))


def validate_bbox(bbox):
    """Return bbox as 4 floats [minLng, minLat, maxLng, maxLat] or raise ValueError."""
    if bbox is None or len(bbox) != 4:
        raise ValueError("bbox must be [minLng, minLat, maxLng, maxLat]")
    min_lng, min_lat, max_lng, max_lat = (float(v) for v in bbox)
    if not all(math.isfinite(v) for v in (min_lng, min_lat, max_lng, max_lat)):
        raise ValueError("bbox values must be finite")
    if not (-180.0 <= min_lng < max_lng <= 180.0):
        raise ValueError("bbox needs -180 <= minLng < maxLng <= 180 (antimeridian crossing unsupported)")
    if not (-90.0 <= min_lat < max_lat <= 90.0):
        raise ValueError("bbox needs -90 <= minLat < maxLat <= 90")
    return [min_lng, min_lat, max_lng, max_lat]


def validate_zoom_range(min_zoom, max_zoom):
    if not (isinstance(min_zoom, int) and isinstance(max_zoom, int)):
        raise ValueError("zoom levels must be integers")
    if not (0 <= min_zoom <= max_zoom <= MAX_ZOOM):
        raise ValueError("need 0 <= min_zoom <= max_zoom <= %d" % MAX_ZOOM)


def lonlat_to_tile_float(lng, lat, z):
    """Fractional XYZ tile coordinates of a point at zoom z."""
    n = 2 ** z
    lat = clamp_lat(lat)
    x = (lng + 180.0) / 360.0 * n
    lat_rad = math.radians(lat)
    y = (1.0 - math.asinh(math.tan(lat_rad)) / math.pi) / 2.0 * n
    return x, y


def lonlat_to_tile(lng, lat, z):
    """Integer XYZ tile (x, y) containing the point, clamped to the valid range."""
    n = 2 ** z
    fx, fy = lonlat_to_tile_float(lng, lat, z)
    x = min(max(int(math.floor(fx)), 0), n - 1)
    y = min(max(int(math.floor(fy)), 0), n - 1)
    return x, y


def tile_to_lonlat(x, y, z):
    """(lng, lat) of the north-west corner of tile (x, y, z). x/y may be fractional."""
    n = 2 ** z
    lng = x / n * 360.0 - 180.0
    lat = math.degrees(math.atan(math.sinh(math.pi * (1.0 - 2.0 * y / n))))
    return lng, lat


def tile_bounds(x, y, z):
    """(west, south, east, north) of an XYZ tile."""
    west, north = tile_to_lonlat(x, y, z)
    east, south = tile_to_lonlat(x + 1, y + 1, z)
    return west, south, east, north


def tile_range(bbox, z):
    """Inclusive (x_min, x_max, y_min, y_max) of tiles covering bbox at zoom z."""
    min_lng, min_lat, max_lng, max_lat = validate_bbox(bbox)
    n = 2 ** z
    fx0, fy0 = lonlat_to_tile_float(min_lng, max_lat, z)  # north-west
    fx1, fy1 = lonlat_to_tile_float(max_lng, min_lat, z)  # south-east
    # A bbox edge lying exactly on a tile boundary must not pull in the neighbouring tile;
    # eps absorbs float round-off from the projection.
    eps = 1e-9
    x_min = int(math.floor(fx0 + eps))
    y_min = int(math.floor(fy0 + eps))
    x_max = int(math.ceil(fx1 - eps)) - 1
    y_max = int(math.ceil(fy1 - eps)) - 1
    x_max = max(x_max, x_min)
    y_max = max(y_max, y_min)
    clamp = lambda v: min(max(v, 0), n - 1)
    return clamp(x_min), clamp(x_max), clamp(y_min), clamp(y_max)


def count_tiles(bbox, z):
    x0, x1, y0, y1 = tile_range(bbox, z)
    return (x1 - x0 + 1) * (y1 - y0 + 1)


def iter_tiles(bbox, min_zoom, max_zoom):
    """Yield (z, x, y) for every tile covering bbox, low zoom first."""
    validate_zoom_range(min_zoom, max_zoom)
    for z in range(min_zoom, max_zoom + 1):
        x0, x1, y0, y1 = tile_range(bbox, z)
        for x in range(x0, x1 + 1):
            for y in range(y0, y1 + 1):
                yield z, x, y


def estimate(bbox, min_zoom, max_zoom, avg_tile_kb=DEFAULT_AVG_TILE_KB):
    """Tile counts and estimated size.

    Returns {"per_zoom": [{"zoom", "tiles", "size_mb"}...], "total_tiles", "size_mb", "avg_tile_kb"}.
    size_mb uses MiB (1024*1024 bytes).
    """
    validate_zoom_range(min_zoom, max_zoom)
    if avg_tile_kb <= 0:
        raise ValueError("avg_tile_kb must be > 0")
    per_zoom = []
    total = 0
    for z in range(min_zoom, max_zoom + 1):
        c = count_tiles(bbox, z)
        total += c
        per_zoom.append({"zoom": z, "tiles": c, "size_mb": c * avg_tile_kb / 1024.0})
    return {
        "per_zoom": per_zoom,
        "total_tiles": total,
        "size_mb": total * avg_tile_kb / 1024.0,
        "avg_tile_kb": avg_tile_kb,
    }


def format_estimate(est):
    lines = ["zoom      tiles   est. MB"]
    for row in est["per_zoom"]:
        lines.append("%4d %10d %9.1f" % (row["zoom"], row["tiles"], row["size_mb"]))
    lines.append("total %9d %9.1f   (avg %.1f KB/tile)" % (est["total_tiles"], est["size_mb"], est["avg_tile_kb"]))
    return "\n".join(lines)


def load_regions(path=REGIONS_FILE):
    with open(path, "r", encoding="utf-8") as fh:
        data = json.load(fh)
    return data["regions"]


def get_region(slug, path=REGIONS_FILE):
    for region in load_regions(path):
        if region.get("slug") == slug:
            validate_bbox(region["bbox"])
            validate_zoom_range(int(region["min_zoom"]), int(region["max_zoom"]))
            return region
    known = ", ".join(r.get("slug", "?") for r in load_regions(path))
    raise KeyError("unknown region %r (known: %s)" % (slug, known))


def main(argv=None):
    p = argparse.ArgumentParser(description="Estimate tile count and size for a bbox (no network, no rendering).")
    p.add_argument("--region", help="slug from regions.json")
    p.add_argument("--regions-file", default=REGIONS_FILE)
    p.add_argument("--bbox", nargs=4, type=float, metavar=("MINLNG", "MINLAT", "MAXLNG", "MAXLAT"))
    p.add_argument("--min-zoom", type=int)
    p.add_argument("--max-zoom", type=int)
    p.add_argument("--avg-kb", type=float, help="average KB per PNG tile (default: region value or %s)" % DEFAULT_AVG_TILE_KB)
    args = p.parse_args(argv)

    try:
        avg = DEFAULT_AVG_TILE_KB
        if args.region:
            r = get_region(args.region, args.regions_file)
            bbox, minz, maxz = r["bbox"], int(r["min_zoom"]), int(r["max_zoom"])
            avg = float(r.get("avg_tile_kb", avg))
            limit = r.get("max_size_mb")
        else:
            if not args.bbox or args.min_zoom is None or args.max_zoom is None:
                p.error("give --region, or --bbox with --min-zoom and --max-zoom")
            bbox, minz, maxz, limit = args.bbox, args.min_zoom, args.max_zoom, None
        if args.bbox:
            bbox = args.bbox
        if args.min_zoom is not None:
            minz = args.min_zoom
        if args.max_zoom is not None:
            maxz = args.max_zoom
        if args.avg_kb is not None:
            avg = args.avg_kb
        est = estimate(bbox, minz, maxz, avg)
    except (KeyError, ValueError, OSError) as exc:
        print("error: %s" % exc, file=sys.stderr)
        return 2

    print("bbox %s  zoom %d-%d" % (validate_bbox(bbox), minz, maxz))
    print(format_estimate(est))
    if limit and est["size_mb"] > float(limit):
        print("WARNING: estimate exceeds max_size_mb=%s; shrink bbox or lower max_zoom." % limit)
    return 0


if __name__ == "__main__":
    sys.exit(main())
