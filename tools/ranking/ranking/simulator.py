import math
from dataclasses import dataclass, field

import numpy as np

from . import geo, hazard
from .constants import CRITICAL_NEEDS, FACILITY_VOCAB, SUMMIT_LAT, SUMMIT_LNG

SOURCED = "sourced"
SOURCED_UNVERIFIED = "sourced_unverified"
ASSUMPTION = "assumption"


@dataclass(frozen=True)
class Coefficient:
    value: object
    basis: str
    note: str


COEFFICIENTS = {
    "harm_unit": Coefficient(
        100.0,
        ASSUMPTION,
        "Harm is expected fatality-equivalents per 100 people. Utility is the negative of harm. The unit is a modelling choice.",
    ),
    "boundary_softness_now_km": Coefficient(
        0.4, ASSUMPTION, "Logistic width of the current exclusion boundary. Official radii are rounded and the real boundary follows valleys."
    ),
    "boundary_softness_next_km": Coefficient(
        0.8, ASSUMPTION, "Wider logistic width for the next-level boundary because its extent is less certain."
    ),
    "krb_radius_boost": Coefficient(
        {0: 0.0, 1: 0.03, 2: 0.08, 3: 0.15},
        ASSUMPTION,
        "Effective exclusion radius grows by this fraction inside KRB I, II, III. The KRB polygons are the official envelope of past flow reach, so a shelter inside one is more likely to be hit than a pure circle says. Magnitudes are guesses.",
    ),
    "valley_radius_boost": Coefficient(
        0.10,
        ASSUMPTION,
        "Extra radius fraction for low, flat ground 3 to 20 km from the summit, a lahar and valley-floor proxy built from SRTM slope and elevation. No river layer exists in the dataset.",
    ),
    "valley_slope_deg": Coefficient(2.5, ASSUMPTION, "Slope below which ground counts as flat valley floor for the lahar proxy."),
    "valley_elevation_m": Coefficient(900.0, ASSUMPTION, "Elevation below which flat ground counts as lahar-prone lowland."),
    "stay_horizon_h": Coefficient(24.0, ASSUMPTION, "Hours the group stays at the shelter that the escalation risk is integrated over."),
    "escalation_rate_per_h": Coefficient(
        {"waspada": 0.002, "siaga": 0.010, "awas": 0.030},
        ASSUMPTION,
        "Hourly rate that the alert escalates to the next exclusion radius. Roughly 5, 21 and 51 percent per day. Not fitted to any Merapi record.",
    ),
    "acute_multiplier": Coefficient(
        4.0, ASSUMPTION, "Escalation is clustered in time, so the rate during a short trip is this many times the daily average."
    ),
    "hit_prob_inside_current": Coefficient(
        {"waspada": 0.03, "siaga": 0.15, "awas": 0.45},
        ASSUMPTION,
        "Probability that a person who stays inside the active exclusion zone is hit by a flow or lahar during the stay.",
    ),
    "hit_prob_inside_next": Coefficient(
        0.30, ASSUMPTION, "Same probability for a shelter inside the next-level zone once the alert has escalated."
    ),
    "slope_hit_scale": Coefficient(
        (0.7, 0.6, 15.0),
        ASSUMPTION,
        "Hit probability is scaled by 0.7 + 0.6 * min(1, slope_deg / 15): steep ground funnels pyroclastic flows. Tuple is base, gain, slope at saturation.",
    ),
    "background_harm": Coefficient(
        {"waspada": 0.0005, "siaga": 0.0015, "awas": 0.004},
        ASSUMPTION,
        "Residual ashfall and indirect hazard probability at the summit, decaying as exp(-d / 8 km). Keeps harm smooth in distance.",
    ),
    "background_decay_km": Coefficient(8.0, ASSUMPTION, "Decay length of the residual hazard."),
    "inside_event_rate_per_h": Coefficient(
        {"waspada": 0.05, "siaga": 0.20, "awas": 0.60},
        ASSUMPTION,
        "Events per hour that reach a point inside the active zone. Used for travelling through the zone.",
    ),
    "route_lethality": Coefficient(
        {"auto": 0.50, "pedestrian": 0.65},
        ASSUMPTION,
        "Probability that being caught on the road by a flow is fatal. Higher on foot because there is no cover.",
    ),
    "detour_exposure_factor": Coefficient(
        0.35, ASSUMPTION, "Share of the straight-line exposure that remains when the route detours around KRB III or a closure."
    ),
    "floor_area_per_person_m2": Coefficient(
        3.5,
        SOURCED_UNVERIFIED,
        "Sphere Handbook minimum covered floor area of 3.5 square metres per person (merapi_facts.json f1, medium confidence). Seen only through search summaries, the primary document was not read. The recorded capacity is read as persons at this standard.",
    ),
    "capacity_log_sigma_known": Coefficient(
        0.35, ASSUMPTION, "Spread between a recorded capacity and the true usable capacity. The recorded values are unverified and 11 of 12 equal 300."
    ),
    "capacity_log_sigma_default": Coefficient(0.5, ASSUMPTION, "Same spread for a recorded value of exactly 300, probably a default."),
    "floor_area_prior_m2": Coefficient(
        {"shelter": (700.0, 0.7), "assembly_point": (1500.0, 0.8), "posko": (200.0, 0.5)},
        ASSUMPTION,
        "Median floor or ground area and log sigma used when capacity is unknown, which is 40 of 52 barak and all 180 assembly points. Divided by the Sphere standard to get persons.",
    ),
    "occupancy_beta": Coefficient(
        {"shelter": (2.0, 5.0), "assembly_point": (2.0, 6.0), "posko": (2.0, 3.0)},
        ASSUMPTION,
        "Beta prior on the share of capacity already taken by other evacuees.",
    ),
    "occupancy_load_factor": Coefficient(
        {"waspada": 0.5, "siaga": 1.2, "awas": 2.2},
        ASSUMPTION,
        "The Beta occupancy draw is multiplied by this factor per alert level, capped at 1.5 of capacity. At Awas many shelters are already full, as in the 2010 Merapi evacuation where shelters were overcrowded. The factors are guesses.",
    ),
    "occupancy_cap": Coefficient(
        1.5,
        ASSUMPTION,
        "Largest occupancy share of capacity the simulator allows. merapi_facts.json u4 calls 1.0 to 1.5 a defensible range, while one 2010 barrack reached about 4 times its ideal capacity (h3, low confidence), so the cap is conservative.",
    ),
    "crowding_full_harm": Coefficient(
        0.06, ASSUMPTION, "Health harm per person when space per person falls to zero, scaled by the floor-space shortage."
    ),
    "overflow_harm": Coefficient(
        0.03, ASSUMPTION, "Harm per person who finds no place at all and must move on, scaled by the overflow share of the group."
    ),
    "need_harm": Coefficient(
        {"accessible": 0.06, "medical": 0.10, "water": 0.004, "toilet": 0.004, "kitchen": 0.004, "power": 0.004},
        ASSUMPTION,
        "Harm to the member who has the need when the shelter lacks the facility. Accessible and medical are critical. Each need is assumed to concern one member, so the harm is divided by group size.",
    ),
    "comfort_per_facility": Coefficient(
        0.05, ASSUMPTION, "Small bonus per true water, toilet, power or kitchen facility, in harm units."
    ),
    "posko_bonus": Coefficient(0.25, ASSUMPTION, "Bonus for staffed coordination and aid at a posko, in harm units."),
    "assembly_open_air_penalty": Coefficient(0.15, ASSUMPTION, "Penalty for an open-air assembly point without a roof."),
    "delay_cost_per_min": Coefficient(
        {"auto": 0.015, "pedestrian": 0.03}, ASSUMPTION, "Fatigue and lost-time cost per minute of travel, in harm units."
    ),
    "pedestrian_accessible_slowdown": Coefficient(
        0.5, ASSUMPTION, "Extra travel time share when a pedestrian group has an accessible need."
    ),
    "pedestrian_group_slowdown": Coefficient(
        (0.004, 0.20, 10), ASSUMPTION, "Slowdown per person above 10, capped at 0.20, for pedestrian groups."
    ),
    "turnaround_delay_min": Coefficient(
        4.0, ASSUMPTION, "Minutes lost when the shelter is behind the heading, scaled between 90 and 180 degrees."
    ),
    "travel_time_log_sigma": Coefficient(0.18, ASSUMPTION, "Seeded log-normal noise on realised travel time, unmodelled traffic."),
    "hazard_log_sigma": Coefficient(0.35, ASSUMPTION, "Seeded log-normal noise on shelter and route hazard, model uncertainty."),
    "utility_noise_sigma": Coefficient(0.2, ASSUMPTION, "Seeded additive Gaussian noise on utility, unmodelled factors."),
    "latent_facility_prior": Coefficient(
        {
            "shelter": {"kitchen": 0.25, "accessible": 0.35, "medical": 0.05},
            "assembly_point": {"water": 0.25, "toilet": 0.20, "power": 0.15, "kitchen": 0.03, "accessible": 0.40, "medical": 0.02},
            "posko": {"water": 0.80, "toilet": 0.70, "power": 0.90, "kitchen": 0.40, "accessible": 0.50, "medical": 0.35},
        },
        ASSUMPTION,
        "Probability that a facility the source does not record is actually present. Facilities the source records are taken as true.",
    ),
    "alert_radii_km": Coefficient(
        {"waspada": 3, "siaga": 5, "awas": (10, 15, 20)},
        SOURCED,
        "Current exclusion radius per alert level. Awas 10, 15 and 20 km are the 2010 radii (merapi_facts.json z1 to z3, high confidence). Siaga 5 km is the 2020 and 2023 BPPTKG distance (e1, e3, high). Waspada 3 km comes from a search summary (e1, medium). The next-level step (Waspada to 5, Siaga to 10, Awas to 15, 20, 25) follows the 2010 escalation order, except that 25 km after 20 km is an assumption.",
    ),
    "sector_extension_max": Coefficient(
        {"waspada": 0.4, "siaga": 0.4, "awas": 0.5},
        ASSUMPTION,
        "Largest fractional radius extension along the drainage axis, drawn uniformly. The 40 percent for Waspada and Siaga is read from BPPTKG August 2023 sectors (Boyong 5 km, Bedog Krasak Bebeng 7 km against a 5 km radius, e3). The 2010 Gendol runout beyond the circle (u1, unverified) motivates 50 percent at Awas. The sector is a Gaussian of 40 degrees, a simplification of real valley paths.",
    ),
    "alert_level_weights": Coefficient(
        {"waspada": 0.35, "siaga": 0.40, "awas": 0.25},
        ASSUMPTION,
        "Sampling share of each alert level in generated scenarios. Chosen for training coverage, not frequency. Merapi has had no Awas since 2010 (e5).",
    ),
    "travel_speeds": Coefficient(
        {"auto_kmh": 30.0, "pedestrian_cap_kmh": 5.0},
        SOURCED_UNVERIFIED,
        "Vehicle speed 30 km/h follows a Merapi agent-based study (merapi_facts.json s2, medium). Pedestrian speed uses the Tobler hiking function capped at 5 km/h and a 0.9 factor. The Tobler function is published, but its transfer to evacuation on volcanic slopes is untested (s1).",
    ),
}


