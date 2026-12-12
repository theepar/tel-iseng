import math

import numpy as np

from .constants import EARTH_RADIUS_M


def haversine_m(lat1, lng1, lat2, lng2):
    rad = math.pi / 180.0
    lat1 = np.asarray(lat1, dtype=float)
    lng1 = np.asarray(lng1, dtype=float)
    lat2 = np.asarray(lat2, dtype=float)
    lng2 = np.asarray(lng2, dtype=float)
    d_lat = (lat2 - lat1) * rad
    d_lng = (lng2 - lng1) * rad
    a = np.sin(d_lat / 2) ** 2 + np.cos(lat1 * rad) * np.cos(lat2 * rad) * np.sin(d_lng / 2) ** 2
    out = 2 * EARTH_RADIUS_M * np.arcsin(np.minimum(1.0, np.sqrt(a)))
    return float(out) if out.ndim == 0 else out


def bearing_deg(lat1, lng1, lat2, lng2):
    rad = math.pi / 180.0
    lat1 = np.asarray(lat1, dtype=float)
    lat2 = np.asarray(lat2, dtype=float)
    d_lng = (np.asarray(lng2, dtype=float) - np.asarray(lng1, dtype=float)) * rad
    y = np.sin(d_lng) * np.cos(lat2 * rad)
    x = np.cos(lat1 * rad) * np.sin(lat2 * rad) - np.sin(lat1 * rad) * np.cos(lat2 * rad) * np.cos(d_lng)
    out = np.mod(np.arctan2(y, x) / rad + 360.0, 360.0)
    return float(out) if out.ndim == 0 else out


def angle_diff_deg(a, b):
    d = np.mod(np.abs(np.asarray(a, dtype=float) - np.asarray(b, dtype=float)), 360.0)
    out = np.where(d > 180.0, 360.0 - d, d)
    return float(out) if out.ndim == 0 else out


def destination(lat, lng, bearing, distance_m):
    rad = math.pi / 180.0
    ang = distance_m / EARTH_RADIUS_M
    b = bearing * rad
    lat1 = lat * rad
    lng1 = lng * rad
    lat2 = math.asin(math.sin(lat1) * math.cos(ang) + math.cos(lat1) * math.sin(ang) * math.cos(b))
    lng2 = lng1 + math.atan2(math.sin(b) * math.sin(ang) * math.cos(lat1), math.cos(ang) - math.sin(lat1) * math.sin(lat2))
    return lat2 / rad, ((lng2 / rad + 540.0) % 360.0) - 180.0


def in_bbox(bbox, lat, lng):
    return bbox[0] <= lng <= bbox[2] and bbox[1] <= lat <= bbox[3]


def to_local_m(ref_lat, lat, lng, ref_lng=0.0):
    k = math.pi / 180.0 * EARTH_RADIUS_M
    x = (np.asarray(lng, dtype=float) - ref_lng) * k * math.cos(math.radians(ref_lat))
    y = (np.asarray(lat, dtype=float) - ref_lat) * k
    return x, y


def points_in_ring(ring, lats, lngs):
    ring = np.asarray(ring, dtype=float)
    px = np.atleast_1d(np.asarray(lngs, dtype=float))
    py = np.atleast_1d(np.asarray(lats, dtype=float))
    xi, yi = ring[:, 0], ring[:, 1]
    xj, yj = np.roll(xi, 1), np.roll(yi, 1)
    py_col = py[:, None]
    cond = (yi > py_col) != (yj > py_col)
    dy = np.where(yj == yi, 1.0, yj - yi)
    x_cross = (xj - xi) * (py_col - yi) / dy + xi
    crossings = (cond & (px[:, None] < x_cross)).sum(axis=1)
    return (crossings % 2) == 1


def points_in_any(rings, lats, lngs):
    lats = np.atleast_1d(np.asarray(lats, dtype=float))
    lngs = np.atleast_1d(np.asarray(lngs, dtype=float))
    out = np.zeros(lats.shape[0], dtype=bool)
    for ring in rings:
        out |= points_in_ring(ring, lats, lngs)
    return out


def point_in_any(rings, lat, lng):
    return bool(points_in_any(rings, [lat], [lng])[0])


def sample_path(lat1, lng1, lat2, lng2, step_m=250.0, max_points=80):
    length = haversine_m(lat1, lng1, lat2, lng2)
    n = int(min(max_points, max(8, math.ceil(length / step_m) + 1)))
    t = np.linspace(0.0, 1.0, n)
    return lat1 + (lat2 - lat1) * t, lng1 + (lng2 - lng1) * t


def min_distance_to_path_m(lat1, lng1, lat2, lng2, p_lat, p_lng):
    ref_lat = (lat1 + lat2) / 2
    ref_lng = (lng1 + lng2) / 2
    ax, ay = to_local_m(ref_lat, lat1, lng1, ref_lng)
    bx, by = to_local_m(ref_lat, lat2, lng2, ref_lng)
    px, py = to_local_m(ref_lat, p_lat, p_lng, ref_lng)
    dx, dy = bx - ax, by - ay
    denom = dx * dx + dy * dy
    if denom <= 0:
        return float(np.hypot(px - ax, py - ay))
    t = np.clip(((px - ax) * dx + (py - ay) * dy) / denom, 0.0, 1.0)
    return float(np.hypot(px - (ax + t * dx), py - (ay + t * dy)))
