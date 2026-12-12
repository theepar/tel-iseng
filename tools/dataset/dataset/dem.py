import math
import struct

VOID = -32768
METERS_PER_DEG_LAT = 111320.0


class DemError(ValueError):
    pass


class HgtTile:
    def __init__(self, data, south, west):
        if len(data) % 2:
            raise DemError("hgt data length must be even")
        cells = len(data) // 2
        side = int(round(math.sqrt(cells)))
        if side * side != cells or side < 2:
            raise DemError("hgt data is not a square grid")
        self.side = side
        self.south = float(south)
        self.west = float(west)
        self.step = 1.0 / (side - 1)
        self._values = struct.unpack(">%dh" % cells, data)

    def contains(self, lat, lng):
        return self.south <= lat <= self.south + 1.0 and self.west <= lng <= self.west + 1.0

    def _node(self, row, col):
        value = self._values[row * self.side + col]
        return None if value == VOID else value

    def elevation(self, lat, lng):
        if not self.contains(lat, lng):
            return None
        x = (lng - self.west) / self.step
        y = (self.south + 1.0 - lat) / self.step
        col = min(int(x), self.side - 2)
        row = min(int(y), self.side - 2)
        fx = x - col
        fy = y - row
        corners = (
            (self._node(row, col), (1 - fx) * (1 - fy)),
            (self._node(row, col + 1), fx * (1 - fy)),
            (self._node(row + 1, col), (1 - fx) * fy),
            (self._node(row + 1, col + 1), fx * fy),
        )
        if any(value is None for value, _ in corners):
            return None
        return sum(value * weight for value, weight in corners)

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
        gx = (east - west) / dx
        gy = (north - south) / dy
        return math.degrees(math.atan(math.hypot(gx, gy)))


def tile_name(lat, lng):
    south = math.floor(lat)
    west = math.floor(lng)
    return "%s%02d%s%03d" % ("N" if south >= 0 else "S", abs(south), "E" if west >= 0 else "W", abs(west))


def tile_origin(name):
    if len(name) != 7 or name[0] not in "NS" or name[3] not in "EW":
        raise DemError("bad tile name %r" % name)
    south = int(name[1:3]) * (1 if name[0] == "N" else -1)
    west = int(name[4:7]) * (1 if name[3] == "E" else -1)
    return south, west


def tiles_for_bbox(bbox):
    lon_min, lat_min, lon_max, lat_max = bbox
    names = []
    for lat in range(math.floor(lat_min), math.floor(lat_max) + 1):
        for lng in range(math.floor(lon_min), math.floor(lon_max) + 1):
            names.append(tile_name(lat + 0.5, lng + 0.5))
    return names
