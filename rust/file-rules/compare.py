import argparse
import os
import random
import struct
import subprocess
import tempfile
from itertools import islice
from pathlib import Path

parser = argparse.ArgumentParser(description="Compare names and extensions in the original Swift file rules and the Rust crate.")
parser.add_argument("out", type=Path, help="directory for build products")
parser.add_argument("--count", type=int, default=100_000, help="generated inputs besides the fixed ones")
parser.add_argument("--seed", type=int, default=1)
parser.add_argument("--record", action="store_true", help="write the fixed cases to tests/recorded.txt after all answers agree")
args = parser.parse_args()
if args.count < 0:
    parser.error("--count must be non-negative")
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
revision = "34873a411a2d95a35e00ca648d99abdb007d7808"


def original(name):
    path = f"packages/PlatformServices/Sources/PlatformServices/{name}.swift"
    try:
        return subprocess.check_output(["git", "show", f"{revision}:{path}"], cwd=crate,
                                       env=dict(os.environ, GIT_NO_LAZY_FETCH="1", GIT_ALLOW_PROTOCOL=""), encoding="utf-8")
    except (OSError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"The Swift reference needs {path} at {revision} in local Git history") from error


rules = original("DesktopFileRules")
download = original("PlatformDownloadName")


def between(source, start, end):
    at = source.index(start)
    return source[at:source.index(end, at)]


def function(source, start):
    at = source.index(start)
    return source[at:source.index("\n    }\n", at) + 7]


names = "enum PlatformDownloadName {\n" + "".join(function(download, "    public static func " + name) for name in ["isBidiControl", "windowsComponent", "isWindowsDeviceName"])
names += between(download, "    private static let illegalFileNameScalars", "\n}") + "\n}\n"
body = between(rules, "    package static let media", "    package func filter(for request") + rules[rules.index("    package func filter(_ extensions"):]
driver = out / "main.swift"
driver.write_text("import Foundation\ntypealias DesktopFileFilter = (name: String, extensions: [String], mimeTypes: [String])\n"
                  + names.replace("public ", "")
                  + "struct PlatformSavePanelRequest { var nameFieldStringValue: String; var allowedFileExtensions: [String]? }\n"
                  + "enum DesktopFileRules {\n    case linux, windows\n" + body.replace("package ", "")
                  + r'''
func kinds(_ identifiers: [String]) -> [Int]? {
    let types = Set(identifiers), kinds = DesktopFileRules.media.enumerated().filter { types.contains($0.element.type) }
    guard !kinds.isEmpty, kinds.count == types.count else { return nil }
    return kinds.map(\.offset)
}
let input = [UInt8](try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
var cursor = 0
func part() -> String {
    let count = (0 ... 3).reduce(0) { $0 | Int(input[cursor + $1]) << (8 * $1) }
    defer { cursor += 4 + count }
    return String(decoding: input[cursor + 4 ..< cursor + 4 + count], as: UTF8.self)
}
func list(_ value: String) -> [String] { value.unicodeScalars.split(separator: "\0", omittingEmptySubsequences: false).dropFirst().map { String(String.UnicodeScalarView($0)) } }
var lines = [UInt8]()
let digits = Array("0123456789abcdef".utf8)
func add(_ value: String) { lines += value.utf8 }
func hex(_ value: String) { for byte in value.utf8 { lines.append(digits[Int(byte >> 4)]); lines.append(digits[Int(byte & 15)]) }; add(" ") }
func some(_ value: String?) { if let value { hex(value) } else { add("nil ") } }
while cursor < input.count {
    let name = part(), extensions = list(part()), types = list(part())
    for rules in [DesktopFileRules.linux, .windows] {
        some(rules.suggestedName(for: PlatformSavePanelRequest(nameFieldStringValue: name, allowedFileExtensions: extensions)))
        if let filter = rules.filter(extensions) {
            hex(filter.name)
            filter.extensions.forEach(hex)
        } else {
            add("nil ")
        }
    }
    some(DesktopFileRules.label(name))
    if let found = kinds(types) { found.forEach { add("\($0) ") } } else { add("nil ") }
    add("\n")
}
try Data(lines).write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
''', encoding="utf-8")
swift_program = out / "swift-reference"
subprocess.run([os.environ.get("SWIFTC", "swiftc"), "-O", "-module-cache-path", out / "modules", driver, "-o", swift_program], check=True, cwd=out)
env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"), RUSTFLAGS="-C overflow-checks=on")
subprocess.run(["cargo", "build", "--release", "--offline", "--manifest-path", crate / "Cargo.toml", "--example", "compare"], env=env, check=True)
rust_program = out / "target/release/examples/compare"
rng = random.Random(args.seed)
EXTENSIONS = ["png", "PNG", "jpg", ".jpg", "..gz", "tar.gz", "gz", "é", "É", "e\u0301", "txt", "", ".", "a.", "a b", "a;b", "[x]", "a/b", "con", "K", "\u212a", "ǅ", "İ", "ß", "각", "😀"]
STEMS = ["photo", "file", "con", "CON", "com1", "COM¹", "lpt9", "nul ", "aux.", "conin$", "", ".", "..", " ", ".hidden", "a/b", "a\\b", "a:b", "é", "e\u0301", "각", "😀", "👨\u200d👩\u200d👧", "🇦🇧", "\r\n", "\t", "a\0b", "ｃｏｎ"]
ODD = [" ", ".", "/", "\0", "\u0301", "\u0600", "\u200d", "\u200e", "\u202e", "\u2066", "\ufeff", "\u00ad", "\u0d4e", "\x7f", "\x85", "\x1f", "_", "\u1100", "\u1161", "\U000e0041", "\U0001f3fd"]


