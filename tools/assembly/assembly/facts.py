import json

REQUIRED_IDS = ("e1", "e3", "e6", "z1", "z2", "z3", "r1", "r2", "f1")


def load_facts(path):
    with open(path, "r", encoding="utf-8") as handle:
        data = json.load(handle)
    index = {}

    def walk(node):
        if isinstance(node, dict):
            fid = node.get("id")
            if isinstance(fid, str) and ("source_url" in node):
                index[fid] = node
            for value in node.values():
                walk(value)
        elif isinstance(node, list):
            for value in node:
                walk(value)

    walk(data)
    return data, index


def cited_facts(index, ids):
    out = {}
    for fid in sorted(ids):
        node = index.get(fid)
        out[fid] = {
            "found": node is not None,
            "source_url": node.get("source_url") if node else None,
            "confidence": node.get("confidence") if node else None,
        }
    return out


def facts_cited_by_params(params):
    ids = set()
    for key, row in params.describe().items():
        basis = row["basis"]
        if basis.startswith("sourced:"):
            ids.update(basis[len("sourced:"):].split(","))
    return ids
