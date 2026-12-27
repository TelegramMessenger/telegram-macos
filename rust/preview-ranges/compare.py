#!/usr/bin/env python3
import argparse
import random
import subprocess
import sys
from pathlib import Path

SOURCE = "packages/ChatModeTypes/Sources/PreviewRanges/PreviewRanges.swift"
LETTERS = ["a", "b", " ", "\n", "é", "ש", "中", "😀", "👩🏽‍💻", "\u0304", "\U0001d167", "\ufffc"]
HUGE = [2**63 - 1, -2**63, 2**62, -5, -1]


def word(rng, most):
    text = "".join(rng.choice(LETTERS) for _ in range(rng.randint(0, most)))
    return "x" + text.encode("utf-16-be").hex()


def pair(rng, units):
    location = rng.randint(-3, units + 3) if rng.random() < 0.95 else rng.choice(HUGE)
    length = rng.randint(-2, units // 2 + 3) if rng.random() < 0.95 else rng.choice(HUGE)
    return [str(location), str(length)]


def case(rng):
    source = word(rng, rng.choice([0, 3, 8, 20, 60]))
    units = (len(source) - 1) // 4
    count = rng.randint(0, 6)
    ranges = [pair(rng, units) for _ in range(count)]
    if rng.random() < 0.6:
        ranges.sort(key=lambda item: int(item[0]))
    kind = rng.choice(["r", "e"])
    if kind == "e":
        ranges.reverse()
    words = [kind, source, str(count)]
    for item in ranges:
        words += item + [word(rng, 4)]
    marks = rng.randint(0, 5)
    words.append(str(marks))
    for _ in range(marks):
        words += pair(rng, units)
    return " ".join(words)


def run(program, text):
    done = subprocess.run([str(program)], input=text, capture_output=True, text=True, check=True)
    return done.stdout.splitlines()


def main():
    parser = argparse.ArgumentParser(description="Compare the crate with the Swift source of the app")
    parser.add_argument("out", type=Path, help="directory for build products")
    parser.add_argument("--cases", type=int, default=100_000)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--record", type=Path, help="write cases with Swift's answers to this file")
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    crate = Path(__file__).resolve().parent
    (out / "PreviewRanges.swift").write_text((crate.parents[1] / SOURCE).read_text())
    (out / "main.swift").write_text((crate / "compare.swift").read_text())
    swift = out / "compare-swift"
    subprocess.run(["swiftc", "-O", "-wmo", "-package-name", "Telegram", out / "PreviewRanges.swift", out / "main.swift", "-o", swift], check=True)
    subprocess.run(["cargo", "build", "--quiet", "--release", "--offline", "--manifest-path", crate / "Cargo.toml",
                    "--example", "compare", "--target-dir", out / "target"], check=True)
    rust = out / "target" / "release" / "examples" / "compare"
    rng = random.Random(args.seed)
    cases = [case(rng) for _ in range(args.cases)]
    text = "".join(line + "\n" for line in cases)
    expected, actual = run(swift, text), run(rust, text)
    if len(expected) != len(cases) or len(actual) != len(cases):
        sys.exit(f"answers: {len(cases)} cases, Swift {len(expected)}, Rust {len(actual)}")
    if args.record:
        args.record.write_text("".join(f"{case}\t{answer}\n" for case, answer in zip(cases, expected)))
    different = [index for index, pair_of in enumerate(zip(expected, actual)) if pair_of[0] != pair_of[1]]
    for index in different[:3]:
        print(f"case {cases[index]}\n  Swift {expected[index]}\n  Rust  {actual[index]}")
    print(f"{len(cases)} cases, {len(different)} different")
    sys.exit(1 if different else 0)


if __name__ == "__main__":
    main()
