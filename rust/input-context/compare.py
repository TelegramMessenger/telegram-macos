#!/usr/bin/env python3
"""The Swift sources of the app beside the crate on the same lines: compare.py OUT [--count N] [--seed N] [--record | --time | --app-classes]"""
import argparse
import os
import random
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument("out", type=Path)
parser.add_argument("--count", type=int, default=300_000)
parser.add_argument("--seed", type=int, default=1)
mode = parser.add_mutually_exclusive_group()
mode.add_argument("--record", action="store_true", help="write tests/classes.txt and tests/swift.txt after all answers agree")
mode.add_argument("--time", action="store_true", help="only time it, Swift and Rust in turns")
mode.add_argument("--app-classes", action="store_true", help="compare Swift with Rust using the app's embedded tests/classes.txt")
args = parser.parse_args()
crate = Path(__file__).resolve().parent
packages = crate.parents[1] / "packages"
rules = packages / "ChatCore/Sources/ChatMessageRules"
out = args.out.resolve()
classes_fixture = crate / "tests/classes.txt"
swift_fixture = crate / "tests/swift.txt"
if args.app_classes and not classes_fixture.is_file():
    parser.error(f"--app-classes requires {classes_fixture}")
for report in (out / "classes.txt", out / "differences.txt"):
    if report.exists() and any(fixture.exists() and report.samefile(fixture) for fixture in (classes_fixture, swift_fixture)):
        parser.error(f"{report} would overwrite an input context fixture")
out.mkdir(parents=True, exist_ok=True)

DRIVER = r"""
import ChatMessageRules
import Foundation

func text(_ word: Substring) -> String {
    var bytes: [UInt8] = []
    var index = word.startIndex
    while index < word.endIndex, word != "-" {
        let next = word.index(index, offsetBy: 2)
        bytes.append(UInt8(word[index ..< next], radix: 16)!)
        index = next
    }
    return String(decoding: bytes, as: UTF8.self)
}

if CommandLine.arguments.contains("classes") {
    let sets: [(UInt32, (Unicode.Scalar) -> Bool)] = [
        (0x80, { CharacterSet.letters.contains($0) }), (0x80, { CharacterSet.alphanumerics.contains($0) }),
        (0x80, { !("_" + String($0)).contains("_") }),
    ]
    for (first, has) in sets {
        var ranges: [(UInt32, UInt32)] = []
        for value in first ... 0x10FFFF {
            guard let scalar = Unicode.Scalar(value), has(scalar) else { continue }
            if let last = ranges.last, last.1 + 1 == value { ranges[ranges.count - 1].1 = value } else { ranges.append((value, value)) }
        }
        print(ranges.map { String($0.0, radix: 16) + "-" + String($0.1, radix: 16) }.joined(separator: ","))
    }
    exit(0)
}

while let line = readLine() {
    let words = line.split(separator: " ")
    let input = text(words[0])
    let selection = Int(words[1])! ..< Int(words[2])!
    let context = words[3] == "1"
    if CommandLine.arguments.contains("time") {
        var sum = 0
        let count = input.utf8.count < 10_000 ? 200 : 20
        let copies = (0 ..< count).map { _ in String(decoding: Array(input.utf8), as: UTF8.self) }
        let taken = ContinuousClock().measure {
            for copy in copies {
                sum &+= textInputContextQueryRangeAndType(in: copy, selection: selection, includeContext: context) == nil ? 1 : 2
            }
        }
        precondition(sum > 0)
        print(String(format: "%.2f us", (Double(taken.components.seconds) + Double(taken.components.attoseconds) / 1e18) * 1e6 / Double(count)))
        continue
    }
    var answer = "nil"
    if let found = textInputContextQueryRangeAndType(in: input, selection: selection, includeContext: context) {
        let place = { (index: String.Index) in input.utf8.distance(from: input.startIndex, to: index) }
        let query = found.2.map { "\(place($0.lowerBound))-\(place($0.upperBound))" } ?? "-"
        answer = "\(found.1.rawValue) \(place(found.0.lowerBound))-\(place(found.0.upperBound)) \(query)"
    }
    print("\(answer) \(hasNonLetterCharacter(input) ? 1 : 0)")
}
"""


