import ast
import io
import os
import tokenize
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PACKAGE = os.path.join(ROOT, "assembly")
TESTS = os.path.join(ROOT, "tests")
ALLOWED_REFERENCE_FILES = {"evaluate.py"}
ALLOWED_DB_TABLE_FILES = {"terrain.py"}


def python_files(*dirs):
    for d in dirs:
        for name in sorted(os.listdir(d)):
            if name.endswith(".py"):
                yield os.path.join(d, name)


class HygieneTests(unittest.TestCase):
    def test_no_comments_in_code(self):
        for path in python_files(PACKAGE, TESTS):
            with open(path, "rb") as handle:
                data = handle.read()
            for tok in tokenize.tokenize(io.BytesIO(data).readline):
                self.assertNotEqual(tok.type, tokenize.COMMENT, "%s:%d" % (path, tok.start[0]))

    def test_no_docstrings(self):
        for path in python_files(PACKAGE, TESTS):
            with open(path, "r", encoding="utf-8") as handle:
                tree = ast.parse(handle.read())
            for node in ast.walk(tree):
                if isinstance(node, (ast.Module, ast.FunctionDef, ast.ClassDef, ast.AsyncFunctionDef)):
                    self.assertIsNone(ast.get_docstring(node), "%s %s" % (path, getattr(node, "name", "module")))

    def test_stdlib_only(self):
        stdlib = set(__import__("sys").stdlib_module_names)
        local = {"assembly", "tests", "dataset"}
        for path in python_files(PACKAGE, TESTS):
            with open(path, "r", encoding="utf-8") as handle:
                tree = ast.parse(handle.read())
            for node in ast.walk(tree):
                if isinstance(node, ast.Import):
                    names = [a.name.split(".")[0] for a in node.names]
                elif isinstance(node, ast.ImportFrom) and node.level == 0 and node.module:
                    names = [node.module.split(".")[0]]
                else:
                    continue
                for n in names:
                    self.assertTrue(n in stdlib or n in local, "%s imports %s" % (path, n))

    def test_reference_data_only_touched_by_evaluate(self):
        for path in python_files(PACKAGE):
            name = os.path.basename(path)
            with open(path, "r", encoding="utf-8") as handle:
                text = handle.read()
            if name not in ALLOWED_REFERENCE_FILES:
                self.assertNotIn("'sleman'", text, name)
                self.assertNotIn("titik_kumpul'", text, name)
                if name != "osmdb.py":
                    self.assertNotIn("FROM places", text, name)
            if name not in ALLOWED_DB_TABLE_FILES | ALLOWED_REFERENCE_FILES | {"osmdb.py"}:
                self.assertNotIn("raw_fetch", text, name)

    def test_collector_places_table_is_read_only_for_osm_source(self):
        with open(os.path.join(PACKAGE, "osmdb.py"), "r", encoding="utf-8") as handle:
            text = handle.read()
        self.assertIn("source = 'osm'", text)

    def test_no_network_modules(self):
        banned = ("urllib", "http.client", "socket", "requests", "ftplib", "smtplib")
        for path in python_files(PACKAGE):
            with open(path, "r", encoding="utf-8") as handle:
                text = handle.read()
            for word in banned:
                self.assertNotIn("import " + word, text, path)
                self.assertNotIn("from " + word, text, path)


if __name__ == "__main__":
    unittest.main()
