import argparse
import hashlib
import json
import platform
import random
from pathlib import Path
import statistics
import struct
import subprocess
import sys
import tempfile

SIZES = {
    "test_arrow": 8000,
    "marker": 2500,
    "long_arrow": 180,
    "long_marker": 70,
    "preview_arrow": 12,
    "preview_marker": 8,
    "save": 48,
}


def stroke(arrow, points, weight, width=4032, height=3024):
    return (struct.pack("<QQddd", int(arrow), len(points), weight, width, height)
            + b"".join(struct.pack("<dd", x, y) for x, y in points))


def trail(n, scale, phase=0):
    def triangle(t, span):
        return abs(t % (span * 2) - span)
    return [(scale * (20 + triangle(4 * i + phase, 948)),
             scale * (30 + triangle(2 * i + phase, 654) + triangle(i + phase, 37) / 4))
            for i in range(n)]


def jobs():
    line = [(22 * i, 0) for i in range(101)]
    yield "test_arrow", stroke(True, line, 320)
    yield "marker", stroke(False, trail(101, 4), 160)
    for arrow in (True, False):
        name = "arrow" if arrow else "marker"
        yield "long_" + name, stroke(arrow, trail(4096, 4), 120 if arrow else 208)
        points = trail(384, 1)
        yield "preview_" + name, b"".join(
            stroke(arrow, points[:i], 18 if arrow else 64, 1008, 756) for i in range(1, len(points) + 1))
    yield "save", b"".join(stroke(i % 2, trail(256, 4, i * 17), 64 + 8 * i) for i in range(16))



def controls():
    short = [
        [], [(3, 4)], [(0, 0), (10, 0)], [(0, 0), (3, 4)], [(5, 5)] * 7,
        [(0, 0), (1, 0), (2, 0)], [(0, 0), (2, 0), (4, 0)],
        [(0, 0), (2, 0), (6, 0)], [(0, 0), (4, 0), (8, 0)],
        [(0, 0), (3.999, 0), (8, 0)], [(0, 0), (2, 0), (8, 0)],
        [(0, 0), (3, 0), (9, 0)], [(0, 0), (3, 0), (8.999, 0)],
        [(0, 0), (2, 2), (6, 6)], [(0, 0), (1.999, 2), (6, 6)],
        [(0, 0), (1.999, 2), (5.999, 5.999)],
        [(0, 0), (10, 10), (20, 0)], [(0, 0), (50, 0), (100, 0)],
        [(0, 0), (500, 0), (1000, 0)],
        [(0, 0), (30, 40), (0, 0), (0, 0)],
        [(0, 0), (20, 0), (20, 0), (0, 0), (0, 20)],
        [(0, 0), (4, 0), (5, 0), (5, 0)],
        [(0, 0), (4, 0), (5, 0), (5.125, 0)],
        [(0, 0), (36, 32), (36, 32), (66, 22), (66, 22)],
        [(-12.5, -4.25), (0, 0), (21.5, 7.25), (30, -6.5)],
    ]
    for points in short:
        for weight in (2, 8, 16, 80, 160):
            for arrow in (False, True):
                yield stroke(arrow, points, weight, 200, 100)
    for x, y in ((0, 5), (3, 4), (4, 3), (5, 0)):
        for weight in (79.99999999999999, 80.0, 80.00000000000001):
            yield stroke(False, [(0, 0), (x, y)], weight)
    diagonal = 0.7071067811865476
    cosine = 0.8660254037844386
    for dx, dy in [(1, 0), (cosine, 0.5), (diagonal, diagonal), (0.5, cosine), (0, 1)]:
        for sx in (1, -1):
            for sy in (1, -1):
                points = [(800 + sx * dx * i, 800 + sy * dy * i) for i in range(0, 720, 9)]
                for weight in (2, 72, 160):
                    for arrow in (False, True):
                        yield stroke(arrow, points, weight, 1600, 2100)
    pen = random.Random(4493)
    points = [(20 + 4 * i + pen.random(), 300 + 16 * pen.random()) for i in range(224)]
    for count in (3, 8, 24, 64, 112, 224):
        for arrow in (False, True):
            yield stroke(arrow, points[:count], 24, 1008, 756)
    for size in (2, 3, 46, 47, 48, 49, 96):
        points = [(0, 0), (2 * size, 0), (2 * size, 0)]
        for arrow in (False, True):
            yield stroke(arrow, points, 16, 256, 256)


def paired(programs, source, count, rounds=8):
    samples = {tag: [] for tag in programs}
    order = list(programs.items())
    expected = None
    for _ in range(rounds):
        for tag, (exe, flags) in order:
            lines = subprocess.check_output([exe, source, str(count), "5", *flags], text=True).splitlines()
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
        print(f"  {tag} microseconds, median {statistics.median(values) / 1000:.5f}, "
              f"range {min(values) / 1000:.5f} to {max(values) / 1000:.5f}", flush=True)


def compare(args, directory):
    host = f"{sys.platform}-{platform.machine().lower()}"
    recorded = json.loads(Path(__file__).with_name("swift-recorded.json").read_text(encoding="utf-8"))
    expected = recorded["outputs"].get(host)
    if args.swift is None and expected is None:
        raise SystemExit(f"No recorded libm results for {host}. Supply --swift with the Swift executable.")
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
        if expected is not None and expected[name] != digest:
            raise SystemExit(f"{name}: differs from the recorded Swift result")
        print(f"{host} {name} {len(reference)} bytes equal {digest}", flush=True)
        if args.bench and name in SIZES:
            paired(programs, source, SIZES[name])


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
