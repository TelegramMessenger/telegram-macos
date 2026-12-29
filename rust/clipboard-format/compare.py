import argparse
import os
import random
import struct
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser(description="Compare the original Swift clipboard implementation with Rust on Linux.")
parser.add_argument("out", type=Path, help="directory for build products")
parser.add_argument("--count", type=int, default=100_000, help="generated inputs besides the fixed ones")
parser.add_argument("--seed", type=int, default=1)
parser.add_argument("--record", action="store_true", help="write the fixed inputs and Swift's answers to tests/recorded.txt after a clean comparison")
args = parser.parse_args()
if args.count < 0:
    parser.error("--count must be nonnegative")
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
revision = "6196563b58ed8fd3237fa4157210aff23daff2b5"


def original(path):
    source = f"{revision}:packages/PlatformServices/Sources/{path}"
    try:
        return subprocess.check_output(["git", "show", source], cwd=crate, encoding="utf-8")
    except subprocess.CalledProcessError:
        raise SystemExit(f"The Swift reference needs Git history through {revision}")


linux = original("PlatformLinux/DesktopClipboardFormat.swift")
pasteboard = original("PlatformServices/PlatformPasteboard.swift")


def between(source, start, end):
    at = source.index(start)
    return source[at:source.index(end, at)]


driver = out / "main.swift"
driver.write_text("import Foundation\n"
                  + between(pasteboard, "public struct PlatformPasteboardType", "public struct PlatformPasteboardItem")
                  + between(linux, "public struct DesktopClipboardContent", "struct DesktopClipboardLinks")
                  + "enum DesktopClipboardLinks {\n" + between(linux, "    private static let mozilla", "    var files: [URL]").replace("private ", "") + "}\n"
                  + linux[linux.index("enum DesktopClipboardFormat {"):]
                  + r'''
let input = [UInt8](try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
var cursor = 0
func part() -> Data {
    let count = (0 ... 3).reduce(0) { $0 | Int(input[cursor + $1]) << (8 * $1) }
    defer { cursor += 4 + count }
    return Data(input[cursor + 4 ..< cursor + 4 + count])
}
var lines = [UInt8]()
let digits = Array("0123456789abcdef".utf8)
func add(_ value: String) { lines += value.utf8 }
func hex<Bytes: Sequence>(_ bytes: Bytes) where Bytes.Element == UInt8 { for byte in bytes { lines.append(digits[Int(byte >> 4)]); lines.append(digits[Int(byte & 15)]) }; add(" ") }
func some(_ value: String?) { if let value { hex(value.utf8) } else { add("nil ") } }
while cursor < input.count {
    let format = String(decoding: part(), as: UTF8.self)
    let type = PlatformPasteboardType(String(decoding: part(), as: UTF8.self))
    let data = part()
    let formats = String(decoding: part(), as: UTF8.self).split(separator: "\0" as Character, omittingEmptySubsequences: false).map(String.init)
    some(DesktopClipboardFormat.pasteboardType(format)?.rawValue)
    some(DesktopClipboardFormat.charset(format, data: data).map { encoding in
        encoding == .utf16 ? "Utf16" : encoding == .utf16LittleEndian ? "Utf16LittleEndian" : encoding == .utf16BigEndian ? "Utf16BigEndian" : "Latin1"
    })
    some(DesktopClipboardFormat.text(data, format: format))
    add("offered ")
    for name in DesktopClipboardFormat.offered(formats, for: type) { hex(name.utf8) }
    add("links ")
    for name in DesktopClipboardFormat.links(formats) { hex(name.utf8) }
    add("contents ")
    for content in DesktopClipboardFormat.contents(data, for: type) { hex(content.format.utf8); hex(content.data) }
    add("\n")
}
try Data(lines).write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
''', encoding="utf-8")
swift_program = out / "swift-reference"
subprocess.run([os.environ.get("SWIFTC", "swiftc"), "-O", "-module-cache-path", out / "modules", driver, "-o", swift_program], check=True, cwd=out)
env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"), RUSTFLAGS="-C overflow-checks=on")
subprocess.run(["cargo", "build", "--release", "--locked", "--offline", "--manifest-path", crate / "Cargo.toml", "--example", "compare"], env=env, check=True)
rust_program = out / "target/release/examples/compare"
rng = random.Random(args.seed)
NAMES = ["text/plain;charset=utf-8", "UTF8_STRING", "text/plain", "STRING", "text/html", "text/rtf", "application/rtf", "image/png", "image/tiff", "application/pdf", "x-kde-passwordManagerHint",
         "image/jpeg", "image/jpg", "image/heic", "image/heif", "image/svg+xml", "image/svg+xml;charset=utf-8", "image/webp", "image/gif", "image/bmp", "image/x-bmp", "image/x-icon",
         "image/vnd.microsoft.icon", "image/vnd.adobe.photoshop", "text/uri-list", "x-special/gnome-copied-files", "text/x-moz-url", "application/x-telegram-pasteboard.a%20b", "application/x-telegram-pasteboard.public.url"]
