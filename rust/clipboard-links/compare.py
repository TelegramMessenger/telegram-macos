import argparse
import os
import random
import struct
import subprocess
import tempfile
from pathlib import Path

parser = argparse.ArgumentParser(description="Give the Swift code of the app and the Rust crate the same clipboard lists and compare the links and what is written back.")
parser.add_argument("out", type=Path, help="directory for build products")
parser.add_argument("--count", type=int, default=100_000, help="generated inputs besides the fixed ones")
parser.add_argument("--seed", type=int, default=1)
parser.add_argument("--bench", action="store_true", help="time 1,000 lines on both sides, five pairs in turns")
parser.add_argument("--record", action="store_true", help="write the fixed cases to tests/recorded.txt after all answers agree")
args = parser.parse_args()
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
revision = "4050e34ca162e7e2606ec9950a6a298438e372a9"


def original(name):
    source = f"{revision}:packages/PlatformServices/Sources/PlatformLinux/{name}.swift"
    return subprocess.check_output(["git", "show", source], cwd=crate, encoding="utf-8")


clipboard = original("DesktopClipboardFormat")
files = original("DesktopFileURI")


def between(source, start, end):
    at = source.index(start)
    return source[at:source.index(end, at)]


driver = out / "main.swift"
driver.write_text("import Foundation\n" + files.replace("import Foundation", "")
                  + between(clipboard, "public struct DesktopClipboardContent", "enum DesktopClipboardFormat {")
                  + "enum DesktopClipboardFormat {\n" + clipboard[clipboard.index("    fileprivate static func normalized"):].replace("fileprivate ", "")
                  + r'''
let input = [UInt8](try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
var cursor = 0
if CommandLine.arguments.count > 3 {
    func first() -> Data {
        let count = (0 ... 3).reduce(0) { $0 | Int(input[cursor + $1]) << (8 * $1) }
        defer { cursor += 4 + count }
        return Data(input[cursor + 4 ..< cursor + 4 + count])
    }
    let format = String(decoding: first(), as: UTF8.self)
    let data = first()
    var total = 0
    let start = DispatchTime.now().uptimeNanoseconds
    for _ in 0 ..< 50 {
        let links = DesktopClipboardLinks(data, format: format)
        total += links.contents.reduce(0) { $0 + $1.data.count }
    }
    print(Double(DispatchTime.now().uptimeNanoseconds - start) / 50e6, total / 50)
    exit(0)
}
func part() -> Data {
    let count = (0 ... 3).reduce(0) { $0 | Int(input[cursor + $1]) << (8 * $1) }
    defer { cursor += 4 + count }
    return Data(input[cursor + 4 ..< cursor + 4 + count])
}
var lines = [UInt8]()
let digits = Array("0123456789abcdef".utf8)
func add(_ value: String) { lines += value.utf8 }
func hex<Bytes: Sequence>(_ bytes: Bytes) where Bytes.Element == UInt8 { for byte in bytes { lines.append(digits[Int(byte >> 4)]); lines.append(digits[Int(byte & 15)]) }; add(" ") }
while cursor < input.count {
    let format = String(decoding: part(), as: UTF8.self)
    let links = DesktopClipboardLinks(part(), format: format)
    add("files ")
    for file in links.files { hex(file.absoluteString.utf8) }
    add("web ")
    for url in links.web { hex(url.absoluteString.utf8) }
    add("contents ")
    for content in links.contents { hex(content.format.utf8); hex(content.data) }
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
FORMATS = ["text/uri-list", "x-special/gnome-copied-files", "text/x-moz-url", "TEXT/X-MOZ-URL", " text/x-moz-url ", "\"text/x-moz-url\"", "text/x-moz-url\u0301"]
STARTS = ["file://", "file:///", "file:/", "FILE:///", "File://localhost/", "file://LOCALHOST/", "file://host/", "file:", "http://", "https://", "HTTP://", "ftp://", "http:", "https:/", "//", "", "copy", "mailto:"]
HOSTS = ["", "example.org", "a", "localhost", "[::1]", "user@h.io", "h.io:80", "h.io:", "h.io:x", "[]", "[]:1", "[%25]", "[%25a]", "[%a]", "[%%25]", "[%ab]", "[%41]", "[%25 a]", "[%25%41é]", "[fe80::1%é%41]", "[%en 0]", "[a%25]", "[%25%41]", "[%2541%zz]", "[%41 x]", "[fe80::1%25en0]", "[:]", "[a", "a]", "пример.рф", "a b", "%41.com", "a%zz", "xn--e1afmkfd.xn--p1ai", "ｗｗｗ.ex.com", "1.2.3.4", ".", "a..b", "é.com", "😀.com"]
PATHS = ["", "/", "//", "/a", "/a/", "/a b", "/%20", "/%2F", "/%2f", "/%00", "/%ff", "/%C3%A9", "/é", "/e\u0301", "/a?b", "/a#b", "/?", "/a;b", "/[x]", "/{}|", "/\\", "/<>\"^`", "/~user/.hidden", "/..", "/./x", "/a%", "/%25", "/😀.jpg", "/a:b@c", "/a&b=c+d,e", "/%A9", "/%C3%A9%A9", "/%A9%80", "/%80", "/%E2%A9", "/%E2%82%A9", "/%A9a"]
ODD = [" ", "\u200c", "\u20e1", "\ufe0f", "\u0903", "\t", "\0", "\u0301", "\u200d", "\u200b", "\ufeff", "\u00a0", "\u3000", "\u2028", "\u0085", "\x0b", "\x0c", "\u0600", "\u037e", "\uff1f", "\uff0f", "%", "?", "#", "/", ":", "\"", "é", "Я", "K", "\u212a", "\x7f", "\x01"]


def odd(text, chance=0.12):
    while rng.random() < chance:
        place = rng.randrange(len(text) + 1)
        mark = rng.choice(ODD) if rng.random() < 0.85 else chr(rng.choice([rng.randrange(0x20, 0x300), rng.randrange(0x2000, 0x2200), rng.randrange(0xFF00, 0xFFF0), rng.randrange(0x1F300, 0x1F400)]))
        text = text[:place] + mark + text[place + (rng.random() < 0.3):]
    return text


TOKENS = ["http://", "https://", "file://", "file:", "/", "//", ":", "@", "[", "]", "%", "%25", "%A9", "%a9", "%C3", "%80", "%00", "%2F", "%41", "?", "#", ".", "..", "-", "xn--", "localhost", "a", "Z", "0", "é", "\u0301", "\u200d", "\u0600", " ", "\t", "\u200b", "。", "．", "ß", "İ", "ς", "\u00ad", "\ud7ff", "\U000E0001", "\u2160", "½", "א", "1", "٣", "\u05bc", "\u0308", "\x1f", "\u1e9e", "ﬁ", "Ⓐ", "\ufffd", "\u2024"]


def uri():
    if rng.random() < 0.3:
        start = rng.choice(["http://", "https://", "file://", "file:/", "http://é", "HtTp://", ""])
        return odd(start + "".join(rng.choice(TOKENS) for _ in range(rng.randrange(0, 9))), 0.2)
    start = rng.choice(STARTS)
    host = "" if start.lower().startswith("file") and rng.random() < 0.7 else rng.choice(HOSTS)
    text = start + host + rng.choice(PATHS)
    if rng.random() < 0.2:
        text += rng.choice(PATHS)
    return odd(text)


def one():
    format = rng.choice(FORMATS) if rng.random() < 0.95 else odd(rng.choice(FORMATS))
    moz = "moz" in format.lower()
    end = lambda: rng.choice(["\r\n", "\n", "\n", "\r", "\r\n\r\n", "\0", ""])
    text = "".join(uri() + end() for _ in range(rng.choice([0, 1, 1, 2, 3, 5])))
    if moz:
        if rng.random() < 0.2:
            text = "\ufeff" * rng.randrange(1, 3) + text
        data = bytearray(text.encode("utf-16-le", "surrogatepass"))
    else:
        data = bytearray(text.encode("utf-8", "surrogatepass"))
        if rng.random() < 0.1:
            data = bytearray(b"\xef\xbb\xbf") + data
    while data and rng.random() < 0.08:
        place = rng.randrange(len(data))
        if rng.random() < 0.5:
            del data[place]
        else:
            data.insert(place, rng.randrange(256))
    return format, bytes(data)


def framed(inputs):
    def piece(value):
        value = value.encode("utf-8", "replace") if isinstance(value, str) else value
        return struct.pack("<I", len(value)) + value
    return b"".join(piece(format) + piece(data) for format, data in inputs)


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


fixed = [("text/uri-list", (start + ("" if start.lower().startswith("file") else "h.io") + path + "\r\n").encode()) for start in ["file://", "http://"] for path in PATHS]
fixed += [("text/uri-list", (start + "h.io/x\n").encode()) for start in STARTS]
fixed += [("text/uri-list", ("http://" + host + "/p\n").encode()) for host in HOSTS]
fixed += [("text/x-moz-url", text.encode("utf-16-le")) for text in ["http://a.io\nTitle", "\ufeffhttp://a.io\r\nT\r\nhttps://b.io\nT", "http://a.io\rhttp://b.io", "http://a.io\0http://b.io", "file:///a\nT", ""]]
fixed += [("text/x-moz-url", b"h"), ("text/x-moz-url", b"\0\xd8"), ("text/uri-list", b"\xef\xbb\xbffile:///a\n\xff\nfile:///b"), ("x-special/gnome-copied-files", b"copy\nfile:///a\nfile:///d/\nhttps://a.io/q?x=1#f")]
fixed += [("text/uri-list", ("file:///a" + mark + "\n" + mark + "file:///b" + mark + "c\n").encode()) for mark in ODD]
fixed += [("text/uri-list", (line + "\n").encode()) for line in [
    "file:///%00", "file:////%00\u200c", "file:///%00\u0301", "file:///a%00\u20e1b", "file:///a?\u0301", "file:///a?\u200d", "file:///a?", "file:///%2f\u20e1", "file:///%2f\u200d", "file:///%2F", "file:/\u200d/a", "file:/\u0301/a", "file:///\u0301a", "file:////a", "file://localhost\u0301/a",
    "http://u:p@h.io:81/a?b#c", "http://u@h.io", "http://h.io:8x/", "http://h.io:/", "http://[::1]:80/", "http://[::1]x/", "http://[fe80::1%25en0]/", "http://:80/", "http:///a", "http:/a", "http://%A9a/", "http://%41.com/",
    "http://\u00e9 x.com/", "http://\u00e9%41.com/", "http://\u00e9\uff1f.com/", "http://h.io/%zz%4%", "file:///a%C3%A9%A9"]]
fixed += [("text/uri-list", f"http://[{zone}]/p\n".encode()) for mark in "!$&'()*+,;=-._~:@ \"<>^`{}|#?/\\" for zone in (f"%é{mark}", f"%{mark}", f"%25{mark}", f"a{mark}")]
fixed += [("text/uri-list", "file:/h.io:x/a\u0600/\r\n".encode()), ("text/x-moz-url", "https://xn--\u1e9e\u200b1-\ufb01\ufb01".encode("utf-16-le"))]
fixed += [("text/uri-list", (line + "\n").encode()) for line in ["file:///a//\u0600/", "file:///\u0600/", "file:////\u0600/", "file:///a%C3%A9/\u0600/"]]
if args.bench:
    lists = {
        "1,000 files": "".join(f"file:///home/user/Pictures/holiday%202026/photo_{i}.jpg\r\n" for i in range(1000)),
        "1,000 web links": "".join(f"https://example.org/page/{i}?q=a&x=1#part\r\n" for i in range(1000)),
        "3 files": "".join(f"file:///home/user/Documents/report%20{i}.pdf\r\n" for i in range(3)),
    }
    for name, text in lists.items():
        (out / "bench.in").write_bytes(framed([("text/uri-list", text.encode())]))
        for pair in range(5):
            times = [subprocess.run([program, out / "bench.in", out / "bench.out", "bench"], check=True, capture_output=True, text=True).stdout.split() for program in (swift_program, rust_program)]
            print(f"BENCH {name} pair {pair + 1}: swift {float(times[0][0]):.4f} ms, rust {float(times[1][0]):.4f} ms, bytes {times[0][1]} {times[1][1]}")
    if not args.record:
        raise SystemExit
inputs = fixed + [one() for _ in range(args.count)]
swift, rust = answers(swift_program, inputs, "swift"), answers(rust_program, inputs, "rust")
different = [(item, a, b) for item, a, b in zip(inputs, swift, rust) if a != b]
for item, a, b in different[:14]:
    first = next(i for i, (x, y) in enumerate(zip(a + b"\1", b + b"\2")) if x != y)
    start = a[:first].rfind(b" ") + 1
    def decode(line):
        word = line[start:].split(b" ")[0]
        try:
            return bytes.fromhex(word.decode())[:90]
        except ValueError:
            return word[:40]
    print("DIFF", repr(item)[:150], "| swift", decode(a), "| rust", decode(b))
print(f"{len(inputs)} inputs, {len(different)} differences")
if different:
    raise SystemExit(1)
if args.record:
    recorded = crate / "tests/recorded.txt"
    recorded.parent.mkdir(exist_ok=True)
    lines = [f"{framed([item]).hex()} {swift[i].decode()}" for i, item in enumerate(fixed)]
    with tempfile.TemporaryDirectory(dir=recorded.parent) as folder:
        pending = Path(folder) / recorded.name
        pending.write_bytes(("\n".join(lines) + "\n").encode())
        pending.replace(recorded)
