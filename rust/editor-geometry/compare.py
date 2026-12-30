#!/usr/bin/env python3
import argparse
import math
import random
import struct
import subprocess
import sys
from pathlib import Path

SOURCE = "packages/RichTextEditorViews/Sources/EditorButtonLayout/ButtonRowLayout.swift"
DRIVER = r'''
import Foundation

func number(_ word: Substring) -> CGFloat { CGFloat(Double(bitPattern: UInt64(word, radix: 16)!)) }
func bits(_ value: CGFloat) -> String { value.isNaN ? "nan" : String(Double(value).bitPattern, radix: 16) }

while let line = readLine() {
    var words = line.split(separator: " ")[...]
    func next() -> Substring { words.removeFirst() }
    if next() == "n" {
        let count = Int(next())!
        let point = CGPoint(x: number(next()), y: number(next()))
        var frames: [CGRect] = []
        for _ in 0..<count {
            let origin = CGPoint(x: number(next()), y: number(next()))
            frames.append(CGRect(origin: origin, size: CGSize(width: number(next()), height: number(next()))))
        }
        print(ButtonRowLayout.nearestIndex(to: point, in: frames) ?? -1)
        continue
    }
    let count = Int(next())!
    let alignments: [ButtonRowLayout.Alignment] = [.justify, .left, .center, .right]
    let alignment = alignments[Int(next())!]
    let isRTL = next() == "1"
    let limit = Int(next())!
    let width = number(next()), height = number(next()), spacing = number(next()), padding = number(next()), minimum = number(next())
    var buttons: [(Bool, CGFloat, CGFloat)] = []
    for _ in 0..<count { buttons.append((next() == "1", number(next()), number(next()))) }
    let layout = ButtonRowLayout(height: height, spacing: spacing, limit: limit, padding: padding, minimumPadding: minimum)
    let result = layout.pack(count: count, alignment: alignment, width: width, isRTL: isRTL,
        style: { (buttons[$0].0, buttons[$0].1) },
        measure: { index, available, inset in
            let wanted = buttons[index].2 + 2 * inset
            return ("\(index):\(bits(available)):\(bits(inset))", available < wanted ? available : wanted, wanted > available)
        })
    var out = bits(result.totalHeight)
    for attachment in result.attachments { out += " " + attachment }
    for frame in result.frames { out += " \(bits(frame.origin.x)) \(bits(frame.origin.y)) \(bits(frame.size.width)) \(bits(frame.size.height))" }
    print(out)
}
'''
ODD = [0.0, -0.0, 1.0, -1.0, 0.5, math.inf, -math.inf, math.nan, 1e300, -1e300, 5e-324, 1e-9]


def value(rng, low, high):
    choice = rng.random()
    if choice < 0.08:
        return rng.choice(ODD)
    if choice < 0.5:
        return float(rng.randint(int(low), int(high)))
    return rng.uniform(low, high)


def bits(number):
    return format(struct.unpack("<Q", struct.pack("<d", number))[0], "x")


def case(rng):
    if rng.random() < 0.3:
        count = rng.randint(0, 9)
        words = ["n", str(count), bits(value(rng, -50, 400)), bits(value(rng, -50, 300))]
        for _ in range(count):
            words += [bits(value(rng, 0, 300)), bits(value(rng, 0, 200)), bits(value(rng, -20, 100)), bits(value(rng, -20, 40))]
        return " ".join(words)
    count = rng.choice([0, 1, 2, 3, 4, 5, 8, 13, 40])
    words = ["p", str(count), str(rng.randint(0, 3)), str(rng.randint(0, 1)), str(rng.randint(0, 9))]
    words += [bits(value(rng, 0, 900)), bits(value(rng, 0, 40)), bits(value(rng, 0, 30)), bits(value(rng, 0, 20)), bits(value(rng, 0, 20))]
    for _ in range(count):
        words += [str(rng.randint(0, 1)), bits(value(rng, 0, 20)), bits(value(rng, 0, 400))]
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
    if args.cases <= 0:
        parser.error("--cases must be positive")
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    crate = Path(__file__).resolve().parent
    source = (crate.parents[1] / SOURCE).read_text()
    (out / "ButtonRowLayout.swift").write_text(source)
    (out / "main.swift").write_text(DRIVER)
    swift = out / "compare-swift"
    subprocess.run(["swiftc", "-O", "-wmo", "-package-name", "Telegram", out / "ButtonRowLayout.swift", out / "main.swift", "-o", swift], check=True)
    subprocess.run(["cargo", "build", "--quiet", "--release", "--offline", "--manifest-path", crate / "Cargo.toml",
                    "--example", "compare", "--target-dir", out / "target"], check=True)
    rust = out / "target" / "release" / "examples" / "compare"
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
