import argparse
import math
from array import array
from pathlib import Path
from random import Random
import struct
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
EXE = HERE.parent / "target/release/examples" / ("planes.exe" if sys.platform == "win32" else "planes")
START = b"\xff\x4f\xff\x51"
SAMPLES = HERE / "tests/openjpeg.bin"


def picture(rng, width, height, channels, bits):
    top = (1 << bits) - 1
    planes = []
    for _ in range(channels):
        across, down, noise = rng.uniform(2, 40), rng.uniform(2, 40), rng.choice((0, 0.05, 0.4))
        plane = [math.sin(x / across) + math.cos(y / down) + rng.gauss(0, noise) for y in range(height) for x in range(width)]
        left, first, flat = rng.randrange(width), rng.randrange(height), rng.uniform(-2, 2)
        for y in range(first, rng.randrange(first, height) + 1):
            plane[y * width + left:(y + 1) * width] = [flat] * (width - left)
        planes += [min(max(round((value + 2.5) / 5 * top), 0), top) for value in plane]
    return struct.pack(f">{len(planes)}H", *planes) if bits > 8 else bytes(planes)


def options(rng, channels):
    def maybe(share, *values):
        return list(values) if rng.random() < share else []

    area = f"{rng.randrange(20, 200)},{rng.randrange(20, 200)}"
    modes = rng.randrange(64)
    result = ["-n", str(rng.randrange(1, 7)), "-p", rng.choice(("LRCP", "RLCP", "RPCL", "PCRL", "CPRL"))]
    result += maybe(0.5, "-I") + maybe(0.5, "-r", rng.choice(("20", "8", "40,20,5", "100,50,20,10,1")))
    result += maybe(0.5, "-b", rng.choice(("32,32", "16,16", "4,4", "128,32", "32,128", "1024,4", "4,1024")))
    result += maybe(0.4, "-c", rng.choice(("[128,128]", "[64,64]", "[256,128],[128,64]", "[64,128],[32,32],[16,16]")))
    result += maybe(0.35, "-t", area) + maybe(0.25, "-d", f"{rng.randrange(60)},{rng.randrange(60)}")
    result += maybe(0.5, "-SOP", "-EPH") + maybe(0.6, "-M", str(modes)) + maybe(0.3, "-mct", "0")
    if "-M" not in result or modes % 2 == 0:
        result += maybe(0.2, "-ROI", f"c={rng.randrange(channels)},U={rng.randrange(1, 9)}")
    return result


def segment(marker, body):
    return marker + struct.pack(">H", len(body) + 2) + body


def segments(stream, at, end):
    found = []
    while stream[at:at + 2] != end:
        size = struct.unpack_from(">H", stream, at + 2)[0]
        found.append((stream[at:at + 2], stream[at + 4:at + 2 + size]))
        at += 2 + size
    return found, at


def packets(body):
    at, number = 0, struct.unpack_from(">H", body, 4)[0]
    while at < len(body):
        split = body.index(b"\xff\x92", at + 6) + 2
        number = (number + 1) & 0xffff
        following = body.find(b"\xff\x91\x00\x04" + struct.pack(">H", number), split)
        following = len(body) if following < 0 else following
        yield body[at + 6:split], body[split:following]
        at = following


def packed(stream, in_main):
    main, at = segments(stream, 2, b"\xff\x90")
    parts, together = [], b""
    while stream[at:at + 2] == b"\xff\x90":
        index, size, part, count = struct.unpack_from(">HIBB", stream, at + 4)
        own, body = segments(stream, at + 12, b"\xff\x93")
        end = at + size if size else len(stream) - 2
        pairs = list(packets(stream[body + 2:end])) if end > body + 2 else []
        heads = b"".join(head for head, _ in pairs)
        if in_main:
            together += struct.pack(">I", len(heads)) + heads
        else:
            own += [(b"\xff\x61", bytes([i]) + heads[k:k + 999]) for i, k in enumerate(range(0, len(heads), 999))]
        data = b"".join(segment(*one) for one in own) + b"\xff\x93" + b"".join(data for _, data in pairs)
        parts.append(b"\xff\x90\x00\x0a" + struct.pack(">HIBB", index, 12 + len(data), part, count) + data)
        at = end
    main += [(b"\xff\x60", bytes([i]) + together[k:k + 999]) for i, k in enumerate(range(0, len(together), 999))]
    return b"\xff\x4f" + b"".join(segment(*one) for one in main) + b"".join(parts) + b"\xff\xd9"


