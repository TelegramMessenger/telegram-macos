#!/usr/bin/env python3
import argparse
import math
import os
import random
import struct
import subprocess
import sys
from pathlib import Path

SOURCE = "packages/PlatformServices/Sources/PlatformServices/MorphPlan.swift"
REFERENCE = "3b53fe619ddce5ec8c48c765040d86e6c7234db5"
ODD = [0.0, -0.0, 1.0, -1.0, 0.5, math.inf, -math.inf, math.nan, 1e300, -1e300, 5e-324, 1e-9]

DRIVER = r'''import Foundation

func bits(_ values: [Double]) -> String {
    values.map { $0.isNaN ? " nan" : " " + String($0.bitPattern, radix: 16) }.joined()
}

while let line = readLine() {
    let words = line.split(separator: " ")
    let kind = words[0]
    let numbers: [Double] = words.dropFirst().map { Double(bitPattern: UInt64($0, radix: 16)!) }
    if kind == "s" {
        let spring = MorphSpring(omega: numbers[0], damping: numbers[1])
        let solved = spring.solve(numbers[2], displacement: numbers[3], velocity: numbers[4])
        let settled: Double = spring.settlingTime(displacement: numbers[3], velocity: numbers[4], tolerance: numbers[5])
        print(bits([solved.x, solved.v, settled]))
        continue
    }
    func part(_ at: Int) -> MorphState {
        MorphState(center: CGPoint(x: numbers[at], y: numbers[at + 1]), size: CGSize(width: numbers[at + 2], height: numbers[at + 3]),
                   roundness: numbers[at + 4], openness: numbers[at + 5])
    }
    let rect = CGRect(origin: CGPoint(x: numbers[0], y: numbers[1]), size: CGSize(width: numbers[2], height: numbers[3]))
    let from: MorphState = kind == "r" ? MorphState(rect: rect, cornerRadius: numbers[4], openness: numbers[5]) : part(0)
    let plan = MorphPlan(from: from, to: part(6), velocity: part(12), expanding: numbers[18] > 0)
    let t: Double = numbers[19]
    var out = bits(from.values)
    out += bits([plan.duration])
    out += bits(plan.state(at: t).values)
    out += bits(plan.velocity(at: t).values)
    let shape = plan.state(at: t).rect
    let radius: Double = Double(plan.state(at: t).cornerRadius)
    out += bits([Double(shape.origin.x), Double(shape.origin.y), Double(shape.size.width), Double(shape.size.height), radius])
    let times = plan.times
    out += bits([Double(times.count), times[times.count - 1], times[times.count / 2]])
    print(out)
}
'''


def value(rng, low, high, odd=0.03):
    choice = rng.random()
    if choice < odd:
        return rng.choice(ODD)
    if choice < 0.3:
        return float(rng.randint(int(low), int(high)))
    return rng.uniform(low, high)


def bits(number):
    return format(struct.unpack("<Q", struct.pack("<d", number))[0], "x")


def state(rng):
    return [value(rng, -500, 1500), value(rng, -500, 1500), value(rng, -20, 900), value(rng, -20, 700), value(rng, -0.5, 1.5), value(rng, -0.5, 1.5)]


def case(rng):
    if rng.random() < 0.4:
        damping = rng.choice([rng.uniform(0.05, 1.0), 1.0, 1.0 - 1e-6, 1.0 + 1e-6, rng.uniform(1.0, 3.0), value(rng, 0, 2, 0.3)])
        numbers = [value(rng, 1, 40), damping, value(rng, -1, 3), value(rng, -600, 600, 0.1), value(rng, -2000, 2000, 0.1), value(rng, 0, 1)]
        return " ".join(["s"] + [bits(number) for number in numbers])
    velocity = [0.0] * 6 if rng.random() < 0.5 else [value(rng, -1500, 1500) for _ in range(6)]
    start = state(rng)
    end = list(start) if rng.random() < 0.05 else state(rng)
    numbers = start + end + velocity + [rng.choice([1.0, -1.0]), value(rng, -0.1, 1.5, 0.1)]
    return " ".join([rng.choice(["p", "r"])] + [bits(number) for number in numbers])


def run(program, text):
    done = subprocess.run([str(program)], input=text, capture_output=True, text=True, check=True)
    return done.stdout.splitlines()


def main():
    parser = argparse.ArgumentParser(description="Compare the crate with the Swift source of the app")
    parser.add_argument("out", type=Path, help="directory for build products")
    parser.add_argument("--cases", type=int, default=50_000)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--record", type=Path, help="write cases with Swift's answers to this file")
    args = parser.parse_args()
    if args.cases <= 0:
        parser.error("--cases must be positive")
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    crate = Path(__file__).resolve().parent
    try:
        reference = subprocess.check_output(
            ["git", "show", f"{REFERENCE}:{SOURCE}"],
            cwd=crate,
            env=dict(os.environ, GIT_NO_LAZY_FETCH="1"),
            encoding="utf-8",
        )
    except (OSError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"The Swift reference needs {SOURCE} at {REFERENCE} in local Git history") from error
    (out / "MorphPlan.swift").write_text(reference, encoding="utf-8")
    (out / "main.swift").write_text(DRIVER, encoding="utf-8")
    exe = ".exe" if os.name == "nt" else ""
    swift = out / ("compare-swift" + exe)
    subprocess.run(["swiftc", "-O", "-wmo", out / "MorphPlan.swift", out / "main.swift", "-o", swift], check=True)
    subprocess.run(["cargo", "build", "--quiet", "--release", "--offline", "--locked", "--manifest-path", crate / "Cargo.toml",
                    "--example", "compare", "--target-dir", out / "target"], check=True)
    rust = out / "target" / "release" / "examples" / ("compare" + exe)
    rng = random.Random(args.seed)
    cases = [case(rng) for _ in range(args.cases)]
    text = "".join(line + "\n" for line in cases)
    expected, actual = run(swift, text), run(rust, text)
    if len(expected) != len(cases) or len(actual) != len(cases):
        sys.exit(f"answers: {len(cases)} cases, Swift {len(expected)}, Rust {len(actual)}")
    different = [index for index, pair in enumerate(zip(expected, actual)) if pair[0] != pair[1]]
    for index in different[:3]:
        print(f"case {cases[index]}\n  Swift {expected[index]}\n  Rust  {actual[index]}")
    print(f"{len(cases)} cases, {len(different)} different")
    if args.record and not different:
        args.record.write_text("".join(f"{case}\t{answer}\n" for case, answer in zip(cases, expected)))
    sys.exit(1 if different else 0)


if __name__ == "__main__":
    main()
