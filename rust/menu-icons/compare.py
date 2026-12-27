import argparse
import hashlib
import json
import random
from pathlib import Path
import statistics
import struct
import subprocess
import tempfile

RUNS = {
    "one": {"capture": 600, "cached": 6000, "template": 6000},
    "all_1x": {"capture": 16},
    "all_2x": {"capture": 4, "cached": 32, "template": 32},
    "all_3x": {"capture": 2},
    "mixed": {"capture": 4, "cached": 32, "template": 32},
}


def frame(w, h, stride, pixels):
    return struct.pack("<III", w, h, stride) + pixels


def coverage(side, shape):
    def inside(x, y):
        a, b = abs(x), abs(y)
        if shape == 0:
            return 4 * side * side <= x * x + y * y <= 10 * side * side
        if shape == 1:
            return max(a, b) <= 3 * side and min(a, b) <= side * 0.7
        if shape == 2:
            return max(a, b) <= 3 * side and abs(a - b) <= side
        return -3 * side <= x <= 3 * side and abs(2 * a + y - side) <= side
    offsets = (-3, -1, 1, 3)
    return [(sum(inside(8 * x - 4 * side + 4 + dx, 8 * y - 4 * side + 4 + dy)
                 for dx in offsets for dy in offsets) * 255 + 8) // 16
            for y in range(side) for x in range(side)]


def images(side, count, padded=False, mixed=False):
    stride = ((side * 4 + 63) // 64) * 64 if padded else side * 4
    masks = [coverage(side, i) for i in range(4)]
    for i in range(count):
        bgra = bytearray([173]) * (stride * side)
        for index, alpha in enumerate(masks[i % 4]):
            y, x = divmod(index, side)
            tint = (195, 92, 32)
            if mixed and i % 8 == 0 and x >= side // 2:
                tint = (28, 99, 219)
            if mixed and i % 8 == 1:
                alpha = (alpha * 202 + 127) // 255
            offset = y * stride + 4 * x
            for c, value in enumerate(tint):
                bgra[offset + c] = (value * alpha + 127) // 255
            bgra[offset + 3] = alpha
        yield frame(side, side, stride, bgra)


def jobs():
    yield "one", b"".join(images(36, 1))
    yield "all_1x", b"".join(images(18, 176))
    yield "all_2x", b"".join(images(36, 176))
    yield "all_3x", b"".join(images(54, 176, padded=True))
    yield "mixed", b"".join(images(36, 176, padded=True, mixed=True))


def controls():
    yield frame(1, 2, 8, bytes((200, 100, 50, 255, 0, 0, 0, 0,
                              100, 50, 25, 128, 0, 0, 0, 0)))
    for pixel in [(0, 0, 0, 0), (36, 14, 8, 128), (0, 0, 0, 255), (255, 255, 255, 255)]:
        yield frame(1, 1, 4, bytes(pixel))
    for width, height, stride in [(16, 16, 64), (32, 8, 160), (8, 32, 64), (1, 256, 16)]:
        for tint in [(0, 0, 0), (255, 255, 255), (200, 100, 50), (1, 127, 254)]:
            for reverse in (False, True):
                alphas = list(range(256))
                if reverse:
                    alphas.reverse()
                pixels = bytearray([153]) * (stride * height)
                for i, alpha in enumerate(alphas):
                    y, x = divmod(i, width)
                    start = y * stride + x * 4
                    for c, value in enumerate(tint):
                        pixels[start + c] = (value * alpha + 127) // 255
                    pixels[start + 3] = alpha
                yield frame(width, height, stride, pixels)
    for pair in [(8, 21, 45, 128), (8, 21, 46, 128), (8, 21, 44, 128)]:
        for sequence in ((pair, (16, 42, 90, 255)), ((16, 42, 90, 255), pair)):
            yield frame(2, 1, 8, bytes(sequence[0] + sequence[1]))
    pen = random.Random(4493)
    for width, height in ((18, 18), (27, 27), (19, 29), (36, 36), (54, 54)):
        for stride in (width * 4, width * 4 + 16):
            for solid in (False, True):
                tint = [pen.randrange(256) for _ in range(3)]
                pixels = bytearray(stride * height)
                for y in range(height):
                    for x in range(width):
                        offset = y * stride + x * 4
                        a = 255 if x == y == 0 else pen.randrange(256)
                        for c in range(3):
                            v = tint[c] if solid else pen.randrange(256)
                            pixels[offset + c] = (v * a + 127) // 255
                        pixels[offset + 3] = a
                yield frame(width, height, stride, pixels)


def paired(programs, source, op, count, rounds=8):
    samples = {tag: [] for tag in programs}
    order = list(programs.items())
    expected = None
    for _ in range(rounds):
        for tag, (exe, flags) in order:
            lines = subprocess.check_output([exe, source, str(count), "5", op, *flags], text=True).splitlines()
            if len(lines) != 5:
                raise SystemExit(f"{source.stem}: missing benchmark output")
            times = []
            for row in lines:
                elapsed, checksum = map(int, row.split())
                if expected is None:
                    expected = checksum
                if checksum != expected:
                    raise SystemExit(f"{source.stem}: {tag} benchmark checksum differs")
                times.append(elapsed / count)
            samples[tag].append(statistics.median(times[2:]))
        order.reverse()
    for tag, values in samples.items():
        print(f"  {op} {tag} microseconds, median {statistics.median(values) / 1000:.5f}, "
              f"range {min(values) / 1000:.5f} to {max(values) / 1000:.5f}", flush=True)


def compare(args, directory):
    recorded = json.loads(Path(__file__).with_name("swift-recorded.json").read_text(encoding="utf-8"))
    expected = recorded["outputs"]
    programs = {}
    if args.swift:
        programs["Swift"] = (args.swift.resolve(), [])
    programs["Rust"] = (args.rust.resolve(), [])
    if args.copy:
        programs["Rust+copy"] = (args.rust.resolve(), ["--copy"])
    for name, data in [("controls", b"".join(controls())), *jobs()]:
        source = directory / f"{name}.bin"
        source.write_bytes(data)
        if hashlib.sha256(data).hexdigest() != recorded["inputs"][name]:
            raise SystemExit(f"{name}: inputs changed")
        reference = None
        for tag, (exe, flags) in programs.items():
            dest = directory / f"{name}.{tag}"
            subprocess.run([exe, source, dest, *flags], check=True)
            output = dest.read_bytes()
            if reference is None:
                reference = output
            elif output != reference:
                index = next((i for i, (x, y) in enumerate(zip(output, reference)) if x != y),
                             min(len(output), len(reference)))
                raise SystemExit(f"{name}: {tag} differs at byte {index}")
        digest = hashlib.sha256(reference).hexdigest()
        if expected[name] != digest:
            raise SystemExit(f"{name}: differs from the recorded Swift result")
        print(f"{name} {len(reference)} bytes equal {digest}", flush=True)
        if args.bench:
            for op, count in RUNS.get(name, {}).items():
                paired(programs, source, op, count)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--rust", type=Path, required=True)
    parser.add_argument("--swift", type=Path)
    parser.add_argument("--bench", action="store_true")
    parser.add_argument("--copy", action="store_true")
    args = parser.parse_args()
    if args.bench and args.swift is None:
        parser.error("--bench requires --swift")
    with tempfile.TemporaryDirectory() as temp:
        compare(args, Path(temp))
