import argparse
import math
import random
import struct
import subprocess
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
SOURCE = HERE.parents[1] / "packages/ImageCanvasUI/Sources/CanvasMetrics/CanvasGeometry.swift"
ODD = [0.0, -0.0, 1.0, -1.0, 0.001, 0.0009999, 90.0, 180.0, 1e-300, 1e300, math.inf, -math.inf, math.nan]


def word(value):
    return format(struct.unpack("<Q", struct.pack("<d", value))[0], "x")


def number(pen, odd):
    kind = pen.randrange(8)
    if kind == 0 and odd:
        return pen.choice(ODD)
    if kind <= 1:
        return float(pen.randrange(-4, 5))
    if kind == 2:
        return pen.uniform(-1e9, 1e9)
    return pen.uniform(-4000, 4000)


def cases(count, seed):
    pen = random.Random(seed)
    for index in range(count):
        op = ("transform", "mid", "normalized", "dense")[index % 4]
        if op == "dense":
            size = pen.choice([0, 1, 2, 3, 4, 8, pen.randrange(3, 60)])
            scale = pen.choice([0.01, 1.0, 100.0, 1e6])
            values = [number(pen, False) * scale for _ in range(size * 2)]
        else:
            values = [number(pen, True) for _ in range(6)]
            if op == "transform":
                values[3] = float(pen.randrange(2))
            if op == "normalized" and pen.randrange(10) == 0:
                values[2:4] = values[0:2]
        yield " ".join([op] + [word(value) for value in values])


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--rust", type=Path, required=True)
    parser.add_argument("--count", type=int, default=200_000)
    parser.add_argument("--seed", type=int, default=4493)
    parser.add_argument("--bench", action="store_true")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as temp:
        swift = Path(temp) / "swift"
        main_file = Path(temp) / "main.swift"
        main_file.write_text((HERE / "geometry.swift").read_text())
        subprocess.run(["swiftc", "-O", str(SOURCE), str(main_file), "-o", str(swift)], check=True)
        if args.bench:
            for name, program in (("Swift", swift), ("Rust", args.rust)):
                print(name, "microseconds")
                print(subprocess.check_output([program, "bench"], text=True), end="")
        inputs = Path(temp) / "inputs"
        inputs.write_text("".join(line + "\n" for line in cases(args.count, args.seed)))
        expected = subprocess.check_output([swift, inputs], text=True).splitlines()
        actual = subprocess.check_output([args.rust, inputs], text=True).splitlines()
        differ = sum(a != b for a, b in zip(expected, actual)) + abs(len(expected) - len(actual))
        print(f"seed {args.seed}: {len(expected)} cases, {differ} differ")
        if differ or len(expected) != args.count:
            raise SystemExit(1)


if __name__ == "__main__":
    main()
