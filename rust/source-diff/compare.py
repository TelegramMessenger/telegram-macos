import argparse
import os
import random
import struct
import subprocess
import sys
import unicodedata
from pathlib import Path

parser = argparse.ArgumentParser(description="Compare the Rust crate with the Swift code on the same inputs, byte for byte.")
parser.add_argument("out", type=Path, help="directory for build products and the inputs")
parser.add_argument("--count", type=int, default=100_000, help="number of random inputs")
parser.add_argument("--seed", type=int, default=1)
args = parser.parse_args()
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
source = crate.parents[1] / "packages/LoomPlugins/Sources/LoomPluginsCore/PluginSourceDiff.swift"

DRIVER = r'''
import Foundation
public enum LoomPluginPackage { static let unsignedMembers: Set<String> = ["signature.json", "integrity.sha256"] }
@main enum Compare {
    static func main() {
        let bytes = [UInt8](FileHandle.standardInput.readDataToEndOfFile())
        var at = 0
        func number() -> Int { defer { at += 4 }; return (0 ..< 4).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) } }
        func blob() -> [UInt8] { let count = number(); defer { at += count }; return Array(bytes[at ..< at + count]) }
        func files() -> [String: Data] {
            var files: [String: Data] = [:]
            for _ in 0 ..< number() { let path = String(decoding: blob(), as: UTF8.self); files[path] = Data(blob()) }
            return files
        }
        var output = Data()
        while at < bytes.count {
            let old = files(), new = files()
            let answer = Data(LoomPluginSourceDiff.unified(from: old, to: new).utf8)
            var length = UInt32(answer.count).littleEndian
            withUnsafeBytes(of: &length) { output.append(contentsOf: $0) }
            output.append(answer)
        }
        FileHandle.standardOutput.write(output)
    }
}
'''

PATHS = ["documents/main.loom", "documents/Main.loom", "documents/a-b.loom", "documents/a.loom", "documents/a/b.loom",
         "l10n/en.json", "plugin.json", "signature.json", "integrity.sha256", "assets/i.png", "assets", "Assets/i.png", "a"]
LINES = ["", "a", "b", "c", "d", "let x = 1", " ", "\t", "\r", "x\r", "\r\r", "}", "é", "e\u0301", "\u0301", "a\u0301",
         "K", "\u212a", "Å", "\u212b", "A\u030a", "q\u0307\u0323", "q\u0323\u0307", "\uac01", "\u1100\u1161\u11a8",
         "\u200d", "\u200dx", "\ufeff", "\ufeffa", "\u0600", "\U0001f600", "€", "\u2028", "\u0085", "\x0b", "\x0c",
         "\x00", "\u0958", "\u0915\u093c", "\u0344", "\u0308\u0301", "\U000105c9", "\U000105d2\u0307", "\U000105e4", "\U000105da\u0307"]

rng = random.Random(args.seed)


def pack(old, new):
    data = bytearray()
    for files in (old, new):
        data += struct.pack("<I", len(files))
        for path, content in files.items():
            name = path.encode()
            data += struct.pack("<I", len(name)) + name + struct.pack("<I", len(content)) + content
    return bytes(data)


def text(lines, ending="\n", last=""):
    return (ending.join(lines) + last).encode()


def content():
    pool = rng.sample(LINES, rng.randrange(1, 8))
    lines = [rng.choice(pool) for _ in range(rng.choice([0, 1, 2, 3, 5, 9, 20, 40]))]
    return text(lines, rng.choice(["\n", "\n", "\n", "\r\n", "\r"]), rng.choice(["", "", "\n", "\r\n", "\r"]))