NAMES += [kind + ";charset=" + name for kind in ("text/plain", "text/html", "text/uri-list") for name in ("utf-8", "utf8", "utf-16", "utf-16le", "utf-16be", "iso-8859-1", "us-ascii")]
NAMES += ["text/plain;charset=utf-8;format=flowed", "text/plain;format=flowed;charset=utf8", "text/uri-list;format=plain"]
TYPES = ["public.utf8-plain-text", "public.html", "public.rtf", "public.png", "public.tiff", "com.adobe.pdf", "org.nspasteboard.ConcealedType", "public.jpeg", "public.svg-image", "com.microsoft.ico", "public.url", "a b", "é/%", "e\u0301", ""]
ODD = [" ", "\t", "\"", "\u0301", "\u200d", "\u00a0", "\u2028", "\r\n", "\n", "\u0600", "\u037e", "\u212a", "%", "%20", "%zz", "%ff", "%c3%a9", ";", "=", "é", "I", "\u0130", "\u03a3", "😀", "\U0001f1e6"]


def odd(text):
    while rng.random() < 0.2:
        place = rng.randrange(len(text) + 1)
        text = text[:place] + rng.choice(ODD) + text[place + (rng.random() < 0.3):]
    return text


def name():
    value = rng.choice(NAMES)
    if rng.random() < 0.2:
        value = value.upper()
    return odd(value)


def data():
    text = "".join(rng.choice(["a", "b", " ", "é", "😀", "\0", "\ufeff", "\ufffe", "Я"]) for _ in range(rng.randrange(6)))
    value = bytearray(text.encode(rng.choice(["utf-8", "utf-16-le", "utf-16-be", "utf-16", "utf-8-sig"])) + b"\0" * rng.choice([0, 0, 1, 2, 4]))
    if rng.random() < 0.2:
        value = bytearray(rng.choice([b"\xff\xfe", b"\xfe\xff", b"\xef\xbb\xbf"])) + value
    while rng.random() < 0.2:
        value.insert(rng.randrange(len(value) + 1), rng.choice([0, 0xd8, 0xdc, 0xff, 0xfe, 0x80, 0xc3, 0xa9, 0xa9, 0xe2, 65]))
    return bytes(value)


def one():
    kind = rng.choice(TYPES) if rng.random() < 0.9 else odd(rng.choice(TYPES))
    formats = [name() for _ in range(rng.randrange(5))]
    if rng.random() < 0.15:
        formats.append(odd("application/x-telegram-pasteboard." + rng.choice(["public.url", "a%20b", "%C3%A9%2F%25", ""])))
    format = name()
    if rng.random() < 0.1:
        start, end = rng.choice([("text/plain", ";charset=iso-8859-1"), ("text/html", ";charset=utf-16be"), ("text/plain;", "charset=utf-16"), ("application/x-telegram-pasteboard.", "a%20b")])
        format = start + rng.choice(ODD) + (rng.choice(ODD) if rng.random() < 0.3 else "") + end
    if rng.random() < 0.1:
        pieces = ["%A9", "%a9", "%80", "%BF", "%C3", "%E2", "%82", "%F0", "%9F", "%ED", "%A0", "%C0", "%FF", "%41", "%00", "a", "\u00e9", "%", "%4"]
        format = "application/x-telegram-pasteboard." + "".join(rng.choice(pieces) for _ in range(rng.randrange(1, 6)))
    return format, kind, data(), "\0".join(formats)


def framed(inputs):
    def piece(value):
        value = value.encode("utf-8") if isinstance(value, str) else value
        return struct.pack("<I", len(value)) + value
    return b"".join(piece(format) + piece(kind) + piece(value) + piece(formats) for format, kind, value, formats in inputs)