def build_swift():
    strings = (packages / "Strings/Sources/Strings/Strings.swift").read_text()
    start = strings.index("public extension Sequence where Element == UnicodeScalar")
    end = strings.index("    static var ZeroWidthJoiner")
    end = strings.index("\n}\n", end) + 3
    one_glyph = "public extension String { var isSingleEmoji: Bool { unicodeScalars.contains(where: \\.isEmoji) && unicodeScalars.count <= 2 } }\n"
    swift_reference = "88ef27b30:packages/ChatCore/Sources/ChatMessageRules/"
    for name in ("ChatInterfaceInputContext.swift", "TelegramCommandAutocomplete.swift"):
        text = subprocess.check_output(["git", "show", swift_reference + name], cwd=crate).decode("utf-8")
        (out / name).write_text(text, encoding="utf-8")
    (out / "Strings.swift").write_text("import Foundation\n" + one_glyph + strings[start:end], encoding="utf-8")
    (out / "main.swift").write_text(DRIVER, encoding="utf-8")
    flags = ["-O", "-wmo", "-package-name", "compare", "-module-cache-path", out / "modules", "-I", out]
    swiftc = os.environ.get("SWIFTC", "swiftc")
    modules = {"Strings": [out / "Strings.swift"],
               "ChatMessageRules": [out / "ChatInterfaceInputContext.swift", out / "TelegramCommandAutocomplete.swift"]}
    for name, sources in modules.items():
        subprocess.run([swiftc, *flags, "-parse-as-library", "-module-name", name, "-emit-module", "-emit-module-path", out / f"{name}.swiftmodule",
                        "-emit-object", "-o", out / f"{name}.o", *sources], check=True, cwd=out)
    exe = ".exe" if os.name == "nt" else ""
    program = out / ("swift-reference" + exe)
    subprocess.run([swiftc, *flags, out / "main.swift", *[out / f"{name}.o" for name in modules], "-o", program], check=True, cwd=out)
    return program


def build_rust():
    env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"), RUSTFLAGS="-C overflow-checks=on")
    if args.time:
        del env["RUSTFLAGS"]
    subprocess.run(["cargo", "build", "--release", "--offline", "--manifest-path", crate / "Cargo.toml", "--example", "compare"], env=env, check=True)
    exe = ".exe" if os.name == "nt" else ""
    return out / ("target/release/examples/compare" + exe)


rng = random.Random(args.seed)
PIECES = ["@", "#", "/", ":", "_", " ", "  ", "\n", "\r", "\r\n", "\t", ".", ",", "-", "a", "b", "z", "A", "Z", "0", "9", "hello", "john", "user_1", "start",
          "привет", "ы", "\u00e9", "e\u0301", "\u0301", "\u200d", "\u200c", "\ufe0f", "\u20e3", "\U0001f600", "\U0001f468", "\U0001f469", "\U0001f3fd",
          "\u2764", "\u2764\ufe0f", "\U0001f1fa", "\U0001f1f8", "\u1100", "\u1161", "\u11a8", "\uac00", "\u0915", "\u094d", "\u093f", "\u0600", "\u00a0", "\u3000",
          "\u2028", "\u212a", "\uff41", "\uff20", "\u0663", "\u00b3", "\u2163", "\u4e2d", "\u00df", "\u037e", "\x00", "\x7f", "\u00a9", "\u2603", "\U000e0067",
          "\U0001f3f4", "\u0e01", "\u0e31", "\u0e33", "\u110bd", "\U0001d7d9"]


def units(text):
    return len(text.encode("utf-16-le")) // 2


def line(text, lower=None, upper=None, context=None):
    size = units(text)
    if lower is None:
        lower = size if rng.random() < 0.6 else rng.randrange(-1, size + 2)
    if upper is None:
        upper = lower if rng.random() < 0.8 else lower + rng.choice([1, 2, 2, 4, 5, 8, 100])
    context = rng.choice("01") if context is None else context
    return f"{text.encode().hex() or '-'} {lower} {max(lower, upper)} {context}"


def random_line():
    alphabet = PIECES if rng.random() < 0.7 else rng.sample(PIECES, 4)
    text = "".join(rng.choice(alphabet) for _ in range(rng.choice([0, 1, 2, 3, 4, 6, 9, 14, 25, 45, 120])))
    if rng.random() < 0.25:
        text = rng.choice("@#/:") + text
    return line(text)


