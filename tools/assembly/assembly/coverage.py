from . import zones
from .geo import PointIndex, haversine_m

RADII_M = (500.0, 1000.0, 2000.0)


def coverage_report(params, scan, proj, selected, summit, place_index, top_clusters=15):
    cell = params["demand_cell_m"]
    cov_radius = params["coverage_radius_m"]
    cells = scan.demand_cells
    index = PointIndex(500.0)
    for cand in selected:
        index.add(cand["x"], cand["y"], cand["id"])
    max_radius = max(max(RADII_M), cov_radius)
    keys = sorted(cells)
    total_cells = len(keys)
    total_buildings = sum(cells.values())
    nearest = {}
    inside = {}

    def summit_position(x, y):
        lat, lng = proj.inverse(x, y)
        distance = haversine_m(lat, lng, summit["lat"], summit["lng"])
        bearing = zones.bearing_deg(x - summit["x"], y - summit["y"])
        return distance, distance < zones.exclusion_radius_m(params, bearing)

    for key in keys:
        cx = (key[0] + 0.5) * cell
        cy = (key[1] + 0.5) * cell
        hit = index.nearest(cx, cy, max_radius)
        nearest[key] = hit[0] if hit else None
        _, inside[key] = summit_position(cx, cy)

    def shares(subset):
        n_cells = len(subset)
        n_buildings = sum(cells[k] for k in subset)
        out = {"cells": n_cells, "buildings": n_buildings}
        for radius in sorted(set(RADII_M) | {cov_radius}):
            hit_cells = [k for k in subset if nearest[k] is not None and nearest[k] <= radius]
            out["within_%dm" % int(radius)] = {
                "cell_share": round(len(hit_cells) / n_cells, 4) if n_cells else None,
                "building_share": round(sum(cells[k] for k in hit_cells) / n_buildings, 4) if n_buildings else None,
            }
        return out

    all_keys = keys
    outside_keys = [k for k in keys if not inside[k]]
    inside_keys = [k for k in keys if inside[k]]
    uncovered = [k for k in keys if nearest[k] is None or nearest[k] > cov_radius]
    uncovered_set = set(uncovered)
    seen = set()
    clusters = []
    for start in uncovered:
        if start in seen:
            continue
        stack = [start]
        seen.add(start)
        members = []
        while stack:
            cur = stack.pop()
            members.append(cur)
            for dx in (-1, 0, 1):
                for dy in (-1, 0, 1):
                    nxt = (cur[0] + dx, cur[1] + dy)
                    if nxt in uncovered_set and nxt not in seen:
                        seen.add(nxt)
                        stack.append(nxt)
        members.sort()
        weight = sum(cells[k] for k in members)
        mx = sum((k[0] + 0.5) * cell * cells[k] for k in members) / weight
        my = sum((k[1] + 0.5) * cell * cells[k] for k in members) / weight
        lat, lng = proj.inverse(mx, my)
        summit_distance, inside_exclusion = summit_position(mx, my)
        near = place_index.nearest(mx, my, params["name_place_search_m"])
        clusters.append(
            {
                "buildings": weight,
                "cells": len(members),
                "lat": round(lat, 5),
                "lng": round(lng, 5),
                "summit_dist_km": round(summit_distance / 1000.0, 1),
                "inside_summit_exclusion": inside_exclusion,
                "nearest_named_place": near[3][0] if near else None,
                "nearest_named_place_m": round(near[0]) if near else None,
            }
        )
    clusters.sort(key=lambda c: (-c["buildings"], c["lat"], c["lng"]))
    uncovered_buildings = sum(cells[k] for k in uncovered)
    return {
        "demand_proxy": "OSM building=* ways counted per %d m cell; no population data is used" % int(cell),
        "coverage_rule": "a cell counts as covered when its centre is within %d m (straight line) of a selected point" % int(cov_radius),
        "selected_points": len(selected),
        "all_cells": shares(all_keys),
        "cells_outside_summit_exclusion": shares(outside_keys),
        "cells_inside_summit_exclusion": shares(inside_keys),
        "uncovered": {
            "cells": len(uncovered),
            "buildings": uncovered_buildings,
            "building_share": round(uncovered_buildings / total_buildings, 4) if total_buildings else None,
            "clusters_total": len(clusters),
            "top_clusters": clusters[:top_clusters],
        },
        "total_cells": total_cells,
        "total_buildings": total_buildings,
    }