def coef(name):
    return COEFFICIENTS[name].value


def coefficient_table():
    return [(k, v.basis, v.value, v.note) for k, v in COEFFICIENTS.items()]


@dataclass
class Latent:
    capacity_true: float
    facilities_true: frozenset


class World:
    def __init__(self, ctx, seed=0):
        self.seed = int(seed)
        self.ctx = ctx
        self._latents = {}
        self._index = {cid: i for i, cid in enumerate(ctx.candidates["cand_id"].tolist())}

    def latent(self, cand):
        cand_id = cand["cand_id"]
        if cand_id not in self._latents:
            pos = self._index.get(cand_id)
            if pos is None:
                pos = abs(hash(cand_id)) % 1000003
            rng = np.random.default_rng([self.seed, 900, pos])
            self._latents[cand_id] = draw_latent(cand, rng)
        return self._latents[cand_id]


def draw_latent(cand, rng):
    kind = cand["type"]
    std = coef("floor_area_per_person_m2")
    recorded = int(cand["capacity"])
    if recorded > 0:
        sigma = coef("capacity_log_sigma_default") if recorded == 300 else coef("capacity_log_sigma_known")
        capacity = recorded * math.exp(rng.normal(0.0, sigma))
    else:
        median_area, sigma = coef("floor_area_prior_m2")[kind]
        capacity = median_area * math.exp(rng.normal(0.0, sigma)) / std
    capacity = max(capacity, 10.0)
    prior = coef("latent_facility_prior")[kind]
    recorded_facilities = set(cand["facilities"])
    present = set()
    for name in FACILITY_VOCAB:
        if name in recorded_facilities:
            present.add(name)
            continue
        if cand["facilities_known"] and name in ("water", "toilet", "power"):
            continue
        if rng.random() < prior.get(name, 0.0):
            present.add(name)
    return Latent(capacity_true=float(capacity), facilities_true=frozenset(present))


