import os
import sqlite3
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_mbtiles  # noqa: E402
import tile_math  # noqa: E402
from support import make_png, write_tile  # noqa: E402


class BuildMBTilesTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.tiles = os.path.join(self.tmp.name, "tiles")
        self.out = os.path.join(self.tmp.name, "out", "t.mbtiles")
        self.bbox = [110.30, -7.60, 110.40, -7.50]
        # Synthetic tiles for every tile covering bbox at z10..z12, each with unique bytes.
        self.expected = {}
        for z, x, y in tile_math.iter_tiles(self.bbox, 10, 12):
            data = make_png(color=(x % 256, y % 256, z), size=2)
            write_tile(self.tiles, z, x, y, data)
            self.expected[(z, x, y)] = data

    def _read(self):
        conn = sqlite3.connect(self.out)
        self.addCleanup(conn.close)
        return conn

    def test_build_and_read_back_with_tms_flip(self):
        meta, count = build_mbtiles.build_mbtiles(self.tiles, self.out, "Test", bounds=self.bbox)
        self.assertEqual(count, len(self.expected))
        conn = self._read()
        for (z, x, y), data in self.expected.items():
            row = (1 << z) - 1 - y
            got = conn.execute(
                "SELECT tile_data FROM tiles WHERE zoom_level=? AND tile_column=? AND tile_row=?",
                (z, x, row)).fetchone()
            self.assertIsNotNone(got, (z, x, y))
            self.assertEqual(bytes(got[0]), data)
            # And the XYZ row must NOT be stored under the unflipped row (unless symmetric).
            if row != y:
                other = conn.execute(
                    "SELECT tile_data FROM tiles WHERE zoom_level=? AND tile_column=? AND tile_row=?",
                    (z, x, y)).fetchone()
                if other is not None:
                    self.assertNotEqual(bytes(other[0]), data)
        self.assertEqual(conn.execute("SELECT COUNT(*) FROM tiles").fetchone()[0], len(self.expected))

    def test_flip_helpers(self):
        self.assertEqual(build_mbtiles.xyz_to_tms_row(0, 0), 0)
        self.assertEqual(build_mbtiles.xyz_to_tms_row(1, 0), 1)
        self.assertEqual(build_mbtiles.xyz_to_tms_row(10, 5), 1018)
        self.assertEqual(build_mbtiles.tms_row_to_xyz(10, 1018), 5)

    def test_metadata(self):
        build_mbtiles.build_mbtiles(self.tiles, self.out, "My Region", bounds=self.bbox,
                                    description="desc", version="3")
        meta = dict(self._read().execute("SELECT name, value FROM metadata").fetchall())
        self.assertEqual(meta["name"], "My Region")
        self.assertEqual(meta["format"], "png")
        self.assertEqual(meta["type"], "baselayer")
        self.assertEqual(meta["version"], "3")
        self.assertEqual(meta["minzoom"], "10")
        self.assertEqual(meta["maxzoom"], "12")
        self.assertEqual(meta["attribution"], "© OpenStreetMap contributors")
        self.assertEqual(meta["description"], "desc")
        self.assertEqual([float(v) for v in meta["bounds"].split(",")], self.bbox)
        lng, lat, zoom = meta["center"].split(",")
        self.assertAlmostEqual(float(lng), 110.35)
        self.assertAlmostEqual(float(lat), -7.55)
        self.assertEqual(int(zoom), 12)

    def test_schema_and_unique_index(self):
        build_mbtiles.build_mbtiles(self.tiles, self.out, "T", bounds=self.bbox)
        conn = self._read()
        idx = [r for r in conn.execute("PRAGMA index_list(tiles)") if r[2] == 1]
        self.assertEqual(len(idx), 1)
        self.assertEqual([r[2] for r in conn.execute("PRAGMA index_info(%s)" % idx[0][1])],
                         ["zoom_level", "tile_column", "tile_row"])
        with self.assertRaises(sqlite3.IntegrityError):
            conn.execute("INSERT INTO tiles VALUES (10, %d, %d, x'00')" % (
                next(iter(self.expected))[1], (1 << 10) - 1 - next(iter(self.expected))[2]))

    def test_bounds_derived_when_omitted(self):
        meta, _ = build_mbtiles.build_mbtiles(self.tiles, self.out, "T")
        b = [float(v) for v in meta["bounds"].split(",")]
        self.assertLessEqual(b[0], self.bbox[0])
        self.assertGreaterEqual(b[2], self.bbox[2])
        self.assertLessEqual(b[1], self.bbox[1])
        self.assertGreaterEqual(b[3], self.bbox[3])

    def test_verify_ok(self):
        build_mbtiles.build_mbtiles(self.tiles, self.out, "T", bounds=self.bbox)
        rep = build_mbtiles.verify_mbtiles(self.out)
        self.assertTrue(rep.ok, rep.errors)
        self.assertEqual(rep.warnings, [])
        self.assertEqual(rep.info["tiles"], len(self.expected))

    def test_verify_detects_missing_tile_and_bad_png(self):
        build_mbtiles.build_mbtiles(self.tiles, self.out, "T", bounds=self.bbox)
        conn = sqlite3.connect(self.out)
        conn.execute("DELETE FROM tiles WHERE rowid = (SELECT MIN(rowid) FROM tiles WHERE zoom_level=12)")
        conn.commit()
        conn.close()
        rep = build_mbtiles.verify_mbtiles(self.out)
        self.assertTrue(rep.ok)
        self.assertTrue(any("incomplete coverage" in w for w in rep.warnings))

        conn = sqlite3.connect(self.out)
        conn.execute("UPDATE tiles SET tile_data = x'0102030405060708090a' WHERE rowid = (SELECT MIN(rowid) FROM tiles)")
        conn.commit()
        conn.close()
        rep = build_mbtiles.verify_mbtiles(self.out)
        self.assertFalse(rep.ok)
        self.assertTrue(any("not PNG" in e for e in rep.errors))

    def test_verify_detects_unflipped_rows_and_missing_metadata(self):
        build_mbtiles.build_mbtiles(self.tiles, self.out, "T", bounds=self.bbox)
        conn = sqlite3.connect(self.out)
        conn.execute("UPDATE tiles SET tile_row = tile_row + 100000 WHERE zoom_level = 10")
        conn.execute("DELETE FROM metadata WHERE name = 'attribution'")
        conn.commit()
        conn.close()
        rep = build_mbtiles.verify_mbtiles(self.out)
        self.assertFalse(rep.ok)
        self.assertTrue(any("out-of-range" in e for e in rep.errors))
        self.assertTrue(any("missing metadata: attribution" in e for e in rep.errors))

    def test_verify_missing_file_and_garbage(self):
        self.assertFalse(build_mbtiles.verify_mbtiles(os.path.join(self.tmp.name, "nope.mbtiles")).ok)
        junk = os.path.join(self.tmp.name, "junk.mbtiles")
        with open(junk, "wb") as fh:
            fh.write(b"this is not sqlite" * 100)
        self.assertFalse(build_mbtiles.verify_mbtiles(junk).ok)

    def test_refuses_non_png_and_overwrite(self):
        write_tile(self.tiles, 10, 0, 0, b"not a png")
        with self.assertRaises(build_mbtiles.MBTilesError):
            build_mbtiles.build_mbtiles(self.tiles, self.out, "T", bounds=self.bbox)
        self.assertFalse(os.path.exists(self.out))
        self.assertFalse(os.path.exists(self.out + ".part"))
        os.remove(os.path.join(self.tiles, "10", "0", "0.png"))
        build_mbtiles.build_mbtiles(self.tiles, self.out, "T", bounds=self.bbox)
        with self.assertRaises(build_mbtiles.MBTilesError):
            build_mbtiles.build_mbtiles(self.tiles, self.out, "T", bounds=self.bbox)
        build_mbtiles.build_mbtiles(self.tiles, self.out, "T", bounds=self.bbox, overwrite=True)

    def test_empty_dir_and_out_of_range(self):
        empty = os.path.join(self.tmp.name, "empty")
        os.makedirs(empty)
        with self.assertRaises(build_mbtiles.MBTilesError):
            build_mbtiles.build_mbtiles(empty, self.out, "T")
        bad = os.path.join(self.tmp.name, "bad")
        write_tile(bad, 1, 5, 0, make_png())  # x=5 invalid at z1
        with self.assertRaises(build_mbtiles.MBTilesError):
            build_mbtiles.build_mbtiles(bad, self.out, "T")

    def test_cli_build_and_verify(self):
        rc = build_mbtiles.main([self.tiles, "-o", self.out, "--name", "CLI", "--bbox",
                                 *[str(v) for v in self.bbox], "--verify"])
        self.assertEqual(rc, 0)
        self.assertEqual(build_mbtiles.main(["-o", self.out, "--verify"]), 0)
        self.assertEqual(build_mbtiles.main(["-o", os.path.join(self.tmp.name, "x.mbtiles"), "--verify"]), 1)


if __name__ == "__main__":
    unittest.main()
