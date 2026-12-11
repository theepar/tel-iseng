"""Shared test helpers (not collected by unittest discovery)."""

import os
import struct
import sys
import zlib

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def make_png(color=(200, 30, 30), size=2):
    """Return the bytes of a tiny valid RGB PNG."""
    def chunk(tag, data):
        body = tag + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

    row = b"\x00" + bytes(color) * size
    raw = row * size
    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw))
            + chunk(b"IEND", b""))


def write_tile(root, z, x, y, data):
    d = os.path.join(root, str(z), str(x))
    os.makedirs(d, exist_ok=True)
    path = os.path.join(d, "%d.png" % y)
    with open(path, "wb") as fh:
        fh.write(data)
    return path