def _sigmoid(x):
    return 1.0 / (1.0 + math.exp(-max(-60.0, min(60.0, x))))


def valley_proxy(d_km, elevation_m, slope_deg):
    if elevation_m is None or slope_deg is None or d_km < 3.0 or d_km > 20.0:
        return 0.0
    flat = min(1.0, max(0.0, (coef("valley_slope_deg") - slope_deg) / coef("valley_slope_deg")))
    low = min(1.0, max(0.0, (coef("valley_elevation_m") - elevation_m) / 600.0))
    return flat * low


def slope_scale(slope_deg):
    base, gain, sat = coef("slope_hit_scale")
    if slope_deg is None:
        return 1.0
    return base + gain * min(1.0, max(0.0, slope_deg) / sat)


def _num(v):
    if v is None:
        return None
    if isinstance(v, float) and math.isnan(v):
        return None
    return float(v)


def shelter_harm(alert, lat, lng, krb_zone, elevation_m, slope_deg):
    d_km, brg = hazard.summit_polar(lat, lng)
    elevation_m, slope_deg = _num(elevation_m), _num(slope_deg)
    boost = coef("krb_radius_boost")[int(krb_zone)] + coef("valley_radius_boost") * valley_proxy(d_km, elevation_m, slope_deg)
    mult = 1.0 + boost
    r_now = float(alert.radius_km(brg, "current")) * mult
    r_next = float(alert.radius_km(brg, "next")) * mult
    p_now = _sigmoid(-(d_km - r_now) / coef("boundary_softness_now_km"))
    p_next = _sigmoid(-(d_km - r_next) / coef("boundary_softness_next_km"))
    horizon = coef("stay_horizon_h")
    p_escalate = 1.0 - math.exp(-coef("escalation_rate_per_h")[alert.level] * horizon)
    scale = slope_scale(slope_deg)
    h_now = coef("hit_prob_inside_current")[alert.level] * scale
    h_next = coef("hit_prob_inside_next") * scale
    unit = coef("harm_unit")
    zone = unit * (p_now * h_now + (1.0 - p_now) * p_escalate * p_next * h_next)
    background = unit * coef("background_harm")[alert.level] * math.exp(-d_km / coef("background_decay_km"))
    return zone + background, {"p_now": p_now, "p_next": p_next, "d_km": d_km, "r_now": r_now, "r_next": r_next}


