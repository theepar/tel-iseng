import math

from .geo import PointIndex


def cells_within(demand_cells, cell, x, y, radius):
    cx = int(math.floor(x / cell))
    cy = int(math.floor(y / cell))
    reach = int(math.ceil(radius / cell)) + 1
    out = []
    for ix in range(cx - reach, cx + reach + 1):
        for iy in range(cy - reach, cy + reach + 1):
            count = demand_cells.get((ix, iy))
            if not count:
                continue
            if math.hypot((ix + 0.5) * cell - x, (iy + 0.5) * cell - y) <= radius:
                out.append(((ix, iy), count))
    return out


def select(params, scored, demand_cells):
    spacing = params["min_spacing_m"]
    min_score = params["min_score"]
    radius = params["coverage_radius_m"]
    cell = params["demand_cell_m"]
    min_new = params["min_new_buildings"]
    ordered = sorted(scored, key=lambda c: (-c["score"], c["id"]))
    selected = []
    index = PointIndex(spacing)
    covered = set()
    stats = {"source_tag_kept": 0, "below_min_score": 0, "suppressed_by_spacing": 0, "no_new_coverage": 0, "selected": 0}
    rejected = []
    for cand in ordered:
        if not cand["source_tag"]:
            continue
        selected.append(cand)
        index.add(cand["x"], cand["y"], cand["id"])
        for key, _ in cells_within(demand_cells, cell, cand["x"], cand["y"], radius):
            covered.add(key)
        stats["source_tag_kept"] += 1
    for cand in ordered:
        if cand["source_tag"]:
            continue
        if cand["score"] < min_score:
            stats["below_min_score"] += 1
            rejected.append((cand["id"], "score_below_min"))
            continue
        near = index.nearest(cand["x"], cand["y"], spacing)
        if near is not None and near[0] < spacing:
            stats["suppressed_by_spacing"] += 1
            rejected.append((cand["id"], "spacing"))
            continue
        reach = cells_within(demand_cells, cell, cand["x"], cand["y"], radius)
        fresh = [(key, count) for key, count in reach if key not in covered]
        if sum(count for _, count in fresh) < min_new:
            stats["no_new_coverage"] += 1
            rejected.append((cand["id"], "no_new_coverage"))
            continue
        selected.append(cand)
        index.add(cand["x"], cand["y"], cand["id"])
        for key, _ in fresh:
            covered.add(key)
    selected.sort(key=lambda c: (-c["score"], c["id"]))
    stats["selected"] = len(selected)
    return selected, stats, rejected
