import gzip
import math
import sqlite3
from pathlib import Path

import numpy as np

METERS_PER_DEG_LAT = 111320.0
VOID = -32768


class FlatDem:
    def __init__(self, elevation_m=500.0, slope_deg=3.0):
        self.elevation_m = float(elevation_m)
        self.slope = float(slope_deg)

    def elevation(self, lat, lng):
        return self.elevation_m

    def slope_deg(self, lat, lng):
        return self.slope


class HgtDem:
    def __init__(self, grid, south, west):
        side = grid.shape[0]
        self.grid = grid.astype(np.float64)
        self.grid[grid == VOID] = np.nan
        self.side = side
        self.south = float(south)
        self.west = float(west)
        self.step = 1.0 / (side - 1)

    def contains(self, lat, lng):
        return self.south <= lat <= self.south + 1.0 and self.west <= lng <= self.west + 1.0

    def elevation(self, lat, lng):
        if not self.contains(lat, lng):
            return None
        x = (lng - self.west) / self.step
        y = (self.south + 1.0 - lat) / self.step
        col = min(int(x), self.side - 2)
        row = min(int(y), self.side - 2)
        fx, fy = x - col, y - row
        g = self.grid
        value = (
            g[row, col] * (1 - fx) * (1 - fy)
            + g[row, col + 1] * fx * (1 - fy)
            + g[row + 1, col] * (1 - fx) * fy
            + g[row + 1, col + 1] * fx * fy
        )
        if math.isnan(value):
            return None
        return float(value)

    def slope_deg(self, lat, lng):
        step = self.step
        east = self.elevation(lat, lng + step)
        west = self.elevation(lat, lng - step)
        north = self.elevation(lat + step, lng)
        south = self.elevation(lat - step, lng)
        if None in (east, west, north, south):
            return None
        dx = 2 * step * METERS_PER_DEG_LAT * math.cos(math.radians(lat))
        dy = 2 * step * METERS_PER_DEG_LAT
        return math.degrees(math.atan(math.hypot((east - west) / dx, (north - south) / dy)))


def _tile_origin(url):
    name = url.rsplit("/", 1)[-1].split(".")[0]
    lat_sign = -1 if name[0] == "S" else 1
    lng_sign = -1 if name[3] == "W" else 1
    return lat_sign * int(name[1:3]), lng_sign * int(name[4:7])


def load_dem_from_snapshot(db_path, cache_dir=None):
    cache = Path(cache_dir) / "dem_tile.npz" if cache_dir else None
    if cache is not None and cache.exists():
        z = np.load(cache)
        return HgtDem(z["grid"], float(z["south"]), float(z["west"]))
    conn = sqlite3.connect(str(db_path))
    try:
        row = conn.execute(
            "SELECT url, body FROM raw_fetch WHERE url LIKE '%.hgt.gz' ORDER BY fetched_at DESC LIMIT 1"
        ).fetchone()
    finally:
        conn.close()
    if row is None:
        return None
    url, body = row
    data = bytes(body)
    if data[:2] == b"\x1f\x8b":
        data = gzip.decompress(data)
    cells = len(data) // 2
    side = int(round(math.sqrt(cells)))
    if side * side != cells:
        return None
    grid = np.frombuffer(data, dtype=">i2").reshape(side, side).astype(np.int16)
    south, west = _tile_origin(url)
    if cache is not None:
        cache.parent.mkdir(parents=True, exist_ok=True)
        np.savez_compressed(cache, grid=grid, south=south, west=west)
    return HgtDem(grid, south, west)
