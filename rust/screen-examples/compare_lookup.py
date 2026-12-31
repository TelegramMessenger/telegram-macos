from pathlib import Path
from tempfile import TemporaryDirectory
import argparse
import os
import random
import subprocess

HERE = Path(__file__).resolve().parent
SOURCE = "abe8be161dc45d21a405f7cf8e652b3e75714224:packages/LoomTelegram/Sources/LoomTelegram/ScreenExamplesLookup.swift"
EXE = ".exe" if os.name == "nt" else ""
STAND_INS = """public struct LoomScreenExampleFile {
    public struct Uses { public var shown: [[Int]]; public var more: [Int] }
    public var target: String
    public var screens: [String]
    public var lines: [String]
    public var uses: [String: Uses]
}
public enum LoomScreenExamples { public static func bundledFiles() -> [LoomScreenExampleFile] { [] } }
"""
DRIVER = """import Foundation

let input = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
for part in input.components(separatedBy: "=\\n") where !part.isEmpty {
    var files: [LoomScreenExampleFile] = []
    var queries: [[String]] = []
    for line in part.split(separator: "\\n") {
        let fields = line.split(separator: "\\t", omittingEmptySubsequences: false).map(String.init)
        switch fields[0] {
        case "F": files.append(LoomScreenExampleFile(target: String(files.count), screens: [], lines: [], uses: [:]))
        case "S": files[files.count - 1].screens.append(fields[1])
        case "L": files[files.count - 1].lines.append(fields[1])
        case "U":
            func numbers(_ text: String) -> [Int] { text.split(separator: ",").compactMap { Int($0) } }
            let shown = fields[2].split(separator: ";", omittingEmptySubsequences: false).map { numbers(String($0)) }
            files[files.count - 1].uses[fields[1]] = .init(shown: shown, more: numbers(fields[3]))
        default: queries.append(Array(fields[1...]))
        }
    }
    let index = LoomScreenExampleIndex(files)
    for query in queries {
        let text = query[2].replacingOccurrences(of: "\\\\t", with: "\\t").replacingOccurrences(of: "\\\\n", with: "\\n")
        let found = index.search(text, limit: Int(query[0])!, others: Int(query[1])!)
        let examples = found.examples.map { "\\($0.screen);\\($0.target);\\($0.line);\\($0.text);\\($0.uses);\\($0.key)" }
        print([found.keys.joined(separator: ";"), examples.joined(separator: "~"), found.otherScreens.joined(separator: ";"),
               String(found.screenCount), found.suggestions.joined(separator: ";")].joined(separator: "|"))
    }
}
"""
WORDS = ("Empty", "State", "row", "counter", "transition", "load", "More", "URL", "chat", "navigate", "tap", "x", "ab")


def name(source):
    word = "".join(source.choice(WORDS) for _ in range(source.choice((1, 1, 2, 3))))
    kind = source.randrange(6)
    if kind == 0:
        return "." + word
    if kind == 1:
        return "on " + word
    if kind == 2:
        return word[0].upper() + word[1:]
    if kind == 3:
        return word[0].lower() + word[1:] + "." + source.choice(WORDS)
    if kind == 4:
        return "." + word + ":" + "".join(source.choice(("soft", "Grow", " ", "a", "-")) for _ in range(source.randrange(1, 4)))
    return word


def query(source, keys):
    text = source.choice(keys) if source.randrange(3) else name(source)
    if ":" in text:
        head, tail = text.split(":", 1)
        text = head + '("' + tail[:source.randrange(len(tail) + 1)] + source.choice(('")', '"', "", ")"))
    elif source.randrange(3) == 0:
        text = text.lstrip(".") if source.randrange(2) else text.lower()
    for _ in range(source.choice((0, 0, 0, 1, 2, 3))):
        at = source.choice((0, len(text), source.randrange(len(text) + 1)))
        text = text[:at] + source.choice((" ", "\\t", "\\n", "`", "(", ")", "{", "}", ".", '"', "on ", "_", "Q")) + text[at:]
    return text


