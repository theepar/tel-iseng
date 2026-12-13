import math

EARTH_RADIUS_M = 6371008.8
M_PER_DEG = EARTH_RADIUS_M * math.pi / 180.0


def haversine_m(lat1, lng1, lat2, lng2):
    p1 = math.radians(lat1)
    p2 = math.radians(lat2)
    dp = p2 - p1
    dl = math.radians(lng2 - lng1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * EARTH_RADIUS_M * math.asin(min(1.0, math.sqrt(a)))


class Projection:
    def __init__(self, lat0, lng0):
        self.lat0 = lat0
        self.lng0 = lng0
        self.kx = M_PER_DEG * math.cos(math.radians(lat0))
        self.ky = M_PER_DEG

    def forward(self, lat, lng):
        return (lng - self.lng0) * self.kx, (lat - self.lat0) * self.ky

    def inverse(self, x, y):
        return self.lat0 + y / self.ky, self.lng0 + x / self.kx


def polygon_area_centroid(points):
    n = len(points)
    if n >= 2 and points[0] == points[-1]:
        n -= 1
    if n < 3:
        return None
    twice = 0.0
    cx = 0.0
    cy = 0.0
    for i in range(n):
        x0, y0 = points[i]
        x1, y1 = points[(i + 1) % n]
        cross = x0 * y1 - x1 * y0
        twice += cross
        cx += (x0 + x1) * cross
        cy += (y0 + y1) * cross
    if twice == 0.0:
        return None
    area = abs(twice) / 2.0
    return area, cx / (3.0 * twice), cy / (3.0 * twice)


def point_in_polygon(px, py, points):
    inside = False
    n = len(points)
    j = n - 1
    for i in range(n):
        xi, yi = points[i]
        xj, yj = points[j]
        if (yi > py) != (yj > py) and px < (xj - xi) * (py - yi) / (yj - yi) + xi:
            inside = not inside
        j = i
    return inside


def point_segment_distance(px, py, ax, ay, bx, by):
    dx = bx - ax
    dy = by - ay
    length2 = dx * dx + dy * dy
    if length2 == 0.0:
        return math.hypot(px - ax, py - ay), ax, ay
    t = ((px - ax) * dx + (py - ay) * dy) / length2
    if t < 0.0:
        t = 0.0
    elif t > 1.0:
        t = 1.0
    qx = ax + t * dx
    qy = ay + t * dy
    return math.hypot(px - qx, py - qy), qx, qy


def point_polyline_distance(px, py, points):
    best = None
    for i in range(1, len(points)):
        d, qx, qy = point_segment_distance(px, py, points[i - 1][0], points[i - 1][1], points[i][0], points[i][1])
        if best is None or d < best[0]:
            best = (d, qx, qy)
    return best


class SegmentIndex:
    def __init__(self, cell_m=500.0):
        self.cell = float(cell_m)
        self.cells = {}
        self.count = 0

    def add_polyline(self, points, tag=None):
        for i in range(1, len(points)):
            self.add_segment(points[i - 1][0], points[i - 1][1], points[i][0], points[i][1], tag)

    def add_segment(self, ax, ay, bx, by, tag=None):
        cell = self.cell
        seg = (ax, ay, bx, by, tag)
        x0 = int(math.floor(min(ax, bx) / cell))
        x1 = int(math.floor(max(ax, bx) / cell))
        y0 = int(math.floor(min(ay, by) / cell))
        y1 = int(math.floor(max(ay, by) / cell))
        cells = self.cells
        for ix in range(x0, x1 + 1):
            for iy in range(y0, y1 + 1):
                bucket = cells.get((ix, iy))
                if bucket is None:
                    cells[(ix, iy)] = [seg]
                else:
                    bucket.append(seg)
        self.count += 1

    def nearest(self, px, py, max_dist):
        cell = self.cell
        cx = int(math.floor(px / cell))
        cy = int(math.floor(py / cell))
        rings = int(math.ceil(max_dist / cell)) + 1
        best = None
        seen = set()
        for ring in range(rings + 1):
            if best is not None and (ring - 1) * cell > best[0]:
                break
            for ix in range(cx - ring, cx + ring + 1):
                for iy in range(cy - ring, cy + ring + 1):
                    if max(abs(ix - cx), abs(iy - cy)) != ring:
                        continue
                    bucket = self.cells.get((ix, iy))
                    if not bucket:
                        continue
                    for seg in bucket:
                        sid = id(seg)
                        if sid in seen:
                            continue
                        seen.add(sid)
                        d, qx, qy = point_segment_distance(px, py, seg[0], seg[1], seg[2], seg[3])
                        if d <= max_dist and (best is None or d < best[0] or (d == best[0] and _tag_key(seg[4]) < _tag_key(best[3]))):
                            best = (d, qx, qy, seg[4])
        return best


def _tag_key(tag):
    return "" if tag is None else str(tag)


class PointIndex:
    def __init__(self, cell_m=250.0):
        self.cell = float(cell_m)
        self.cells = {}

    def add(self, x, y, payload=None):
        key = (int(math.floor(x / self.cell)), int(math.floor(y / self.cell)))
        bucket = self.cells.get(key)
        if bucket is None:
            self.cells[key] = [(x, y, payload)]
        else:
            bucket.append((x, y, payload))

    def nearest(self, px, py, max_dist, skip=None):
        cell = self.cell
        cx = int(math.floor(px / cell))
        cy = int(math.floor(py / cell))
        rings = int(math.ceil(max_dist / cell)) + 1
        best = None
        for ring in range(rings + 1):
            if best is not None and (ring - 1) * cell > best[0]:
                break
            for ix in range(cx - ring, cx + ring + 1):
                for iy in range(cy - ring, cy + ring + 1):
                    if max(abs(ix - cx), abs(iy - cy)) != ring:
                        continue
                    bucket = self.cells.get((ix, iy))
                    if not bucket:
                        continue
                    for x, y, payload in bucket:
                        if skip is not None and payload == skip:
                            continue
                        d = math.hypot(px - x, py - y)
                        if d <= max_dist and (best is None or d < best[0] or (d == best[0] and _tag_key(payload) < _tag_key(best[2]))):
                            best = (d, x, y, payload)
        return best

    def within(self, px, py, radius):
        cell = self.cell
        cx = int(math.floor(px / cell))
        cy = int(math.floor(py / cell))
        reach = int(math.ceil(radius / cell))
        out = []
        for ix in range(cx - reach, cx + reach + 1):
            for iy in range(cy - reach, cy + reach + 1):
                bucket = self.cells.get((ix, iy))
                if not bucket:
                    continue
                for x, y, payload in bucket:
                    if math.hypot(px - x, py - y) <= radius:
                        out.append((x, y, payload))
        return out
