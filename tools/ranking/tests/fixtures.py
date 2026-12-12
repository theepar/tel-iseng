import numpy as np
import pandas as pd

from ranking import geo, hazard
from ranking.constants import REGION_BBOX, SUMMIT_LAT, SUMMIT_LNG
from ranking.data import CANDIDATE_COLUMNS, Context
from ranking.dem import FlatDem
from ranking.scenarios import Scenario
from ranking.travel import RouteEstimate


def square_ring(lat, lng, half_deg):
    return np.array(
        [
            [lng - half_deg, lat - half_deg],
            [lng + half_deg, lat - half_deg],
            [lng + half_deg, lat + half_deg],
            [lng - half_deg, lat + half_deg],
            [lng - half_deg, lat - half_deg],
        ]
    )


def make_candidate(cand_id, lat, lng, kind="shelter", capacity=0, facilities=(), known=False, krb=0, elev=500.0, slope=3.0):
    return {
        "cand_id": cand_id,
        "name": cand_id,
        "type": kind,
        "lat": lat,
        "lng": lng,
        "elevation_m": elev,
        "slope_deg": slope,
        "capacity": capacity,
        "capacity_verified": False,
        "capacity_suspect_default": capacity == 300,
        "facilities": list(facilities),
        "facilities_known": known,
        "krb_zone": krb,
        "summit_km": geo.haversine_m(SUMMIT_LAT, SUMMIT_LNG, lat, lng) / 1000.0,
        "source": "fixture",
        "source_id": cand_id,
        "license": "fixture",
        "snapshot_date": "",
    }


def make_context(n=40, seed=3):
    rng = np.random.default_rng(seed)
    rows = []
    for i in range(n):
        d_km = float(rng.uniform(4.0, 24.0))
        lat, lng = geo.destination(SUMMIT_LAT, SUMMIT_LNG, float(rng.uniform(150, 260)), d_km * 1000.0)
        kind = ["shelter", "assembly_point", "posko"][i % 3]
        facilities = ["water", "toilet"] if kind == "shelter" else []
        rows.append(
            make_candidate(
                "c%02d" % i,
                lat,
                lng,
                kind=kind,
                capacity=int(rng.choice([0, 0, 300, 120])),
                facilities=facilities,
                known=bool(facilities),
                krb=0 if d_km > 8 else 2,
                elev=float(700 - 20 * d_km),
            )
        )
    frame = pd.DataFrame(rows, columns=CANDIDATE_COLUMNS)
    krb3 = square_ring(SUMMIT_LAT - 0.04, SUMMIT_LNG, 0.03)
    return Context(
        bbox=REGION_BBOX,
        summit=(SUMMIT_LAT, SUMMIT_LNG),
        candidates=frame,
        krb_rings={1: [square_ring(SUMMIT_LAT - 0.05, SUMMIT_LNG, 0.1)], 2: [square_ring(SUMMIT_LAT - 0.05, SUMMIT_LNG, 0.06)], 3: [krb3]},
        dem=FlatDem(600.0, 4.0),
    )


def make_scenario(people=10, needs=(), mode="auto", heading=None, level="siaga", current=5.0, nxt=10.0, axis=165.0, ext=0.0, origin=None):
    if origin is None:
        origin = geo.destination(SUMMIT_LAT, SUMMIT_LNG, 200.0, 12000.0)
    return Scenario(
        scenario_id="fx-000001",
        seed=1,
        index=1,
        origin_lat=origin[0],
        origin_lng=origin[1],
        origin_elevation_m=500.0,
        origin_source="fixture",
        mode=mode,
        people=people,
        needs=tuple(needs),
        heading=heading,
        alert=hazard.AlertState(level, current, nxt, axis, ext),
        closures=(),
        candidate_ids=("a", "b"),
        candidate_mode="backend_like",
    )


def make_route(minutes=20.0, avoids=True, exposure_factor=1.0):
    return RouteEstimate(
        duration_min=minutes,
        distance_km=minutes / 2,
        avoids_hazards=avoids,
        detoured=False,
        blocked_by_closure=False,
        crosses_krb3=not avoids,
        origin_in_krb3=False,
        exposure_factor=exposure_factor,
        straight_km=minutes / 3,
        detour_source="prior",
    )