def corpus(count, seed):
    source = random.Random(seed)
    for _ in range(count):
        keys = [name(source) for _ in range(source.randrange(1, 40))]
        lines = ["=\n"]
        for file in range(source.randrange(1, 4)):
            screens = source.randrange(1, 12)
            texts = source.randrange(1, 12)
            lines.append("F\n")
            lines += [f"S\tchat.{source.choice(WORDS)}{source.randrange(9)}\n" for _ in range(screens)]
            lines += [f"L\t{'a' * source.randrange(1, 6)}{source.choice(('', '…', ' x', '()'))}\n" for _ in range(texts)]
            for key in sorted({source.choice(keys) for _ in range(source.randrange(1, 25))}):
                shown = ";".join(
                    f"{source.randrange(-1, screens + 1)},{source.randrange(1, 90)},{source.randrange(-1, texts + 1)},{source.randrange(9)}"
                    for _ in range(source.randrange(0, 5)))
                more = ",".join(str(source.randrange(-1, screens + 1)) for _ in range(source.randrange(0, 4)))
                lines.append(f"U\t{key}\t{shown}\t{more}\n")
        lines += [f"Q\t{source.choice((0, 1, 3, 12))}\t{source.choice((0, 2, 40))}\t{query(source, keys)}\n" for _ in range(100)]
        yield "".join(lines)


def recorded():
    names = [f"Empty{letter}" for letter in "ABCDEFGHIJK"]
    lines = ["=\n", "F\n", "S\tchat.list\n", "S\tchat.a\n", "L\ttext\n"]
    lines += [f"U\t{key}\t0,{number},0,1\t\n" for number, key in enumerate(names)]
    lines.append("U\tTie\t0,1,0,1;1,1,0,1\t\n")
    lines += [f"Q\t3\t40\t{text}\n" for text in ("Emp", "Em", "emp.", "EmptyA", "empty", ".emptyb", "Tie")]
    for case in corpus(2, 11):
        rows = case.splitlines(True)
        first = next(number for number, row in enumerate(rows) if row.startswith("Q"))
        lines += rows[:first + 40]
    return "".join(lines)


def replies(program, data, count):
    output = subprocess.run([program], input=data, capture_output=True, check=True).stdout
    if not output.endswith(b"\n"):
        raise SystemExit(f"{program.name}: unterminated lookup reply")
    lines = output.replace(b"\r\n", b"\n")[:-1].split(b"\n")
    if len(lines) != count:
        raise SystemExit(f"{program.name}: expected {count} replies, got {len(lines)}")
    if any(b"\r" in line or not line.strip() for line in lines):
        raise SystemExit(f"{program.name}: incomplete lookup reply")
    return lines


def main():
    parser = argparse.ArgumentParser(description="The screen example lookup of the Swift file and of the crate. Requires Git history through abe8be161.")
    parser.add_argument("--indexes", type=int, default=3000)
    parser.add_argument("--seed", type=int, default=7)
    parser.add_argument("--record", action="store_true", help="write the recorded Swift answers of the tests anew")
    args = parser.parse_args()
    if not args.record and args.indexes <= 0:
        parser.error("--indexes must be positive")
    with TemporaryDirectory() as scratch:
        directory = Path(scratch).resolve()
        subprocess.run(["cargo", "build", "--release", "--locked", "--target-dir", directory / "target",
                        "-p", "telegram-screen-examples", "--example", "lookup"], cwd=HERE, check=True)
        rust = directory / "target" / "release" / "examples" / ("lookup" + EXE)
        (directory / "StandIns.swift").write_text(STAND_INS, encoding="utf-8")
        (directory / "main.swift").write_text(DRIVER, encoding="utf-8")
        swift = directory / ("reference" + EXE)
        source = directory / "ScreenExamplesLookup.swift"
        source.write_bytes(subprocess.check_output(["git", "show", SOURCE], cwd=HERE))
        subprocess.run(["swiftc", "-O", "-wmo", "main.swift", "StandIns.swift", source, "-o", swift],
                       cwd=directory, check=True)
        data = (recorded() if args.record else "".join(corpus(args.indexes, args.seed))).encode()
        count = data.count(b"\nQ\t")
        if not count:
            raise SystemExit("no lookup queries")
        a, b = replies(swift, data, count), replies(rust, data, count)
        if a != b:
            index = next(i for i, (x, y) in enumerate(zip(a, b)) if x != y)
            raise SystemExit(f"different at query {index} of {count}:\n{a[index]}\n{b[index]}")
        if args.record:
            (HERE / "tests" / "swift_queries.txt").write_bytes(data)
            (HERE / "tests" / "swift_answers.txt").write_bytes(b"\n".join(a) + b"\n")
            return
        found = sum(1 for line in a if not line.startswith(b"|"))
        suggested = sum(1 for line in a if line.startswith(b"|") and not line.endswith(b"|"))
        print(f"seed {args.seed}: {len(a):,} queries, {found:,} with a key, {suggested:,} with suggestions, all the same")


if __name__ == "__main__":
    main()