def changed(data):
    lines = data.decode().split("\n")
    for _ in range(rng.choice([1, 1, 2, 3, 8])):
        place = rng.randrange(len(lines) + 1)
        what = rng.randrange(4)
        if what == 0:
            lines.insert(place, rng.choice(LINES))
        elif what == 1:
            del lines[place:place + rng.randrange(1, 4)]
        elif what == 2 and place < len(lines):
            lines[place] = rng.choice(LINES)
        else:
            lines[place:place] = lines[: rng.randrange(1, 5)]
    return "\n".join(lines).encode()


def damaged(data):
    data = bytearray(data)
    for _ in range(rng.choice([1, 2, 5])):
        place = rng.randrange(len(data) + 1)
        data[place:place + rng.randrange(2)] = rng.choice(
            [b"\xff", b"\x80", b"\xc0\xaf", b"\xed\xa0\x80", b"\xf4\x90\x80\x80", b"\xc3", b"\xef\xbb\xbf", b"\n", b"\0"])
    return bytes(data[: rng.randrange(len(data) + 1)] if rng.random() < 0.2 else data)


def random_case():
    old, new = {}, {}
    for path in rng.sample(PATHS, rng.choice([1, 1, 1, 2, 3, 6])):
        first = content()
        second = changed(first) if rng.random() < 0.7 else content()
        if rng.random() < 0.08:
            first = damaged(first)
        if rng.random() < 0.08:
            second = damaged(second)
        kind = rng.random()
        if kind < 0.85:
            old[path], new[path] = first, second
        elif kind < 0.9:
            old[path] = first
        elif kind < 0.95:
            new[path] = second
        else:
            old[path] = new[path] = first
    return pack(old, new)


def numbered(word, count):
    return [f"{word} {number}" for number in range(count)]


