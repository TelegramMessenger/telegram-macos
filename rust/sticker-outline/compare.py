#!/usr/bin/env python3
"""compare.py OUT compares pictures with the last Swift-only StickerOutline. Requires abe8be161 in local Git history."""
import argparse
import pathlib
import random
import subprocess

HERE = pathlib.Path(__file__).resolve().parent
SOURCE = (
    "abe8be161dc45d21a405f7cf8e652b3e75714224:"
    "packages/WalletUI/Sources/WalletUI/Portable/StickerOutline.swift"
)

DRIVER = r'''
while let line = readLine() {
    let parts = line.split(separator: " ", omittingEmptySubsequences: false)
    let side = Int(parts[0])!
    let digits = Array(parts[1].utf8)
    var rgba = Data(capacity: digits.count * 2)
    for at in stride(from: 0, to: digits.count, by: 2) {
        rgba.append(contentsOf: [0, 0, 0, UInt8(String(decoding: digits[at ..< at + 2], as: UTF8.self), radix: 16)!])
    }
    if let points = StickerOutline.trace(rgba, side: side) {
        print(points.map { String(format: "%016llx%016llx;", Double($0.x).bitPattern, Double($0.y).bitPattern) }.joined())
    } else {
        print("-")
    }
}
'''


def picture(rng):
    side = rng.choice([1, 2, 3, 4, 5, 8, 12, 16, 24, 32] * 12 + [64] * 4 + [128, 256])
    kind = rng.randrange(4)
    values = [0, rng.randrange(1, 256), 255]
    if kind == 0:
        density = rng.random()
        alpha = [rng.choice(values[1:]) if rng.random() < density else 0 for _ in range(side * side)]
    elif kind == 1:
        alpha = [rng.randrange(256) for _ in range(side * side)]
    else:
        alpha = [0] * (side * side)
        for _ in range(rng.randrange(1, 7)):
            cx, cy, r = rng.randrange(side), rng.randrange(side), rng.randrange(1, side // 2 + 2)
            value = rng.choice(values)
            for y in range(max(0, cy - r), min(side, cy + r + 1)):
                for x in range(max(0, cx - r), min(side, cx + r + 1)):
                    if kind == 2 and (x - cx) ** 2 + (y - cy) ** 2 > r * r:
                        continue
                    alpha[y * side + x] = value
    if rng.random() < 0.02:
        return f"{side} {bytes(alpha[:-1]).hex()}"
    return f"{side} {bytes(alpha).hex()}"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=pathlib.Path)
    parser.add_argument("--count", type=int, default=100000)
    parser.add_argument("--seed", type=int, default=1)
    args = parser.parse_args()
    if args.count <= 0:
        parser.error("--count must be positive")
    args.out.mkdir(parents=True, exist_ok=True)
    rng = random.Random(args.seed)
    inputs = [picture(rng) for _ in range(args.count)]
    lines = "".join(line + "\n" for line in inputs)
    source = subprocess.check_output(["git", "show", SOURCE], cwd=HERE, encoding="utf-8")
    (args.out / "main.swift").write_text(source + DRIVER, encoding="utf-8")
    subprocess.run(["swiftc", "-O", "main.swift", "-o", "swift-answers"], cwd=args.out, check=True)
    theirs = subprocess.run([args.out.resolve() / "swift-answers"], input=lines, capture_output=True, text=True, check=True)
    ours = subprocess.run(["cargo", "run", "--release", "-q", "--example", "answers"], cwd=HERE, input=lines,
                          capture_output=True, text=True, check=True)
    if not theirs.stdout.endswith("\n") or not ours.stdout.endswith("\n"):
        raise SystemExit("missing final newline in Swift or Rust comparison replies")
    theirs, ours = theirs.stdout.split("\n")[:-1], ours.stdout.split("\n")[:-1]
    different = [at for at, pair in enumerate(zip(theirs, ours)) if pair[0] != pair[1]]
    for at in different[:5]:
        print(inputs[at][:200], "\n  Swift", theirs[at][:200], "\n  Rust ", ours[at][:200])
    empty = sum(line == "-" for line in theirs)
    print(f"{len(inputs)} pictures ({len(inputs) - empty} with an outline, {empty} without): {len(different)} differences")
    raise SystemExit(bool(different) or not len(theirs) == len(ours) == len(inputs))


if __name__ == "__main__":
    main()
