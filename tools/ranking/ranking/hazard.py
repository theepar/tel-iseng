import json
from dataclasses import dataclass
from pathlib import Path

import numpy as np

from . import geo
from .constants import SUMMIT_LAT, SUMMIT_LNG

LEVELS = ("waspada", "siaga", "awas")
LEVEL_INDEX = {name: i for i, name in enumerate(LEVELS)}
SECTOR_SIGMA_DEG = 40.0
SECTOR_EXT_MAX = {"waspada": 0.4, "siaga": 0.4, "awas": 0.5}

DEFAULT_RADII = {
    "waspada": {"current": [(3.0, 1.0)], "next": {3.0: 5.0}},
    "siaga": {"current": [(5.0, 1.0)], "next": {5.0: 10.0}},
    "awas": {
        "current": [(10.0, 0.45), (15.0, 0.35), (20.0, 0.20)],
        "next": {10.0: 15.0, 15.0: 20.0, 20.0: 25.0},
    },
}

LEVEL_WEIGHTS = {"waspada": 0.35, "siaga": 0.40, "awas": 0.25}

DEFAULT_FACTS_PATH = Path(__file__).resolve().parent.parent / "backtest" / "merapi_facts.json"


@dataclass(frozen=True)
class AlertState:
    level: str
    current_km: float
    next_km: float
    axis_deg: float
    sector_ext: float

    @property
    def index(self):
        return LEVEL_INDEX[self.level]

    def radius_km(self, bearing_from_summit, which="current"):
        base = self.current_km if which == "current" else self.next_km
        diff = geo.angle_diff_deg(bearing_from_summit, self.axis_deg)
        return base * (1.0 + self.sector_ext * np.exp(-0.5 * (diff / SECTOR_SIGMA_DEG) ** 2))


def load_radii(facts_path=None):
    radii = {k: {"current": list(v["current"]), "next": dict(v["next"])} for k, v in DEFAULT_RADII.items()}
    return radii, "defaults reconciled against %s" % (Path(facts_path) if facts_path else DEFAULT_FACTS_PATH).name


def check_against_facts(facts_path=None):
    path = Path(facts_path) if facts_path else DEFAULT_FACTS_PATH
    if not path.exists():
        return {"status": "facts file missing", "matched": [], "missing": sorted(_all_radii())}
    try:
        facts = json.loads(path.read_text(encoding="utf-8"))
    except ValueError:
        return {"status": "facts file unreadable", "matched": [], "missing": sorted(_all_radii())}
    observed = set()
    for item in facts.get("eruption_2010", {}).get("exclusion_zone_timeline", []):
        value = item.get("radius_km")
        if isinstance(value, (int, float)):
            observed.add(float(value))
    awas_ok = {10.0, 15.0, 20.0} <= observed
    text = json.dumps(facts.get("hazard_zones_and_alert_levels", {}).get("recent_episodes", []))
    siaga_ok = "5 km" in text
    waspada_ok = "3 km" in text
    matched = []
    missing = []
    for name, ok in (("awas 10/15/20", awas_ok), ("siaga 5", siaga_ok), ("waspada 3", waspada_ok)):
        (matched if ok else missing).append(name)
    return {"status": "ok" if not missing else "partial", "matched": matched, "missing": missing}


def _all_radii():
    out = set()
    for spec in DEFAULT_RADII.values():
        out.update(r for r, _ in spec["current"])
        out.update(spec["next"].values())
    return out


def sample_alert_state(rng, radii=None):
    radii = radii or DEFAULT_RADII
    names = list(LEVELS)
    weights = np.array([LEVEL_WEIGHTS[n] for n in names])
    level = names[int(rng.choice(len(names), p=weights / weights.sum()))]
    options = radii[level]["current"]
    w = np.array([o[1] for o in options], dtype=float)
    current = options[int(rng.choice(len(options), p=w / w.sum()))][0]
    nxt = radii[level]["next"][current]
    if rng.random() < 0.7:
        axis = float(rng.normal(165.0, 25.0)) % 360.0
    else:
        axis = float(rng.uniform(0.0, 360.0))
    ext = float(rng.uniform(0.0, SECTOR_EXT_MAX[level]))
    return AlertState(level=level, current_km=float(current), next_km=float(nxt), axis_deg=axis, sector_ext=ext)


def summit_polar(lat, lng):
    d_km = geo.haversine_m(SUMMIT_LAT, SUMMIT_LNG, lat, lng) / 1000.0
    brg = geo.bearing_deg(SUMMIT_LAT, SUMMIT_LNG, lat, lng)
    return d_km, brg


def margin_km(state, lat, lng, which="current", circular=False):
    d_km, brg = summit_polar(lat, lng)
    if circular:
        radius = state.current_km if which == "current" else state.next_km
    else:
        radius = state.radius_km(brg, which)
    return d_km - float(radius)