def every_scalar():
    lines = []
    for value in range(0x20, 0x110000):
        if 0xD800 <= value < 0xE000 or 0x40000 <= value < 0xE0000 or value >= 0xF0000 and value % 101:
            continue
        sign = chr(value)
        lines.append(line("x #" + sign, context="0", upper=None))
        lines.append(line(":" + sign, context="0"))
        lines.append(line(":_" + sign, context="0"))
        lines.append(line(":a" + sign + "_", context="0"))
    return lines


def timed_cases():
    word, long_word = "привет", "a" * (1 << 20)
    english, hindi, accents = "plain words of a message " * 162, "\u0928\u092e\u0938\u094d\u0924\u0947 \u0926\u0941\u0928\u093f\u092f\u093e " * 20, "hi " + "\u00e9" * 2000
    under = ":" + "a_" * (1 << 20)
    return [line("plain words " * 7 + "letters", context="0", lower=91, upper=91), line(english, units(english), units(english), "0"),
            line(hindi, units(hindi), units(hindi), "0"), line(accents, 2003, 2003, "0"), line(under, units(under), units(under), "0"), line("hello @jo", 9, 9, "1"), line("Как дела, " + word + " :smi", context="1"), line(long_word, 1 << 20, 1 << 20, "0"),
            line("@" + long_word, (1 << 20) + 1, (1 << 20) + 1, "1"), line("текст и слова " * 75_000 + "@name", context="0")]


def run(program, lines, *words):
    output = subprocess.run([program, *words], input="".join(item + "\n" for item in lines), capture_output=True, text=True, check=True).stdout
    answers = output.splitlines()
    if len(answers) != len(lines):
        raise SystemExit(f"{program}: expected {len(lines)} answers, got {len(answers)}")
    if output and not output.endswith("\n"):
        raise SystemExit(f"{program}: unterminated last answer")
    return answers


swift = build_swift()
rust = build_rust()
if args.app_classes:
    os.environ.pop("CLASSES", None)
    (out / "classes.txt").write_bytes(classes_fixture.read_bytes())
    print(f"Rust uses the app classes embedded from {classes_fixture}")
else:
    classes = subprocess.run([swift, "classes"], capture_output=True, text=True, check=True).stdout
    (out / "classes.txt").write_text(classes)
    os.environ["CLASSES"] = str(out / "classes.txt")
if args.time:
    for turn in range(3):
        for name, program in (("swift", swift), ("rust", rust)):
            print(f"{name}: {', '.join(run(program, timed_cases(), 'time'))}")
    raise SystemExit
lines = []
if args.record:
    for count in range(17, 24):
        for start in ("#", "x @", "x :", "/", "x #"):
            for letter in ("a", "\u00e9", "\u044b"):
                lines.append(line(start + letter * count, context="0", upper=None, lower=units(start) + count))
    for text in ("x :/a", "x :/", ":/a", "x ::a", "x :#", "x : ", "x :a", "x :\u00e9", "a :\U0001f600"):
        lines.append(line(text, units(text), units(text), "0"))
    for text in ("x : y", "x :+", "x :", "x :y", "x :\u00e9 y"):
        lines.append(line(text, 3, 3, "0"))
    while len(lines) < 450:
        item = random_line()
        if len(item) < 200:
            lines.append(item)
fixture_count = len(lines)
lines.extend(every_scalar())
lines.extend(random_line() for _ in range(args.count))
answers = run(swift, lines)
differences = [(a, x, y) for a, x, y in zip(lines, answers, run(rust, lines)) if x != y]
differences.sort(key=lambda item: len(item[0]))
(out / "differences.txt").write_text("".join(f"{a}\n  swift {x}\n  rust  {y}\n" for a, x, y in differences))
for a, x, y in differences[:12]:
    print(f"{a}\n  swift {x}\n  rust  {y}")
print(f"{len(lines)} inputs, {len(differences)} differences")
if differences:
    raise SystemExit(1)
if args.record:
    recording = "".join(f"{lines[i]}\t{answers[i]}\n" for i in range(fixture_count))
    classes_fixture.write_text(classes)
    swift_fixture.write_text(recording)