def extreme_cases():
    main = "documents/main.loom"
    one = lambda old, new: pack({main: old}, {main: new})
    apart = {chr(c): unicodedata.normalize("NFD", chr(c)) for c in range(0x110000) if not 0xd800 <= c < 0xe000}
    apart = {letter: parts for letter, parts in apart.items() if parts != letter}
    for letter, parts in [(0x105c9, [0x105d2, 0x307]), (0x105e4, [0x105da, 0x307]), (0x11383, [0x11382, 0x113c9]),
                          (0x11385, [0x11384, 0x113bb]), (0x1138e, [0x1138b, 0x113c2]), (0x11391, [0x11390, 0x113c9]),
                          (0x113c5, [0x113c2, 0x113c2]), (0x113c7, [0x113c2, 0x113b8]), (0x113c8, [0x113c2, 0x113c9]),
                          (0x16121, [0x1611e, 0x1611e]), (0x16d68, [0x16d67, 0x16d67]), (0x16d69, [0x16d63, 0x16d67]),
                          (0x16d6a, [0x16d63, 0x16d67, 0x16d67])]:
        apart[chr(letter)] = "".join(map(chr, parts))
    letters = list(apart)
    for start in range(0, len(letters), 500):
        some = letters[start:start + 500]
        yield one(text(["<", *some, ">"]), text(["[", *(apart[letter] for letter in some), "]"]))
        for mark in ("\u0323", "\u0301"):
            yield one(text(["<", *(letter + mark for letter in some), ">"]),
                      text(["[", *(apart[letter] + mark for letter in some), "]"]))
            yield one(text(["<", *(letter + mark for letter in some), ">"]),
                      text(["[", *(mark + apart[letter] for letter in some), "]"]))
    yield pack({}, {})
    yield one(b"", b"")
    yield pack({}, {main: b""})
    yield pack({main: b""}, {})
    yield one(b"\n", b"")
    for rows, columns in [(1000, 1000), (1001, 1000), (1000, 1001), (1, 1_000_000), (1_000_000, 1), (1, 1_000_001),
                          (2, 500_000), (500, 2000), (1000, 63), (1000, 64), (1000, 65), (63, 1000), (64, 1000), (129, 128)]:
        old = [rng.choice("abc") for _ in range(rows - 2)] if rows > 2 else ["x"] * rows
        new = [rng.choice("abc") for _ in range(columns - 2)] if columns > 2 else ["y"] * columns
        if rows > 2:
            old = ["first", *old, "last"]
        if columns > 2:
            new = ["other", *new, "end"]
        yield one(text(old), text(new))
    for size in [2, 3, 63, 64, 65, 127, 128, 129, 300]:
        for kinds in [1, 2, 5, 50]:
            yield one(text([f"l{rng.randrange(kinds)}" for _ in range(size)]),
                      text([f"l{rng.randrange(kinds)}" for _ in range(rng.choice([size, size // 2, size * 2]))]))
    for gap in range(12):
        lines = numbered("line", 40)
        other = list(lines)
        other[5] = other[5 + gap + 1] = "changed"
        yield one(text(lines), text(other))
    for extra in range(-4, 5):
        head = len("--- /dev/null\n+++ b/documents/main.loom\n@@ -1,0 +1,1 @@\n+") + 1
        yield pack({}, {main: b"x" * (400_000 - head + extra)})
        yield pack({}, {main: b"x" * (400_000 - head - 10 + extra), "documents/z.loom": b"y"})
    yield pack({}, {f"documents/{number}.loom": text(numbered("é", 200)) for number in range(128)})
    for width in (1, 40):
        old, new = {}, {}
        for number in range(6):
            lines = [f"{line:04}" + "é" * width for line in range(1000)]
            old[f"documents/{number}.loom"] = text(lines)
            lines[0], lines[-1] = "first", "last"
            new[f"documents/{number}.loom"] = text(lines)
        yield pack(old, new)


def run(command, data):
    return subprocess.run([command], input=data, stdout=subprocess.PIPE, check=True).stdout


def answers(data):
    at = 0
    while at < len(data):
        length = struct.unpack_from("<I", data, at)[0]
        yield data[at + 4: at + 4 + length]
        at += 4 + length


driver = out / "driver.swift"
driver.write_text(DRIVER)
if sys.platform != "darwin":
    on_mac = source.read_text(encoding="utf-8")
    split = 'components(separatedBy: "\\n")'
    assert on_mac.count(split) == 1
    source = out / "PluginSourceDiff.swift"
    source.write_text(on_mac.replace(split, 'unicodeScalars.split(separator: "\\n", omittingEmptySubsequences: false).map { String($0) }'), encoding="utf-8")
swift = out / "swift-reference"
subprocess.run([os.environ.get("SWIFTC", "swiftc"), "-O", "-parse-as-library", "-module-cache-path", out / "modules",
                source, driver, "-o", swift], check=True, cwd=out)
env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"), RUSTFLAGS="-C overflow-checks=on")
subprocess.run(["cargo", "build", "--release", "--offline", "--manifest-path", crate / "Cargo.toml", "--example", "compare"],
               env=env, check=True)
rust = out / "target/release/examples/compare"

total = differences = size = 0
extremes = list(extreme_cases())
batches = [extremes] + [[random_case() for _ in range(min(5000, args.count - start))] for start in range(0, args.count, 5000)]
for batch in batches:
    data = b"".join(batch)
    expected, found = list(answers(run(swift, data))), list(answers(run(rust, data)))
    assert len(expected) == len(found) == len(batch), (len(expected), len(found), len(batch))
    for case, left, right in zip(batch, expected, found):
        size += len(left)
        if left != right:
            differences += 1
            (out / "difference.bin").write_bytes(case)
            place = next((i for i, (a, b) in enumerate(zip(left, right)) if a != b), min(len(left), len(right)))
            print("input", total, "Swift", left[max(0, place - 40): place + 40], "Rust", right[max(0, place - 40): place + 40])
            raise SystemExit(f"{total + 1} inputs, difference in the last one, which is in {out / 'difference.bin'}")
        total += 1
print(f"{total} inputs ({len(extremes)} extreme), {size} bytes of answers, {differences} differences")
