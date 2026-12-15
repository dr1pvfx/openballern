"""Lossless Atlas geometry filter before DEFLATE. See Scene/AtlasGeometry.swift."""

import re
import struct
import zlib

from .build import inflate

MAGIC = b"ATG2"
# Control bytes cannot occur literally in compact JSON. Keep metadata, uncommon
# precision and all other JSON intact. Each lane predicts from its previous value.
SCALES = {1: (100,), 2: (10_000_000, 10_000_000), 3: (1, 1, 1), 4: (10_000_000, 10_000_000, 10, 10)}
# Two z15 children per axis, rounded to six decimal places before
# rescaling. Canopy peaks use a different grid. Match only exact reversals.
SCALES.update({5: SCALES[2], 6: SCALES[4], 7: SCALES[4]})
ROAD = {round(i * 1_000_000 / 4096) * 5: i for i in range(8193)}
CROWN = {round(i * 10_000_000 / 4096): i for i in range(4097)}
NUMBER = rb"-?[0-9]{1,7}(?:\.[0-9]{1,7})?"
TOKENS = re.compile(
    rb'"heights":\[(?P<grid>[-0-9.,]+)\]|"[^"\\]*(?:\\.[^"\\]*)*"'
    + rb"|\[(?P<vector>" + NUMBER + rb"(?:," + NUMBER + rb"){1,3})\]"
)


def compact(plain):
    lanes = {tag: [0] * len(scales) for tag, scales in SCALES.items()}
    stream = bytearray()

    def emit(tag, values):
        prev = lanes[tag]
        for i, n in enumerate(values):
            delta = n - prev[i]
            prev[i] = n
            code = 2 * delta if delta >= 0 else -2 * delta - 1
            while code >= 128:
                stream.append(128 | (code & 127))
                code >>= 7
            stream.append(code)

    def convert(match):
        if match[1]:
            values = [float(s) for s in match[1].split(b",")]
            if len(values) != 4225 or any(abs(v) > 9200 or round(v*100)/100 != v for v in values):
                return match[0]
            for v in values:
                emit(1, [round(v*100)])
            return b'"heights":[' + b",".join([b"\x01"] * len(values)) + b"]"
        if not match[2]:
            return match[0]
        parts = match[2].split(b",")
        tag = len(parts)
        ints = []
        for part, scale in zip(parts, SCALES[tag]):
            v = float(part)
            n = round(v * scale)
            if abs(n) > 100_000_000 or n / scale != v:
                return match[0]
            ints.append(n)
        if tag in (2, 4):
            x, y = ints[:2]
            if tag == 4 and x in CROWN and y in CROWN:
                tag = 6
                ints[:2] = CROWN[x], CROWN[y]
            elif x in ROAD and y in ROAD:
                tag = 5 if tag == 2 else 7
                ints[:2] = ROAD[x], ROAD[y]
        emit(tag, ints)
        return bytes([tag])

    body = TOKENS.sub(convert, plain)
    return MAGIC + struct.pack("<I", len(body)) + body + stream


def expand(data, limit):
    if len(data) > limit:
        raise ValueError("Oversize geometry")
    if not data.startswith(MAGIC):
        return data
    if len(data) < 8:
        raise ValueError("Missing geometry header")
    start = pos = 8 + int.from_bytes(data[4:8], "little")
    if pos > len(data):
        raise ValueError("Missing geometry body")
    lanes = {tag: [0] * len(scales) for tag, scales in SCALES.items()}
    output = bytearray()
    last = 8
    for m in re.finditer(rb"[\x01-\x07]", memoryview(data)[8:start]):
        output.extend(data[last:8+m.start()])
        last = 8 + m.end()
        tag = m[0][0]
        values = []
        for i, scale in enumerate(SCALES[tag]):
            code = 0
            for shift in range(0, 35, 7):
                if pos >= len(data):
                    raise ValueError("Truncated geometry")
                b = data[pos]
                pos += 1
                code |= (b & 127) << shift
                if b < 128:
                    break
            else:
                raise ValueError("Invalid geometry integer")
            n = lanes[tag][i] + ((code >> 1) ^ -(code & 1))
            if abs(n) > 100_000_000:
                raise ValueError("Invalid geometry delta")
            lanes[tag][i] = n
            if tag >= 5 and i < 2:
                if n < 0 or n > (4096 if tag == 6 else 8192):
                    raise ValueError("Invalid geometry grid")
                n = round(n * 10_000_000 / 4096) if tag == 6 else round(n * 1_000_000 / 4096) * 5
            values.append(str(n // scale if n % scale == 0 else n / scale).encode())
        output.extend(values[0] if tag == 1 else b"[" + b",".join(values) + b"]")
        if len(output) > limit:
            raise ValueError("Oversize geometry")
    output.extend(data[last:start])
    if pos != len(data) or len(output) > limit:
        raise ValueError("Invalid geometry length")
    return bytes(output)


def compress(plain, *, native=False, legacy=False):
    payload = plain if legacy else compact(plain)
    if len(payload) >= len(plain):
        payload = plain
    compressor = zlib.compressobj(6, wbits=-15 if native else 15)
    return compressor.compress(payload) + compressor.flush()


def scene(data):
    limit = 64 << 20
    return expand(inflate(data, limit), limit)
