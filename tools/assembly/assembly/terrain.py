import gzip
import math
import os
import sqlite3

from . import config
from ._dataset import dataset_dem


def extract_dem(source_db, out_path, tile=config.DEM_TILE, url_suffix=config.DEM_URL_SUFFIX):
    uri = "file:%s?mode=ro" % os.path.abspath(source_db).replace("\\", "/")
    conn = sqlite3.connect(uri, uri=True)
    try:
        row = conn.execute(
            "SELECT body, status FROM raw_fetch WHERE url LIKE ? AND body IS NOT NULL ORDER BY fetch_seq DESC, id DESC LIMIT 1",
            ("%" + url_suffix,),
        ).fetchone()
    finally:
        conn.close()
    if row is None:
        raise FileNotFoundError("no cached SRTM tile %s in %s" % (tile, source_db))
    body = bytes(row[0])
    data = gzip.decompress(body) if body[:2] == b"\x1f\x8b" else body
    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    with open(out_path, "wb") as handle:
        handle.write(data)
    return len(data)


class Terrain:
    def __init__(self, tile, smooth_cells=2):
        self.tile = tile
        self.smooth_cells = smooth_cells

    @classmethod
    def load(cls, path, smooth_cells=2):
        name = os.path.splitext(os.path.basename(path))[0]
        try:
            south, west = dataset_dem.tile_origin(name)
        except dataset_dem.DemError:
            raise ValueError("DEM file name must be an SRTM tile name such as S08E110.hgt, got %s" % os.path.basename(path))
        with open(path, "rb") as handle:
            data = handle.read()
        return cls(dataset_dem.HgtTile(data, south, west), smooth_cells)

    def elevation(self, lat, lng):
        return self.tile.elevation(lat, lng)

    def slope_deg(self, lat, lng):
        step = self.tile.step
        span = self.smooth_cells
        m_lat = dataset_dem.METERS_PER_DEG_LAT
        m_lng = m_lat * math.cos(math.radians(lat))
        gxs = []
        gys = []
        for k in (-1, 0, 1):
            east = self.tile.elevation(lat + k * step, lng + span * step)
            west = self.tile.elevation(lat + k * step, lng - span * step)
            north = self.tile.elevation(lat + span * step, lng + k * step)
            south = self.tile.elevation(lat - span * step, lng + k * step)
            if None in (east, west, north, south):
                return None
            gxs.append((east - west) / (2 * span * step * m_lng))
            gys.append((north - south) / (2 * span * step * m_lat))
        gx = sum(gxs) / 3.0
        gy = sum(gys) / 3.0
        return math.degrees(math.atan(math.hypot(gx, gy)))
