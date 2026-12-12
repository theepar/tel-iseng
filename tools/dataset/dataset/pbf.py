import struct
import zlib

from .errors import PbfError

SUPPORTED_REQUIRED = {"OsmSchema-V0.6", "DenseNodes", "HistoricalInformation"}


def _varint(buf, pos):
    result = 0
    shift = 0
    while True:
        byte = buf[pos]
        pos += 1
        result |= (byte & 0x7F) << shift
        if byte < 0x80:
            return result, pos
        shift += 7


def iter_fields(buf):
    pos = 0
    size = len(buf)
    while pos < size:
        key, pos = _varint(buf, pos)
        field = key >> 3
        wire = key & 7
        if wire == 0:
            value, pos = _varint(buf, pos)
        elif wire == 2:
            length, pos = _varint(buf, pos)
            value = buf[pos:pos + length]
            pos += length
        elif wire == 1:
            value = buf[pos:pos + 8]
            pos += 8
        elif wire == 5:
            value = buf[pos:pos + 4]
            pos += 4
        else:
            raise PbfError("unsupported wire type %d" % wire)
        yield field, wire, value


def packed_varints(buf):
    out = []
    pos = 0
    size = len(buf)
    while pos < size:
        result = 0
        shift = 0
        while True:
            byte = buf[pos]
            pos += 1
            result |= (byte & 0x7F) << shift
            if byte < 0x80:
                break
            shift += 7
        out.append(result)
    return out


def packed_sints(buf):
    return [(v >> 1) ^ -(v & 1) for v in packed_varints(buf)]


def _signed64(value):
    return value - (1 << 64) if value >= (1 << 63) else value


def iter_blobs(handle):
    while True:
        head = handle.read(4)
        if not head:
            return
        if len(head) < 4:
            raise PbfError("truncated blob header length")
        (header_len,) = struct.unpack(">I", head)
        header = handle.read(header_len)
        if len(header) < header_len:
            raise PbfError("truncated blob header")
        blob_type = None
        size = 0
        for field, wire, value in iter_fields(header):
            if field == 1:
                blob_type = bytes(value).decode("ascii", errors="replace")
            elif field == 3:
                size = value
        data = handle.read(size)
        if len(data) < size:
            raise PbfError("truncated blob")
        yield blob_type, _decode_blob(data)


def _decode_blob(data):
    raw = None
    zdata = None
    for field, wire, value in iter_fields(data):
        if field == 1:
            raw = bytes(value)
        elif field == 3:
            zdata = bytes(value)
        elif field in (4, 5, 6, 7):
            raise PbfError("unsupported blob compression")
    if raw is not None:
        return raw
    if zdata is not None:
        return zlib.decompress(zdata)
    raise PbfError("empty blob")


def parse_header(data, require_sorted=True):
    required = []
    optional = []
    for field, wire, value in iter_fields(data):
        if field == 4:
            required.append(bytes(value).decode("ascii", errors="replace"))
        elif field == 5:
            optional.append(bytes(value).decode("ascii", errors="replace"))
    unknown = [f for f in required if f not in SUPPORTED_REQUIRED]
    if unknown:
        raise PbfError("unsupported required features: %s" % ", ".join(unknown))
    if require_sorted and "Sort.Type_then_ID" not in optional:
        raise PbfError("PBF is not flagged Sort.Type_then_ID")
    return required, optional


def _tags(strings, keys, vals):
    return {
        strings[k].decode("utf-8", errors="replace"): strings[v].decode("utf-8", errors="replace")
        for k, v in zip(keys, vals)
    }


def _has_interest(strings, keys, interest):
    for k in keys:
        if strings[k] in interest:
            return True
    return False


def _inside(lat, lon, bounds):
    return bounds is None or (bounds[0] <= lon <= bounds[2] and bounds[1] <= lat <= bounds[3])