def route_exposure(alert, o_lat, o_lng, c_lat, c_lng, samples=40):
    t = np.linspace(0.0, 1.0, samples)
    lats = o_lat + (c_lat - o_lat) * t
    lngs = o_lng + (c_lng - o_lng) * t
    d_km = geo.haversine_m(SUMMIT_LAT, SUMMIT_LNG, lats, lngs) / 1000.0
    brg = geo.bearing_deg(SUMMIT_LAT, SUMMIT_LNG, lats, lngs)
    r_now = alert.radius_km(brg, "current")
    r_next = alert.radius_km(brg, "next")
    inside_now = d_km < r_now
    inside_next_only = (d_km < r_next) & ~inside_now
    return float(inside_now.mean()), float(inside_next_only.mean())


def route_harm(alert, mode, minutes, frac_now, frac_next, exposure_factor):
    hours = minutes / 60.0
    frac_now *= exposure_factor
    frac_next *= exposure_factor
    p_now = 1.0 - math.exp(-coef("inside_event_rate_per_h")[alert.level] * hours * frac_now)
    p_next = (1.0 - math.exp(-coef("escalation_rate_per_h")[alert.level] * coef("acute_multiplier") * hours)) * frac_next
    return coef("harm_unit") * coef("route_lethality")[mode] * (p_now + p_next)


def crowding_harm(people, capacity_true, occupancy):
    std = coef("floor_area_per_person_m2")
    area = capacity_true * std
    occupied = occupancy * capacity_true
    space = area / (occupied + people)
    shortage = min(1.0, max(0.0, 1.0 - space / std))
    available = max(0.0, capacity_true - occupied)
    overflow = min(1.0, max(0.0, (people - available) / people)) if people > 0 else 0.0
    unit = coef("harm_unit")
    return unit * (coef("crowding_full_harm") * shortage + coef("overflow_harm") * overflow), shortage, overflow


def needs_harm(needs, facilities_true, people):
    unit = coef("harm_unit")
    table = coef("need_harm")
    total = 0.0
    critical = 0.0
    for need in needs:
        if need in facilities_true:
            continue
        h = unit * table[need] / max(people, 1)
        total += h
        if need in CRITICAL_NEEDS:
            critical += h
    return total, critical


