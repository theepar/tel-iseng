import gzip
import json
import sys

AREA = (94.5, -11.5, 141.5, 6.5)


def kind_of(props):
    if props.get("emergency") == "assembly_point":
        return "assembly_point"
    if props.get("amenity") in ("townhall", "community_centre", "school"):
        return props["amenity"]
    if props.get("leisure") in ("pitch", "park", "stadium"):
        return props["leisure"]
    return None


def positions(value):
    if value and isinstance(value[0], (int, float)):
        yield value
        return
    for part in value:
        yield from positions(part)


def centre(geometry):
    points = list(positions(geometry["coordinates"]))
    lngs = [p[0] for p in points]
    lats = [p[1] for p in points]
    return (min(lats) + max(lats)) / 2, (min(lngs) + max(lngs)) / 2


def convert(lines):
    rows = {}
    for line in lines:
        line = line.strip("\x1e\n ")
        if not line:
            continue
        feature = json.loads(line)
        props = feature.get("properties") or {}
        kind = kind_of(props)
        name = " ".join((props.get("name") or "").split())[:100]
        if kind is None or (not name and kind != "assembly_point"):
            continue
        lat, lng = centre(feature["geometry"])
        if not (AREA[1] <= lat <= AREA[3] and AREA[0] <= lng <= AREA[2]):
            continue
        key = (name.lower(), round(lat, 3), round(lng, 3))
        rows[key] = [round(lat, 6), round(lng, 6), kind, name, str(feature.get("id", ""))]
    return sorted(rows.values(), key=lambda row: (row[0], row[1], row[3]))


def main(source, target):
    with open(source, encoding="utf-8") as handle:
        rows = convert(handle)
    document = {
        "source": "(c) OpenStreetMap contributors, ODbL 1.0, https://www.openstreetmap.org/copyright",
        "points": rows,
    }
    payload = json.dumps(document, ensure_ascii=False, separators=(",", ":")).encode()
    with open(target, "wb") as handle:
        handle.write(gzip.compress(payload, 9, mtime=0))
    print(len(rows), "points")


if __name__ == "__main__":
    main(*sys.argv[1:3])