def _dense(data, strings, gran, lat_off, lon_off, interest, bounds):
    ids = lats = lons = ()
    kv = None
    for field, wire, value in iter_fields(data):
        if field == 1:
            ids = packed_sints(value)
        elif field == 8:
            lats = packed_sints(value)
        elif field == 9:
            lons = packed_sints(value)
        elif field == 10:
            kv = packed_varints(value)
    node_id = 0
    lat_raw = 0
    lon_raw = 0
    pos = 0
    for i in range(len(ids)):
        node_id += ids[i]
        lat_raw += lats[i]
        lon_raw += lons[i]
        end = pos
        if kv is not None:
            while kv[end] != 0:
                end += 2
        lat = 1e-9 * (lat_off + gran * lat_raw)
        lon = 1e-9 * (lon_off + gran * lon_raw)
        tags = None
        if end > pos and _inside(lat, lon, bounds):
            keys = kv[pos:end:2]
            if _has_interest(strings, keys, interest):
                tags = _tags(strings, keys, kv[pos + 1:end:2])
        if kv is not None:
            pos = end + 1
        if _inside(lat, lon, bounds):
            yield "n", node_id, lat, lon, tags


def _plain_node(data, strings, gran, lat_off, lon_off, interest, bounds):
    node_id = 0
    lat_raw = 0
    lon_raw = 0
    keys = []
    vals = []
    for field, wire, value in iter_fields(data):
        if field == 1:
            node_id = (value >> 1) ^ -(value & 1)
        elif field == 2:
            keys = packed_varints(value)
        elif field == 3:
            vals = packed_varints(value)
        elif field == 8:
            lat_raw = (value >> 1) ^ -(value & 1)
        elif field == 9:
            lon_raw = (value >> 1) ^ -(value & 1)
    lat = 1e-9 * (lat_off + gran * lat_raw)
    lon = 1e-9 * (lon_off + gran * lon_raw)
    if not _inside(lat, lon, bounds):
        return None
    tags = None
    if keys and _has_interest(strings, keys, interest):
        tags = _tags(strings, keys, vals)
    return "n", node_id, lat, lon, tags


def _way(data, strings, interest):
    way_id = 0
    keys = []
    vals = []
    refs_raw = None
    for field, wire, value in iter_fields(data):
        if field == 1:
            way_id = value
        elif field == 2:
            keys = packed_varints(value)
        elif field == 3:
            vals = packed_varints(value)
        elif field == 8:
            refs_raw = value
    if not keys or not _has_interest(strings, keys, interest):
        return None
    refs = []
    if refs_raw is not None:
        current = 0
        for delta in packed_sints(refs_raw):
            current += delta
            refs.append(current)
    return "w", way_id, refs, None, _tags(strings, keys, vals)


def iter_elements(path, interest_keys, bounds=None, require_sorted=True):
    interest = {k.encode("utf-8") if isinstance(k, str) else k for k in interest_keys}
    seen_header = False
    with open(path, "rb") as handle:
        for blob_type, data in iter_blobs(handle):
            if blob_type == "OSMHeader":
                parse_header(data, require_sorted)
                seen_header = True
                continue
            if blob_type != "OSMData":
                continue
            if not seen_header:
                raise PbfError("OSMData before OSMHeader")
            strings = []
            groups = []
            gran = 100
            lat_off = 0
            lon_off = 0
            for field, wire, value in iter_fields(data):
                if field == 1:
                    for f2, w2, v2 in iter_fields(value):
                        if f2 == 1:
                            strings.append(bytes(v2))
                elif field == 2:
                    groups.append(value)
                elif field == 17:
                    gran = value
                elif field == 19:
                    lat_off = _signed64(value)
                elif field == 20:
                    lon_off = _signed64(value)
            for group in groups:
                for field, wire, value in iter_fields(group):
                    if field == 2:
                        yield from _dense(value, strings, gran, lat_off, lon_off, interest, bounds)
                    elif field == 1:
                        node = _plain_node(value, strings, gran, lat_off, lon_off, interest, bounds)
                        if node is not None:
                            yield node
                    elif field == 3:
                        way = _way(value, strings, interest)
                        if way is not None:
                            yield way
    if not seen_header:
        raise PbfError("missing OSMHeader")
