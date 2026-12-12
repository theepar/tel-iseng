import json
import zlib

from .. import dem
from ..errors import SourceLimitExceeded

SOURCE = "elevation"
LICENSE = "Public domain (NASA SRTM via AWS Terrain Tiles)"
DEFAULT_BASE = "https://elevation-tiles-prod.s3.amazonaws.com/skadi/"
MAX_TILE_BYTES = 40 * 1024 * 1024
TILE_TTL = 365 * 86400.0

META = {
    "name": SOURCE,
    "title": "SRTM 1 arc-second elevation tiles (AWS Terrain Tiles, skadi)",
    "url": "https://registry.opendata.aws/terrain-tiles/",
    "license": LICENSE,
    "attribution": "Elevation: NASA SRTM, distributed through Mapzen/AWS Terrain Tiles. Show this credit where elevation is used.",
    "terms_note": (
        "One 1x1 degree tile per run, about 12 MB gzipped, cached in raw_fetch so later runs make no request. "
        "Fills places.elevation_m only where it is empty and stores the DEM value and slope in tags_json. "
        "SRTM is a surface model: tree canopy and buildings raise values by several metres."
    ),
    "restricted": False,
    "min_interval": 2.0,
}


def tile_url(base, name):
    return "%s%s/%s.hgt.gz" % (base, name[:3], name)


def inflate(body):
    decoder = zlib.decompressobj(16 + zlib.MAX_WBITS)
    data = decoder.decompress(body, MAX_TILE_BYTES + 1)
    if len(data) > MAX_TILE_BYTES or decoder.unconsumed_tail:
        raise SourceLimitExceeded("elevation tile inflates beyond %d bytes" % MAX_TILE_BYTES)
    return data


def load_tile(client, base, name):
    response = client.fetch(tile_url(base, name), source=SOURCE, ttl=TILE_TTL, min_interval=META["min_interval"])
    south, west = dem.tile_origin(name)
    return dem.HgtTile(inflate(response.body), south, west)


def collect(client, store, bbox, limits):
    base = limits.get("base_url") or DEFAULT_BASE
    if not base.endswith("/"):
        base += "/"
    tiles = [load_tile(client, base, name) for name in dem.tiles_for_bbox(bbox)]
    rows = store.conn.execute("SELECT id, lat, lng, elevation_m, tags_json FROM places").fetchall()
    updated = 0
    outside = 0
    with store.transaction():
        for row in rows:
            tile = next((t for t in tiles if t.contains(row["lat"], row["lng"])), None)
            height = tile.elevation(row["lat"], row["lng"]) if tile else None
            if height is None:
                outside += 1
                continue
            slope = tile.slope_deg(row["lat"], row["lng"])
            tags = json.loads(row["tags_json"]) if row["tags_json"] else {}
            tags["dem_elevation_m"] = round(height, 1)
            if slope is not None:
                tags["dem_slope_deg"] = round(slope, 1)
            elevation = row["elevation_m"] if row["elevation_m"] is not None else round(height, 1)
            store.conn.execute(
                "UPDATE places SET elevation_m = ?, tags_json = ? WHERE id = ?",
                (elevation, json.dumps(tags, ensure_ascii=False, separators=(",", ":")), row["id"]),
            )
            updated += 1
    return {"tiles": len(tiles), "places_updated": updated, "places_without_dem": outside}
