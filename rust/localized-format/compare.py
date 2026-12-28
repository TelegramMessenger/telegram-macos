#!/usr/bin/env python3
"""Compares this crate with the last Swift formatter. Requires Git history through abe8be161.

python3 compare.py [--cases 200000] [--seed 1] [--bench] [--record]
"""

import argparse
import os
import random
import re
import subprocess
import tempfile
import unicodedata
from pathlib import Path

HERE = Path(__file__).resolve().parent
SOURCE = "abe8be161dc45d21a405f7cf8e652b3e75714224:packages/Localization/Sources/Localization/LocalizableExtension.swift"
NAMES = [
    "public final class LocalizedTextRecorder",
    "private func argumentText",
    "@available(macOS 26.0, *)\nprivate func applyInlineArguments",
    "private func sharedArguments",
    "internal func applyArguments",
    "private func applyCachedArguments",
    "private let argumentRegex",
    "private struct ArgumentSlot",
    "private func simpleArgumentRanges",
    "private func argumentLayout",
    "internal func scanArgumentRanges",
]
ONE_LINE = ["private let argumentLayoutLock", "private var argumentLayoutCache", "private var largeArgumentLayouts",
            "private var largeArgumentLayoutBytes"]

HARNESS = r'''
func plain(_ hex: Substring) -> String {
    var bytes: [UInt8] = []
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        bytes.append(UInt8(hex[index..<next], radix: 16)!)
        index = next
    }
    return String(decoding: bytes, as: UTF8.self)
}
let bench = CommandLine.arguments.contains("bench")
while let line = readLine() {
    let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
    let format = plain(fields[0])
    let args: [CVarArg] = fields[1].split(separator: ",").map { plain($0.dropFirst()) }
    let recorder = LocalizedTextRecorder(value: plain(fields[2]))
    if bench {
        let reps = max(1, 2_000_000 / (format.utf8.count + 40))
        var times: [Double] = []
        var total = 0
        for _ in 0..<15 {
            let start = DispatchTime.now().uptimeNanoseconds
            for _ in 0..<reps { total &+= applyArguments(format, args, capture: recorder).utf8.count }
            times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / Double(reps) / 1000)
        }
        times.sort()
        if total >= 0 { print(String(format: "%.3f", times[7])) }
        continue
    }
    let result = applyArguments(format, args, capture: recorder)
    let text = result.utf8.map { byte in (byte < 16 ? "0" : "") + String(byte, radix: 16) }.joined()
    let range = recorder.range.map { "\($0.location)+\($0.length)" } ?? "-"
    print(text + "\t" + range)
}
'''


def swift_source():
    lines = subprocess.check_output(["git", "show", SOURCE], cwd=HERE, encoding="utf-8").split("\n")

    def block(name):
        parts = name.split("\n")
        start = next(i for i in range(len(lines)) if lines[i].startswith(parts[-1]))
        if parts[-1].startswith("private let argumentRegex"):
            return lines[start]
        end = next(i for i in range(start + 1, len(lines)) if lines[i] == "}")
        return "\n".join(parts[:-1] + lines[start:end + 1])

    single = [next(line for line in lines if line.startswith(name)) for name in ONE_LINE]
    return "\n".join(["import Foundation"] + single + [block(name) for name in NAMES]) + HARNESS


PLACEHOLDER = re.compile(r"%(?:\d+\$)?[0-9]%(?:\d+\$)?[@df]|%(?:\d+\$)?[@df]")


def cuts_a_character(text):
    """A format with one placeholder, followed by a mark that joins its last letter, on Foundation's path: the app's
    String.replaceSubrange then leaves the letter in the result. This crate replaces the whole placeholder."""
    found = list(PLACEHOLDER.finditer(text))
    if len(found) != 1 or found[0].end() == len(text):
        return False
    after = text[found[0].end()]
    return after == "\u200d" or unicodedata.category(after).startswith("M")


PIECES = ["%", "%", "%", "%@", "%d", "%f", "%1$@", "%2$@", "%3$d", "%%", "$", "0", "1", "2", "9", "10", "@", "d", "f",
          " ", "a", "x", "é", "Я", "漢", "👋", "\u0301", "\u200d", "٣", "𝟙", "１", "💡", ".", "%10$@", "%0$@",
          "99999999999999999999$", "123456789012$"]
