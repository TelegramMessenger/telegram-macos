import argparse
import hashlib
import json
import random
from pathlib import Path
import statistics
import struct
import subprocess
import tempfile

SIZES = {"single": 80000, "odd": 8000, "emoji": 60, "effect": 16, "tight": 16, "sequence": 1}


def frame(width, height, stride, tail=0, phase=0, padding=173):
    pixels = bytearray([padding]) * (height * stride + tail)
    blue = bytes((3 * x + 7 * phase) % 256 for x in range(width))
    alpha = bytes((255 if (x + phase) % 7 else 0) for x in range(width + 7))
    red = [bytes((x ^ y ^ phase) & 63 for x in range(width)) for y in range(64)]
    for y in range(height):
        start = y * stride
        end = start + width * 4
        pixels[start:end:4] = blue
        pixels[start + 1:end:4] = bytes([(5 * y + 3 * phase) % 256]) * width
        pixels[start + 2:end:4] = red[y % 64]
        pixels[start + 3:end:4] = alpha[y % 7:y % 7 + width]
    return struct.pack("<IIII", width, height, stride, len(pixels)) + pixels


def jobs():
    yield "single", frame(1, 1, 64, 13)
    yield "odd", frame(37, 23, 192, 19)
    yield "emoji", frame(350, 350, 1408)
    yield "effect", frame(700, 700, 2816)
    yield "tight", frame(700, 700, 2800)
    yield "sequence", b"".join(frame(700, 700, 2816, phase=i) for i in range(60))


def controls():
    yield frame(64, 64, 256, padding=0)
    yield frame(37, 23, 192, padding=0)
    for width in (1, 2, 3, 4, 7, 8, 15, 16, 17, 31, 32, 33, 63, 64, 65, 127, 128, 129, 351):
        for height in (1, 7, 19):
            yield frame(width, height, width * 4)
            yield frame(width, height, (width * 4 + 63) & ~63, 11, phase=height)
    pen = random.Random(4493)
    for width, height in ((9, 45), (38, 24), (72, 72), (147, 101), (321, 239)):
        stride = ((width * 4 + 63) & ~63) + 64
        data = pen.randbytes(height * stride + 5)
        yield struct.pack("<IIII", width, height, stride, len(data)) + data


def paired(swift, rust, source, loops):
    order = [
        ("Swift", swift, "inplace"), ("Rust", rust, "inplace"),
        ("Swift COW", swift, "copy"), ("Rust copy", rust, "copy"),
        ("Rust twice", rust, "twice"),
    ]
    samples = {tag: [] for tag, _, _ in order}
    expected = None
    for _ in range(8):
        for tag, exe, mode in order:
            rows = subprocess.check_output([exe, source, str(loops), "5", mode], text=True).splitlines()
            if len(rows) != 5:
                raise SystemExit(f"{source.stem}: missing benchmark output")
            times = []
            for row in rows:
                elapsed, checksum = map(int, row.split())
                if expected is None:
                    expected = checksum
                if checksum != expected:
                    raise SystemExit(f"{source.stem}: checksum differs in {tag}")
                times.append(elapsed / loops / 1000)
            samples[tag].append(statistics.median(times[2:]))
        order.reverse()
    for tag, values in samples.items():
        print(f"  {tag} microseconds, median {statistics.median(values):.5f}, "
              f"range {min(values):.5f} to {max(values):.5f}", flush=True)


def compare(args, directory):
    path = Path(__file__).parent / "tests" / "mirror-swift.json"
    recorded = json.loads(path.read_text(encoding="utf-8"))
    rust = args.rust.resolve()
    swift = args.swift.resolve() if args.swift else None
    for name, data in [("controls", b"".join(controls())), *jobs()]:
        source = directory / f"{name}.bin"
        source.write_bytes(data)
        if hashlib.sha256(data).hexdigest() != recorded["inputs"][name]:
            raise SystemExit(f"{name}: inputs changed")
        output = directory / "rust.out"
        subprocess.run([rust, source, output], check=True)
        result = output.read_bytes()
        if swift:
            reference = directory / "swift.out"
            subprocess.run([swift, source, reference], check=True)
            answer = reference.read_bytes()
            if result != answer:
                index = next((i for i, (x, y) in enumerate(zip(result, answer)) if x != y),
                             min(len(result), len(answer)))
                raise SystemExit(f"{name}: differs from Swift at byte {index}")
        digest = hashlib.sha256(result).hexdigest()
        if recorded["outputs"][name] != digest:
            raise SystemExit(f"{name}: differs from the recorded Swift result")
        print(f"{name} {len(result)} bytes equal {digest}", flush=True)
        if args.bench and name in SIZES:
            paired(swift, rust, source, SIZES[name])


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--rust", type=Path, required=True)
    parser.add_argument("--swift", type=Path)
    parser.add_argument("--bench", action="store_true")
    args = parser.parse_args()
    if args.bench and args.swift is None:
        parser.error("--bench requires --swift")
    with tempfile.TemporaryDirectory() as temp:
        compare(args, Path(temp))