def odd(text, chance=0.15):
    while rng.random() < chance:
        place = rng.randrange(len(text) + 1)
        mark = rng.choice(ODD) if rng.random() < 0.8 else chr(rng.choice([rng.randrange(0xA0), rng.randrange(0x600, 0x900), rng.randrange(0x1800, 0x2100), rng.randrange(0xFE00, 0x10000),
                                                                         rng.randrange(0x11000, 0x14000), rng.randrange(0x1BC00, 0x1D200), rng.randrange(0xE0000, 0xE0100)]))
        text = text[:place] + mark + text[place:]
    return text


def extension():
    value = rng.choice(EXTENSIONS)
    return odd(value.swapcase() if rng.random() < 0.2 else value)


def name(extensions):
    value = rng.choice(STEMS)
    if rng.random() < 0.15:
        value = (value or "a") * rng.choice([20, 50, 64, 85, 127, 128, 200, 260])
    if rng.random() < 0.05:
        value += "x" * rng.randrange(230, 280)
    if extensions and rng.random() < 0.5:
        value += "." + rng.choice(extensions)
    elif rng.random() < 0.5:
        value += "." + extension()
    if rng.random() < 0.05:
        value += "y" * rng.randrange(240, 260)
    return odd(value)


def one():
    extensions = [extension() for _ in range(rng.choice([0, 1, 1, 2, 3, 5]))]
    types = [rng.choice(["public.image", "public.movie", "public.audio", "public.png", odd("public.image")]) for _ in range(rng.choice([0, 1, 1, 2, 3]))]
    return name(extensions).replace("\udc00", ""), extensions, types


def framed(inputs):
    def piece(value):
        value = value.encode("utf-8", "replace")
        return struct.pack("<I", len(value)) + value
    def joined(values):
        return "".join("\0" + value.replace("\0", "") for value in values)
    return b"".join(piece(wished) + piece(joined(extensions)) + piece(joined(types)) for wished, extensions, types in inputs)


def answers(program, source, label, count):
    result = out / f"{label}.out"
    result.unlink(missing_ok=True)
    subprocess.run([program, source, result], check=True)
    if not result.is_file():
        raise SystemExit(f"{label}: no output")
    lines = result.read_bytes().split(b"\n")
    if lines.pop():
        raise SystemExit(f"{label}: incomplete last answer")
    if len(lines) != count:
        raise SystemExit(f"{label}: expected {count} answers, got {len(lines)}")
    if b"" in lines:
        raise SystemExit(f"{label}: empty answer")
    return lines


fixed = [(stem, ["png", "tar.gz"], ["public.image"]) for stem in STEMS]
fixed += [(stem + ".PNG", extensions, ["public.audio", "public.image", "public.audio"]) for stem in ["a", "con", "é"] for extensions in [["png"], ["é", "É", "e\u0301"], [], EXTENSIONS]]
fixed += [("a" + mark + "b." + mark, ["x" + mark, "y." + mark, mark], ["public.movie" + mark]) for mark in ODD]
fixed += [(letter * count + ".tar.gz", ["gz", "tar.gz"], []) for letter in ["a", "é", "😀", "e\u0301"] for count in [62, 63, 127, 128, 248, 249, 256]]
fixed += [("a." + "b" * 254, [], []), ("a" * 200 + "." + "b" * 100, ["c"], []), ("a" * 300, ["c" * 260], []), ("a" * 300 + ".", [], []), (".a" + "b" * 300, [], [])]
fixed += [("con .txt", [], ["public.image", "public.png"]), ("com1  .a", ["b"], []), ("a\x7fb", ["x\u0d4e.", "y."], []), ("a" * 300 + ".b", ["c"], [])]
fixed += [("a" * 300 + ".b" * 2, ["c" * 100], []), ("a" * 251 + ".png", ["png"], []), ("a" * 252 + ".png", ["png"], [])]
fixed += [("con" + " " * 300 + "x.png", ["png"], [])]


def cases():
    yield from fixed
    for _ in range(args.count):
        yield one()
    if args.seed == 1 and args.count:
        for value in range(0x110000):
            if not 0xD800 <= value < 0xE000:
                letter = chr(value)
                yield f"a{letter}b{letter}", ["x" + letter], []


def compared():
    inputs = cases()
    source = out / "cases.in"
    while batch := list(islice(inputs, 32768)):
        source.write_bytes(framed(batch))
        swift = answers(swift_program, source, "swift", len(batch))
        rust = answers(rust_program, source, "rust", len(batch))
        yield from zip(batch, swift, rust)


recorded = []
total = different = 0
characters = set()
for item, a, b in compared():
    total += 1
    if args.record and total <= len(fixed):
        recorded.append(f"{framed([item]).hex()} {a.decode()}")
    if a == b:
        continue
    different += 1
    if item[1] and item[1][0]:
        characters.add(hex(max(map(ord, item[1][0]))))
    if different > 10:
        continue
    first = next(i for i, (x, y) in enumerate(zip(a + b"\1", b + b"\2")) if x != y)
    print("DIFF", repr(item)[:200], "| field", len(a[:first].split(b" ")), "|", a[max(0, first - 30):first + 50], "|", b[max(0, first - 30):first + 50])
print(f"{total} inputs, {different} differences")
if different:
    print("first characters of the differing", sorted(characters)[:40])
    raise SystemExit(1)
if args.record:
    target = crate / "tests/recorded.txt"
    target.parent.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=target.parent) as folder:
        pending = Path(folder) / target.name
        pending.write_bytes(("\n".join(recorded) + "\n").encode())
        pending.replace(target)