VALUES = ["", "A", "Anna", "Zoë", "Zoe\u0308", "\u00e9", "e\u0301", "👨🏽‍🎤", "12", "%@", "\u0301", "Борис"]


def made(count, seed):
    rng = random.Random(seed)
    for case in range(count):
        size = rng.choice([1, 2, 4, 8, 12, 20, 40]) if case % 2000 else 600
        text = "".join(rng.choice(PIECES) for _ in range(rng.randint(0, size)))
        args = [rng.choice(VALUES) for _ in range(rng.choice([0, 1, 1, 2, 2, 3, 4, 8, 9, 10]))]
        yield text, args, rng.choice(VALUES)


def every_scalar():
    for code in range(1, 0x110000):
        if 0xD800 <= code < 0xE000 or code in (10, 13):
            continue
        letter = chr(code)
        yield f"%{letter}$@ %1$@ %{letter} %10$@", ["A", "Anna"], "Anna"


def lines_of(cases):
    return "".join(
        "{}\t{}\t{}\n".format(text.encode().hex(), ",".join("x" + a.encode().hex() for a in args), value.encode().hex())
        for text, args, value in cases
    )


def run(command, text):
    return subprocess.run(command, input=text, capture_output=True, text=True, check=True).stdout


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--cases", type=int, default=200000)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--bench", action="store_true")
    parser.add_argument("--record", action="store_true")
    options = parser.parse_args()
    with tempfile.TemporaryDirectory() as folder:
        source = Path(folder) / "main.swift"
        source.write_text(swift_source(), encoding="utf-8")
        swift = str(Path(folder) / "swift-format")
        subprocess.run(["swiftc", "-O", str(source), "-o", swift], check=True)
        subprocess.run(["cargo", "build", "--release", "--offline", "-p", "telegram-localized-format",
                        "--example", "format_diff"], cwd=HERE, check=True)
        target = Path(os.environ.get("CARGO_TARGET_DIR", HERE.parent / "target"))
        rust = str(target / "release/examples/format_diff")
        if options.bench:
            small = [("Sent messages will be deleted soon.", [], ""), ("%@ added you to the group", ["Anna"], "Anna"),
                     ("%1$@ added %2$@ to the group", ["Anna", "Boris"], "Boris"),
                     ("%2$@ was added by %1$@", ["Anna", "Boris"], "Anna"),
                     ("%1$@ добавил %2$@ в «%3$@», участников: %4$d", ["Анна", "Борис", "Работа", "12"], "Анна"),
                     ("Some words of a long text %@ and more. " * 12, ["Anna"] * 12, "Anna"),
                     ("Words of a long text of the terms. " * 120 + "%@", ["Anna"], "Anna"),
                     ("Words of a long text of the terms. " * 120, [], "")]
            text = lines_of(small)
            for (form, args, _), a, b in zip(small, run([swift, "bench"], text).split(),
                                             run([rust, "bench"], text).split()):
                print(f"{len(form.encode()):5} bytes, {len(args):2} arguments: Swift {a} us, Rust {b} us")
            return
        cases = list(made(options.cases, options.seed))
        for name, group in (("random", cases), ("every scalar", list(every_scalar()))):
            text = lines_of(group)
            expected, found = run([swift], text).split("\n"), run([rust], text).split("\n")
            unequal = [i for i, (a, b) in enumerate(zip(expected, found)) if a != b]
            differences = [i for i in unequal if not cuts_a_character(group[i][0])]
            if differences or len(expected) != len(found):
                first = differences[0] if differences else 0
                raise SystemExit(f"{name}: {len(differences)} differ, first {group[first]!r}: "
                                 f"Swift {expected[first]} Rust {found[first]}")
            print(f"{name}: {len(group)} cases, 0 differences"
                  + (f" beside {len(unequal)} where the app leaves a letter of the placeholder" if unequal else ""))
        if options.record:
            chosen = [case for case in cases[1:401:5] if not cuts_a_character(case[0])]
            answers = run([swift], lines_of(chosen)).split("\n")
            record = "".join(f"{case}\t{answer}\n" for case, answer in zip(lines_of(chosen).splitlines(), answers))
            (HERE / "tests/swift.txt").write_text(record, encoding="utf-8")


if __name__ == "__main__":
    main()
