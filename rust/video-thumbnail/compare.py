import argparse
import math
import os
import random
import struct
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser(description="Compare the Rust crate with the Swift code on the same cases, refusals included, and end with an error at any difference.")
parser.add_argument("out", type=Path, help="directory for build products and the cases")
parser.add_argument("--reference", type=Path, required=True, help="the Swift driver (main.swift) from the text of the request")
parser.add_argument("--seeds", type=int, nargs="+", default=[1, 2, 3])
parser.add_argument("--cases", type=int, default=12000, help="made cases for each seed")
parser.add_argument("--record", type=Path, help="write the answers of Swift for a small part of the cases to this file")
args = parser.parse_args()
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
sources = crate.parents[1] / "packages" / "MediaDecodeXPC" / "Sources"
swift_sources = [sources / "MediaDecodeValidation" / name for name in
                 ("MediaPlaneBuffer.swift", "MediaWideColor.swift", "MediaDecodeLimits.swift", "MediaDecodeFramePlan.swift")]
thumbnail = (sources / "MediaDecodeServer" / "Portable" / "PortableMediaThumbnail.swift").read_text()
copy = out / "PortableMediaThumbnail.swift"
copy.write_text("".join(line for line in thumbnail.splitlines(True) if not line.startswith("import MediaDecode")))
reference = out / "main.swift"
reference.write_bytes(args.reference.read_bytes())
swift_program = out / "swift-reference"
subprocess.run([os.environ.get("SWIFTC", "swiftc"), "-O", "-module-cache-path", out / "modules", *swift_sources, copy, reference,
                "-o", swift_program], check=True, cwd=out)
env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"), RUSTFLAGS="-C overflow-checks=on")
subprocess.run(["cargo", "build", "--release", "--offline", "--manifest-path", crate / "Cargo.toml", "--example", "compare"], env=env, check=True)
rust_program = out / "target" / "release" / "examples" / "compare"


def bits(value):
    return struct.unpack("<Q", struct.pack("<d", value))[0]


def case(format_, width, height, state, shown, aspect, matrix, maximum, color=(0, 0, 0), fill=0, extra=0):
    values = [format_, width, height, fill, state, extra, *color, *shown, bits(aspect), int(matrix is not None),
              *[bits(float(v)) for v in (matrix or (0, 0, 0, 0))], bits(float(maximum[0])), bits(float(maximum[1]))]
    return " ".join(str(v) for v in values)


class Stream:
    def __init__(self, state):
        self.state = state

    def next(self):
        s = self.state
        s ^= (s << 13) & 0xFFFFFFFFFFFFFFFF
        s ^= s >> 7
        s ^= (s << 17) & 0xFFFFFFFFFFFFFFFF
        self.state = s
        return s >> 24

    def below(self, bound):
        return self.next() % bound


def byte_count(format_, width, height):
    if format_ == 0:
        return width * height * 4
    return width * height * (2 if format_ == 3 else 1) + (width + 1) // 2 * 2 * ((height + 1) // 2)


turns = [[1, 0, 0, 1], [0, 1, -1, 0], [-1, 0, 0, -1], [0, -1, 1, 0], [-1, 0, 0, 1], [1, 0, 0, -1], [0, 1, 1, 0], [0, -1, -1, 0],
         [0.5, 0, 0, 2], [0, -3, 0.25, 0], [-32768, 0, 0, 0.000001], [0, 0.000001, -32768, 0]]
half = 0.7071067811865476
slanted = [[half, half, -half, half], [1, 0.25, 0, 1], [1, 0, -0.5, 1], [0, 1, -1, 0.0001]]
aspects = [1, 4.0 / 3, 0.5, 64.0 / 45, 8.0 / 9, 2.39, 0.01, 100]


def cases_of_the_tests():
    stream = Stream(0x2545F4914F6CDD1D)

    def check(format_, width, height, shown, aspect, matrix, maximum):
        state = stream.state
        for _ in range(byte_count(format_, width, height)):
            stream.next()
        return case(format_, width, height, state, shown, aspect, matrix, maximum, color=(stream.below(4), 0, 0))

    for matrix in turns + slanted:
        for _ in range(300):
            width, height = 1 + stream.below(48), 1 + stream.below(48)
            shown = (1 + stream.below(48), 1 + stream.below(48)) if stream.below(3) == 0 else (width, height)
            aspect = aspects[stream.below(len(aspects))] if stream.below(2) == 0 else (1 + stream.below(4000)) / 1000
            maximum = (1 + stream.below(40), 1 + stream.below(40))
            yield check([1, 2, 3][stream.below(3)], width, height, shown, aspect, matrix, maximum)
    for matrix in turns[:4]:
        yield check(1, 641, 359, (641, 359), 1, matrix, (90, 90))
        yield check(3, 320, 240, (320, 240), 4.0 / 3, matrix, (100, 60))


