import struct
import zlib


def varint(n):
    out = bytearray()
    while True:
        byte = n & 0x7F
        n >>= 7
        if n:
            out.append(byte | 0x80)
        else:
            out.append(byte)
            return bytes(out)


def zigzag(n):
    return (n << 1) ^ (n >> 63)


def field_varint(field, n):
    return varint((field << 3) | 0) + varint(n)


def field_bytes(field, data):
    return varint((field << 3) | 2) + varint(len(data)) + data


def packed(field, values, signed):
    body = b"".join(varint(zigzag(v) if signed else v) for v in values)
    return field_bytes(field, body)


def delta(values):
    out = []
    previous = 0
    for v in values:
        out.append(v - previous)
        previous = v
    return out


def blob(blob_type, payload):
    body = field_varint(2, len(payload)) + field_bytes(3, zlib.compress(payload))
    header = field_bytes(1, blob_type.encode("ascii")) + field_varint(3, len(body))
    return struct.pack(">I", len(header)) + header + body


def header_block(sorted_flag=True):
    payload = field_bytes(4, b"OsmSchema-V0.6") + field_bytes(4, b"DenseNodes")
    if sorted_flag:
        payload += field_bytes(5, b"Sort.Type_then_ID")
    return blob("OSMHeader", payload)


def data_block(nodes, ways):
    table = [b""]
    index = {b"": 0}

    def sid(text):
        raw = text.encode("utf-8")
        if raw not in index:
            index[raw] = len(table)
            table.append(raw)
        return index[raw]

    ids = []
    lats = []
    lons = []
    kv = []
    for node_id, lat, lon, tags in nodes:
        ids.append(node_id)
        lats.append(round(lat * 1e7))
        lons.append(round(lon * 1e7))
        for k, v in tags.items():
            kv.extend([sid(k), sid(v)])
        kv.append(0)
    groups = b""
    if nodes:
        dense = packed(1, delta(ids), True) + packed(8, delta(lats), True) + packed(9, delta(lons), True) + packed(10, kv, False)
        groups += field_bytes(2, field_bytes(2, dense))
    for way_id, refs, tags in ways:
        keys = [sid(k) for k in tags]
        vals = [sid(v) for v in tags.values()]
        way = field_varint(1, way_id) + packed(2, keys, False) + packed(3, vals, False) + packed(8, delta(refs), True)
        groups += field_bytes(2, field_bytes(3, way))
    string_table = b"".join(field_bytes(1, s) for s in table)
    block = field_bytes(1, string_table) + groups + field_varint(17, 100)
    return blob("OSMData", block)


def build_pbf(path, nodes, ways, sorted_flag=True):
    with open(path, "wb") as handle:
        handle.write(header_block(sorted_flag))
        handle.write(data_block(nodes, []))
        handle.write(data_block([], ways))
