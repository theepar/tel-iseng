import math

ZONE_EXCLUDED = "excluded"
ZONE_PEAK_SECTOR = "awas_peak_2010_sector"
ZONE_OUTSIDE = "outside_awas_2010_zone"


def bearing_deg(dx, dy):
    return math.degrees(math.atan2(dx, dy)) % 360.0


def in_sector(bearing, start, end):
    bearing = bearing % 360.0
    start = start % 360.0
    end = end % 360.0
    if start <= end:
        return start <= bearing < end
    return bearing >= start or bearing < end


def exclusion_radius_m(params, bearing):
    start, end = params["summit_exclusion_sector_deg"]
    base = params["summit_exclusion_m"]
    if in_sector(bearing, start, end):
        return max(base, params["summit_exclusion_sector_m"])
    return base


def peak_radius_m(params, bearing):
    start, end = params["summit_peak_sector_deg"]
    hard = exclusion_radius_m(params, bearing)
    if in_sector(bearing, start, end):
        return max(hard, params["summit_peak_m"])
    return hard


def hazard_zone(params, distance, bearing):
    if distance < exclusion_radius_m(params, bearing):
        return ZONE_EXCLUDED
    if distance < peak_radius_m(params, bearing):
        return ZONE_PEAK_SECTOR
    return ZONE_OUTSIDE


def margin_m(params, distance, bearing):
    return max(0.0, distance - exclusion_radius_m(params, bearing))