def made(seed, count):
    rng = random.Random(seed)
    for _ in range(count):
        format_ = rng.choice([1, 1, 2, 3, 0]) if rng.random() < 0.9 else 1
        width, height = rng.randint(1, 96), rng.randint(1, 96)
        shown = (width, height) if rng.random() < 0.7 else (rng.randint(0, 200), rng.randint(0, 200))
        aspect = rng.choice(aspects + [1, 1, 1, rng.uniform(0.001, 100), 0.0, -1.0, math.nan, math.inf])
        matrix = rng.choice(turns + slanted + turns[:4] * 3 + [None, [0, 0, 0, 0], [1, 1, 1, 1]])
        if rng.random() < 0.05:
            matrix = [rng.uniform(-4, 4) for _ in range(4)]
        maximum = tuple(rng.choice([rng.randint(1, 80), rng.randint(1, 80), rng.uniform(0.1, 90), 1, 4096]) for _ in range(2))
        if rng.random() < 0.02:
            maximum = (rng.choice([0, -1, math.nan, math.inf]), 16)
        color = (rng.randint(0, 4), rng.choice([0, 1, 3, 3]), rng.randint(0, 5))
        extra = rng.choice([1, -1]) if rng.random() < 0.02 else 0
        yield case(format_, width, height, rng.getrandbits(64) | 1, shown, aspect, matrix, maximum, color,
                   fill=rng.choice([0, 0, 0, 2]), extra=extra)
    for index in range(count // 100):
        width = rng.choice([1, 2, 3, rng.randint(200, 1400), 8192])
        height = rng.choice([1, 2, rng.randint(200, 900)])
        format_ = rng.choice([1, 2, 3])
        matrix = rng.choice(turns[:8] + slanted[:1])
        side = rng.choice([1, 2, 3, rng.randint(4, 200)])
        maximum = (side, rng.choice([side, rng.randint(1, 200)]))
        shown = (width, height) if rng.random() < 0.7 else (rng.randint(1, 4000), rng.randint(1, 4000))
        color = (rng.randint(0, 3), rng.choice([1, 3]), rng.randint(0, 5))
        yield case(format_, width, height, rng.getrandbits(64) | 1, shown, 1, matrix, maximum, color, fill=rng.choice([0, 2]))


def edges():
    for side in (256, 257, 258, 259, 513, 1024, 2048):
        for matrix in turns[:4]:
            for value in (255, 0, 128):
                yield case(2, side, side, value, (side, side), 1, matrix, (1, 1), fill=1)
            yield case(1, side, side, 77, (side, side), 1, matrix, (1, 1))
    for width, height in ((8192, 2048), (2048, 8192), (4096, 4096), (8192, 1), (1, 8192), (8193, 1), (4097, 4096)):
        for shown, maximum in (((width, height), (320, 320)), ((width, height), (8192, 8192)), ((1, 8192), (8192, 8192)), ((8192, 1), (1, 1))):
            yield case(1, width, height, 9, shown, 1, turns[0], maximum)
    for color in ((c, p, t) for c in range(4) for p in (1, 3) for t in range(6)):
        for format_ in (1, 2, 3):
            yield case(format_, 256, 256, 5 + color[2], (256, 256), 1, turns[0], (64, 64), color)


def run(program, lines, name, short=False):
    source, target = out / (name + ".cases"), out / (name + ".answers")
    source.write_text("".join(line + "\n" for line in lines))
    with source.open() as stdin, target.open("w") as stdout:
        subprocess.run([program, *(["short"] if short else [])], stdin=stdin, stdout=stdout, check=True)
    return target.read_text().splitlines()


groups = [("tests", list(cases_of_the_tests())), ("edges", list(edges()))]
groups += [(f"seed-{seed}", list(made(seed, args.cases))) for seed in args.seeds]
total = differences = refusals = 0
for name, lines in groups:
    swift = run(swift_program, lines, "swift-" + name)
    rust = run(rust_program, lines, "rust-" + name)
    wrong = [index for index, (a, b) in enumerate(zip(swift, rust)) if a != b]
    wrong += list(range(min(len(swift), len(rust)), len(lines)))
    for index in wrong[:5]:
        print(f"DIFFERENT {name} {index}: {lines[index]}\n  swift: {swift[index:index + 1]}\n  rust:  {rust[index:index + 1]}"[:900])
    total += len(lines)
    differences += len(wrong)
    refusals += sum(answer in ("nil", "no frame") for answer in swift)
    print(f"{name}: {len(lines)} cases, {len(wrong)} different")
if args.record:
    chosen = [line for name, lines in groups[:1] for line in lines[::16]] + groups[1][1][-144::3] + groups[2][1][:120]
    answers = run(swift_program, chosen, "record", short=True)
    args.record.write_text("".join(f"{line}|{answer}\n" for line, answer in zip(chosen, answers)))
print(f"{total} cases, {refusals} refused by Swift, {differences} differences")
raise SystemExit(1 if differences else 0)
