"""Build the region pack bundled in the APK from backend/data/regions.

Usage: python tools/pack/bundle_pack.py [slug]
"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def main(slug):
    src = ROOT / "backend" / "data" / "regions" / slug

    def read(name):
        return json.loads((src / name).read_text(encoding="utf-8"))

    def features(name):
        return [{**f["properties"], "geometry": f["geometry"]} for f in read(name)["features"]]

    pack = {
        # Not the server's hash on purpose: the first sync always replaces this pack.
        "data_version": "bundled",
        "region": read("region.json"),
        "shelters": read("shelters.json"),
        "routes": features("routes.geojson"),
        "contacts": read("contacts.json"),
        "hazard_zones": features("hazard_zones.geojson"),
    }
    out = ROOT / "mobile" / "assets" / "pack" / f"{slug}.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(pack, ensure_ascii=False, separators=(",", ":")), encoding="utf-8", newline="\n")
    print(f"{out.relative_to(ROOT)}: {len(pack['shelters'])} shelters, {out.stat().st_size} bytes")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "magelang-sleman")