def comfort_bonus(kind, facilities_true):
    count = sum(1 for f in ("water", "toilet", "power", "kitchen") if f in facilities_true)
    bonus = coef("comfort_per_facility") * count
    if kind == "posko":
        bonus += coef("posko_bonus")
    if kind == "assembly_point":
        bonus -= coef("assembly_open_air_penalty")
    return bonus


def realised_minutes(sc, route, cand, rng):
    minutes = route.duration_min
    if sc.mode == "pedestrian":
        slow = 0.0
        if "accessible" in sc.needs:
            slow += coef("pedestrian_accessible_slowdown")
        per, cap, free = coef("pedestrian_group_slowdown")
        slow += min(cap, per * max(0, sc.people - free))
        minutes *= 1.0 + slow
    if sc.heading is not None:
        brg = geo.bearing_deg(sc.origin_lat, sc.origin_lng, float(cand["lat"]), float(cand["lng"]))
        diff = geo.angle_diff_deg(brg, sc.heading)
        minutes += coef("turnaround_delay_min") * min(1.0, max(0.0, (diff - 90.0) / 90.0))
    if rng is not None:
        minutes *= math.exp(rng.normal(0.0, coef("travel_time_log_sigma")))
    return minutes


@dataclass
class Outcome:
    cand_id: str
    utility: float
    utility_clean: float
    components: dict = field(default_factory=dict)
    rank: int = 0


def _harm_pass(sc, cand, route, latent, rng):
    alert = sc.alert
    minutes = realised_minutes(sc, route, cand, rng)
    lat, lng = float(cand["lat"]), float(cand["lng"])
    s_harm, s_info = shelter_harm(alert, lat, lng, cand["krb_zone"], cand["elevation_m"], cand["slope_deg"])
    frac_now, frac_next = route_exposure(alert, sc.origin_lat, sc.origin_lng, lat, lng)
    r_harm = route_harm(alert, sc.mode, minutes, frac_now, frac_next, route.exposure_factor)
    a, b = coef("occupancy_beta")[cand["type"]]
    if rng is not None:
        sigma = coef("hazard_log_sigma")
        s_harm *= math.exp(rng.normal(0.0, sigma))
        r_harm *= math.exp(rng.normal(0.0, sigma))
        occupancy = float(rng.beta(a, b))
    else:
        occupancy = a / (a + b)
    occupancy = min(coef("occupancy_cap"), occupancy * coef("occupancy_load_factor")[alert.level])
    crowd, shortage, overflow = crowding_harm(sc.people, latent.capacity_true, occupancy)
    need_total, need_critical = needs_harm(sc.needs, latent.facilities_true, sc.people)
    comfort = comfort_bonus(cand["type"], latent.facilities_true)
    delay = coef("delay_cost_per_min")[sc.mode] * minutes
    harm = s_harm + r_harm + crowd + need_total + delay - comfort
    components = {
        "shelter_hazard": s_harm,
        "route_hazard": r_harm,
        "crowding": crowd,
        "unmet_needs": need_total,
        "unmet_critical": need_critical,
        "delay": delay,
        "comfort": comfort,
        "p_in_current": s_info["p_now"],
        "p_in_next": s_info["p_next"],
        "minutes_realised": minutes,
        "occupancy": occupancy,
        "space_shortage": shortage,
        "overflow": overflow,
    }
    return harm, components


def simulate_candidate(sc, cand, route, latent, rng=None):
    clean_harm, clean_components = _harm_pass(sc, cand, route, latent, None)
    if rng is None:
        return Outcome(cand["cand_id"], -clean_harm, -clean_harm, clean_components)
    harm, components = _harm_pass(sc, cand, route, latent, rng)
    noise = float(rng.normal(0.0, coef("utility_noise_sigma")))
    return Outcome(cand["cand_id"], -harm + noise, -clean_harm, components)


def simulate_scenario(ctx, world, sc, routes, noise=True):
    from .scenarios import scenario_rng

    outcomes = []
    for i, cand_id in enumerate(sc.candidate_ids):
        cand = ctx.candidate(cand_id)
        rng = scenario_rng(sc.seed, sc.index, 500 + i) if noise else None
        outcomes.append(simulate_candidate(sc, cand, routes[cand_id], world.latent(cand), rng))
    order = sorted(range(len(outcomes)), key=lambda j: (-outcomes[j].utility, j))
    for rank, j in enumerate(order, start=1):
        outcomes[j].rank = rank
    return outcomes


def expected_scenario(ctx, world, sc, routes):
    return simulate_scenario(ctx, world, sc, routes, noise=False)
