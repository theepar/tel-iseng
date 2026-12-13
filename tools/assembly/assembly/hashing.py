import hashlib
import os


def sha256_file(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        while True:
            chunk = handle.read(1 << 20)
            if not chunk:
                break
            digest.update(chunk)
    return digest.hexdigest()


def describe_file(path):
    return {"name": os.path.basename(path), "bytes": os.path.getsize(path), "sha256": sha256_file(path)}