def answers(program, inputs, label):
    source, result = out / f"{label}.in", out / f"{label}.out"
    source.write_bytes(framed(inputs))
    result.unlink(missing_ok=True)
    subprocess.run([program, source, result], check=True)
    lines = result.read_bytes().split(b"\n")
    if lines.pop():
        raise SystemExit(f"{label}: incomplete last answer")
    if len(lines) != len(inputs):
        raise SystemExit(f"{label}: expected {len(inputs)} answers, got {len(lines)}")
    if b"" in lines:
        raise SystemExit(f"{label}: empty answer")
    return lines


fixed = [(format, ["public.utf8-plain-text", "public.url", "public.html"][place % 3], b"a\0", "\0".join(NAMES[place:place + 3])) for place, format in enumerate(NAMES)]
fixed += [("application/x-telegram-pasteboard." + mark + "a%20b", "public.url", b"", "") for mark in ["", "\u200d", "\u0301"]]
fixed += [("text/plain" + mark + ";charset=iso-8859-1", "public.url", b"\xe9", "") for mark in ["\u0600", "\u200d", "\u037e"]]
fixed += [("text/plain;charset=" + name, "public.html", value, "") for name in ["utf-8", "utf-16", "utf-16le", "utf-16be", "iso-8859-1"]
          for value in [b"", b"\0\0", b"a\0b\0", b"\0a\0b", b"\xff\xfea\0", b"\xfe\xff\0a", b"\xef\xbb\xbfa", b"\0\xd8", b"a\0\0\0", b"\xff\xfe", b"\xff\xfe\0\0"]]
fixed += [(format, kind, b"a\0", "\0".join(formats)) for format, kind, formats in [
    ('TEXT/Plain ; Charset="UTF-16LE"', "public.utf8-plain-text", ["STRING", "text/plain", "UTF8_STRING", "Text/Plain;charset=utf-8"]),
    (" text/html\t", "public.html", ["text/html;charset=iso-8859-1", "TEXT/HTML", "text/x-moz-url", "X-Special/Gnome-Copied-Files", "text/URI-list"]),
    ("application/x-telegram-pasteboard.%C3%A9%2F%20x", "é / x", ["application/x-telegram-pasteboard.%C3%A9%20%2F%20x", "application/x-telegram-pasteboard.a.b-c_d"]),
    ("application/x-telegram-pasteboard.%zz", "a.b-c_d", ["application/x-telegram-pasteboard.a.b-c_d"]),
    ("application/x-telegram-pasteboard.%ff", "org.nspasteboard.ConcealedType", ["x-kde-passwordManagerHint"]),
    ("image/JPG", "public.jpeg", ["image/jpg", "image/jpeg"]),
    ("image/vnd.microsoft.icon", "com.microsoft.ico", ["image/vnd.microsoft.icon", "image/x-icon"]),
]]
fixed += [(format, "public.html", value, "") for format in ["STRING", "text/plain", "text/plain;charset=utf-16le", "text/plain;charset=utf-16be"]
          for value in [b"\xe9a\0\0\0", b"\xef\xbb\xbfa\0", b"\xff\xfea\0\0\0", b"a\0\0", b"\0a\0\0", b"\xfe\xff\0a"]]
fixed += [("text/plain;x\u0600;charset=iso-8859-1", "public.html", b"\xe9", "")]
fixed += [("application/x-telegram-pasteboard." + name, "public.url", b"", "") for name in ["%A9", "a%A9b", "%C3%A9%A9", "%E2%A9", "%E2%82%A9", "%A9%80", "%80", "%C3%A9"]]
inputs = fixed + [one() for _ in range(args.count)]
swift, rust = answers(swift_program, inputs, "swift"), answers(rust_program, inputs, "rust")
different = [(item, a, b) for item, a, b in zip(inputs, swift, rust) if a != b]
for item, a, b in different[:10]:
    first = next(i for i, (x, y) in enumerate(zip(a + b"\1", b + b"\2")) if x != y)
    print("DIFF", repr(item)[:300], "| field", a[:first].split(b" ").__len__(), "|", a[max(0, first - 40):first + 60], "|", b[max(0, first - 40):first + 60])
print(f"{len(inputs)} inputs, {len(different)} differences")
if different:
    raise SystemExit(1)
if args.record:
    (crate / "tests").mkdir(exist_ok=True)
    lines = [f"{framed([item]).hex()} {answer.decode()}" for item, answer in zip(fixed, swift[:len(fixed)], strict=True)]
    (crate / "tests/recorded.txt").write_bytes(("\n".join(lines) + "\n").encode())