def checksum(data):
    result = 0xcbf29ce484222325
    for byte in data:
        result = ((result ^ byte) * 0x100000001b3) & ((1 << 64) - 1)
    return struct.pack("<Q", result)


def values(data, bits):
    result = array("H", data) if bits > 8 else array("B", data)
    if bits > 8 and sys.byteorder == "big":
        result.byteswap()
    return result


def encode(folder, rng, size, bits):
    width, height, channels = size
    source, target = folder / "source.raw", folder / "picture.j2k"
    source.write_bytes(picture(rng, width, height, channels, bits))
    chosen = options(rng, channels)
    target.unlink(missing_ok=True)
    form = f"{width},{height},{channels},{bits},u"
    subprocess.run(["opj_compress", "-i", source, "-o", target, "-F", form, *chosen], capture_output=True)
    stream = target.read_bytes() if target.exists() else b""
    if stream and "-SOP" in chosen and rng.random() < 0.5:
        stream = packed(stream, rng.random() < 0.5)
        chosen.append("packed headers")
    return stream, chosen


def reference(folder, stream, bits, halvings):
    source, target = folder / "stream.j2k", folder / "answer.raw"
    source.write_bytes(stream)
    target.unlink(missing_ok=True)
    subprocess.run(["opj_decompress", "-i", source, "-o", target, "-r", str(halvings)], capture_output=True)
    return values(target.read_bytes(), bits) if target.exists() else array("B")


def main():
    parser = argparse.ArgumentParser(description="Compare random JPEG 2000 pictures with OpenJPEG's tools.")
    parser.add_argument("--count", type=int, default=300)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--record", action="store_true", help="write the small samples of the tests")
    args = parser.parse_args()
    if args.count <= 0:
        parser.error("--count must be positive")
    rng = Random(args.seed)
    record = bytearray()
    compared = largest = 0
    subprocess.run(["cargo", "build", "--release", "--example", "planes"], cwd=HERE, check=True)
    with tempfile.TemporaryDirectory() as name:
        folder = Path(name)
        while compared < args.count:
            most = 30 if args.record else rng.choice((40, 300))
            size = (rng.randrange(1, most), rng.randrange(1, most), rng.choice((1, 3, 3, 4)))
            bits = rng.choice((8, 8, 8, 4, 10, 12, 16))
            stream, chosen = encode(folder, rng, size, bits)
            answers = [reference(folder, stream, bits, halvings) for halvings in range(3)] if stream else [[]]
            if not answers[0]:
                continue
            exact = "-I" not in chosen
            allowed = 0 if exact else 3 if bits == 16 else 1
            compared += 1
            record += struct.pack("<II", allowed, len(stream)) + stream
            for halvings, answer in enumerate(answers):
                data = struct.pack(f"<{len(answer)}H", *answer)
                record += struct.pack("<I", len(answer)) + (checksum(data) if exact else data)
                if not answer:
                    continue
                target = folder / "own.raw"
                target.unlink(missing_ok=True)
                subprocess.run([EXE, folder / "stream.j2k", str(halvings), target], check=True, capture_output=True)
                own = values(target.read_bytes(), 16) if target.exists() else array("H")
                worst = max(map(abs, map(int.__sub__, own, answer))) if len(own) == len(answer) else 1 << 16
                largest = max(largest, worst)
                if worst > allowed:
                    sys.exit(f"{size} {bits} bits {chosen}, halved {halvings} times: different by {worst}")
    if args.record:
        SAMPLES.write_bytes(record)
    print(f"{compared} pictures are like OpenJPEG's, the largest difference is {largest}")


if __name__ == "__main__":
    main()
