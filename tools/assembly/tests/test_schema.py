import json
import os
import re
import shutil
import tempfile
import unittest

from assembly import config, outputs, pipeline

from . import world

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
REGION_GO = os.path.join(REPO, "backend", "internal", "region", "region.go")
MODELS_GO = os.path.join(REPO, "backend", "internal", "region", "models.go")

LOADER_FIELDS = {"id", "name", "type", "lat", "lng", "capacity", "facilities", "address", "contact_phone", "active", "source", "description", "needs", "updated_at"}
LOADER_TYPES = ("assembly_point", "shelter", "posko", "health")
LOADER_FACILITIES = ("water", "toilet", "medical", "power", "kitchen", "accessible")


def validate_like_loader(entries, bbox):
    seen = set()
    for i, s in enumerate(entries):
        unknown = set(s) - LOADER_FIELDS
        if unknown:
            raise AssertionError("entry %d has unknown fields %s" % (i, sorted(unknown)))
        for key, kind in (("id", str), ("name", str), ("type", str), ("address", str), ("contact_phone", str), ("source", str), ("description", str)):
            if key in s and not isinstance(s[key], kind):
                raise AssertionError("entry %d field %s has wrong type" % (i, key))
        for key in ("lat", "lng"):
            if not isinstance(s[key], (int, float)) or isinstance(s[key], bool):
                raise AssertionError("entry %d field %s has wrong type" % (i, key))
        if not isinstance(s["capacity"], int) or isinstance(s["capacity"], bool):
            raise AssertionError("entry %d capacity must be an integer" % i)
        if not isinstance(s["active"], bool):
            raise AssertionError("entry %d active must be a bool" % i)
        if not isinstance(s["facilities"], list):
            raise AssertionError("entry %d facilities must be a list" % i)
        if not s["id"] or s["id"] in seen:
            raise AssertionError("missing or duplicate id %r" % s["id"])
        if not s["name"].strip():
            raise AssertionError("name is required")
        if s["type"] not in LOADER_TYPES:
            raise AssertionError("bad type %r" % s["type"])
        if not (bbox[0] <= s["lng"] <= bbox[2] and bbox[1] <= s["lat"] <= bbox[3]):
            raise AssertionError("location outside region bbox")
        if s["capacity"] < 0:
            raise AssertionError("capacity must be >= 0")
        for f in s["facilities"]:
            if f not in LOADER_FACILITIES:
                raise AssertionError("bad facility %r" % f)
        seen.add(s["id"])


class PackSchemaTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.mkdtemp(prefix="assembly_schema_")
        cls.paths = world.build_world(cls.tmp)
        cls.result = pipeline.run_pipeline(cls.paths, {"min_spacing_m": 700.0, "min_new_buildings": 0}, verbose=False)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def test_pack_passes_loader_rules(self):
        with open(os.path.join(self.paths["out"], "titik_kumpul_pack.json"), "r", encoding="utf-8") as handle:
            pack = json.load(handle)
        self.assertTrue(pack)
        validate_like_loader(pack, config.BBOX)
        self.assertTrue(all(e["type"] == "assembly_point" for e in pack))
        self.assertTrue(all(e["active"] is True for e in pack))

    def test_pack_is_a_bare_array_with_only_loader_fields(self):
        pack = self.result["pack"]
        self.assertIsInstance(pack, list)
        self.assertEqual(set(outputs.PACK_FIELDS) - LOADER_FIELDS, set())
        for entry in pack:
            self.assertEqual(set(entry), set(outputs.PACK_FIELDS))

    def test_facilities_only_from_allowed_list(self):
        for entry in self.result["pack"]:
            self.assertTrue(set(entry["facilities"]) <= set(LOADER_FACILITIES))

    def test_validator_catches_bad_entries(self):
        good = dict(self.result["pack"][0])
        for mutate in (
            lambda e: e.update(extra="x"),
            lambda e: e.update(type="barak"),
            lambda e: e.update(capacity=-1),
            lambda e: e.update(capacity=1.5),
            lambda e: e.update(facilities=["wifi"]),
            lambda e: e.update(lat=10.0),
            lambda e: e.update(name="  "),
        ):
            bad = dict(good)
            mutate(bad)
            with self.assertRaises(AssertionError):
                validate_like_loader([bad], config.BBOX)
        with self.assertRaises(AssertionError):
            validate_like_loader([good, dict(good)], config.BBOX)

    def test_geojson_structure(self):
        with open(os.path.join(self.paths["out"], "titik_kumpul.geojson"), "r", encoding="utf-8") as handle:
            gj = json.load(handle)
        self.assertEqual(gj["type"], "FeatureCollection")
        required = {"id", "osm_id", "name", "kind", "score", "reasons", "warnings", "features", "capacity", "capacity_source", "capacity_verified", "verified", "provenance", "licence", "attribution"}
        for f in gj["features"]:
            self.assertEqual(f["geometry"]["type"], "Point")
            lng, lat = f["geometry"]["coordinates"]
            self.assertTrue(config.BBOX[0] <= lng <= config.BBOX[2] and config.BBOX[1] <= lat <= config.BBOX[3])
            self.assertTrue(required <= set(f["properties"]))
            self.assertTrue(0.0 <= f["properties"]["score"] <= 1.0)
            self.assertEqual(f["properties"]["provenance"]["osm_id"], f["properties"]["osm_id"])

    def test_ids_match_between_geojson_and_pack(self):
        gj_ids = sorted(f["properties"]["id"] for f in self.result["geojson"]["features"])
        self.assertEqual(gj_ids, sorted(e["id"] for e in self.result["pack"]))


@unittest.skipUnless(os.path.isfile(REGION_GO) and os.path.isfile(MODELS_GO), "backend sources not present")
class LoaderDriftTests(unittest.TestCase):
    def test_constants_match_backend_loader(self):
        with open(REGION_GO, "r", encoding="utf-8") as handle:
            source = handle.read()
        types = re.search(r"shelterTypes\s*=\s*\[\]string\{([^}]*)\}", source).group(1)
        facilities = re.search(r"facilities\s*=\s*\[\]string\{([^}]*)\}", source).group(1)
        self.assertEqual(tuple(re.findall(r'"([^"]+)"', types)), LOADER_TYPES)
        self.assertEqual(tuple(re.findall(r'"([^"]+)"', facilities)), LOADER_FACILITIES)

    def test_fields_match_backend_struct(self):
        with open(MODELS_GO, "r", encoding="utf-8") as handle:
            source = handle.read()
        block = re.search(r"type Shelter struct \{(.*?)\n\}", source, re.S).group(1)
        tags = set(re.findall(r'json:"([a-z_]+)', block))
        self.assertEqual(tags, LOADER_FIELDS)


if __name__ == "__main__":
    unittest.main()
