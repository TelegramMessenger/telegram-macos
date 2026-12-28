import argparse
import os
import random
import struct
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser(description="Give the Swift function and the Rust crate the same messages and compare the answers byte by byte.")
parser.add_argument("out", type=Path, help="directory for build products")
parser.add_argument("--count", type=int, default=100_000, help="generated messages besides the fixed ones")
parser.add_argument("--seed", type=int, default=1)
parser.add_argument("--record", action="store_true", help="write the fixed messages and Swift's answers to tests/recorded.txt")
args = parser.parse_args()
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
revision = "a12b576316b31f77e4b8670e3c0385fdd161de5f"
reference = f"{revision}:packages/PeerMediaUI/Sources/SharedMediaRows/SharedMediaRow.swift"
try:
    source = subprocess.check_output(["git", "show", reference], cwd=crate, encoding="utf-8")
except subprocess.CalledProcessError:
    raise SystemExit(f"The Swift reference needs Git history through {revision}")


def function(start):
    at = source.index(start)
    return source[at:source.index("\n    }\n", at) + 7]


driver = out / "main.swift"
driver.write_text("""import Foundation

struct MessageTextEntity {
    enum Kind: Equatable { case Url, Email, TextUrl(url: String), Other }
    let range: Range<Int>, type: Kind
}
struct Message { let shownText: (text: String, entities: [MessageTextEntity]) }
struct Link { let url: String, label: String, isEmail: Bool }

enum Row {
""" + function("    public static func links(_ message").replace("public ", "") + r"""}

let input = [UInt8](try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
var output = Data(), cursor = 0
func number() -> Int { defer { cursor += 8 }; return Int(truncatingIfNeeded: input[cursor ..< cursor + 8].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }) }
func string() -> String { let count = number(); defer { cursor += count }; return String(decoding: input[cursor ..< cursor + count], as: UTF8.self) }
func word(_ value: Int) { withUnsafeBytes(of: UInt32(value).littleEndian) { output.append(contentsOf: $0) } }
func text(_ value: String) { word(value.utf8.count); output.append(contentsOf: value.utf8) }

while cursor < input.count {
    let message = string()
    let entities = (0 ..< number()).map { _ -> MessageTextEntity in
        let start = number(), end = number(), kind = number(), url = string()
        return MessageTextEntity(range: start ..< end, type: kind == 0 ? .Url : kind == 1 ? .Email : kind == 2 ? .TextUrl(url: url) : .Other)
    }
    let found = Row.links(Message(shownText: (message, entities)))
    word(found.count)
    for link in found {
        text(link.url)
        text(link.label)
        output.append(link.isEmail ? 1 : 0)
    }
}
try output.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
""", encoding="utf-8")
swift_program = out / "swift-reference"
subprocess.run([os.environ.get("SWIFTC", "swiftc"), "-O", "-module-cache-path", out / "modules", driver, "-o", swift_program], check=True, cwd=out)
env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"), RUSTFLAGS="-C overflow-checks=on")
subprocess.run(["cargo", "build", "--release", "--offline", "--manifest-path", crate / "Cargo.toml", "--example", "compare"], env=env, check=True)
rust_program = out / "target/release/examples/compare"
rng = random.Random(args.seed)
SCHEMES = ["", "", "", "http://", "https://", "HTTPS://", "ftp://", "tg://", "mailto:", "tel:", "file://", "//", "a:", "1:", "://", "http:", "https:/", "c:\\"]
USERS = ["", "", "", "user@", "a:b@", "@", "u%40@", "é@", "a@b@"]
HOSTS = ["example.org", "www.example.org", "WWW.Example.ORG", "www.", "www", "www.www.a.io", "a", "localhost", "", ".", "..", "a..b", "-a.com", "a-.com", "xn--e1afmkfd.xn--p1ai", "xn--", "пример.рф", "bücher.de",
         "ｗｗｗ.ex.com", "a。b", "例え.テスト", "1.2.3.4", "999.999", "[::1]", "[fe80::1%25en0]", "[::1", "[v1.x]", "%41.com", "a%2eb", "a%00b", "a%ff", "%", "%zz", "a b", "a\tb", "a_b.com", "a!$&'()*+,;=b", "a<b>", "a\"b", "a{b}", "a|b", "a^b", "a`b", "a\\b",
         "www.\u0301a.com", "www\u0301.a.com", "a.com\u200b", "\u00adsoft.com", "😀.com", "K.com", "ß.de", "İ.com"]
PORTS = ["", "", "", ":80", ":", ":0", ":65536", ":99999999999999999999", ":-1", ":+1", ":8a", ":80:90"]
TAILS = ["", "", "/", "/path?q=1#f", "?q", "#f", "/a b", "/é", "%", "##", "/\u0301", "?\u0301", "#\u0301", " ", " and more", "\n"]
LETTERS = ["a", "b", ".", "/", ":", "@", "?", "#", "[", "]", "%", " ", "w", "é", "\u0301", "\u200d", "😀", "-", "_", "1", "\\"]


def address():
    if rng.random() < 0.15:
        return "".join(rng.choice(LETTERS) for _ in range(rng.randrange(14)))
    host = rng.choice(HOSTS) if rng.random() < 0.8 else ".".join(rng.choice(HOSTS) for _ in range(2))
    if rng.random() < 0.25:
        low, high = rng.choice([(0x2000, 0x214F), (0xFE00, 0xFE6F), (0xFF00, 0xFFEF), (0x20, 0x7E), (0x80, 0x3FF)])
        place = rng.randrange(len(host) + 1)
        host = host[:place] + chr(rng.randrange(low, high + 1)) + host[place:]
    return rng.choice(SCHEMES) + rng.choice(USERS) + host + rng.choice(PORTS) + rng.choice(TAILS)


def message(marks_at_least=0):
    text = " ".join(address() if rng.random() < 0.8 else rng.choice(["see", "😀", "é", "", "👨‍👩‍👧"]) for _ in range(rng.randrange(1, 4)))
    size = len(text.encode("utf-16-le")) // 2
    marks = []
    for _ in range(rng.randrange(marks_at_least, 4)):
        start = rng.choice([0, rng.randrange(size + 1), -1, size])
        end = max(start, rng.choice([size, start + rng.randrange(size + 2), start]))
        marks.append((start, end, rng.randrange(4), address() if rng.random() < 0.5 else ""))
    return text, marks


def framed(messages):
    def text(value):
        data = value.encode("utf-8")
        return struct.pack("<q", len(data)) + data
    return b"".join(text(body) + struct.pack("<q", len(marks)) + b"".join(struct.pack("<qqq", start, end, kind) + text(url) for start, end, kind, url in marks) for body, marks in messages)


fixed = [(value, [(0, len(value.encode("utf-16-le")) // 2, 0, "")]) for value in
         [scheme + host for scheme in ("", "https://") for host in HOSTS] + [host + port for host in ("example.org", "a", "[::1]", "a.b") for port in PORTS] + ["a.org" + tail for tail in TAILS]
         + ["https://\ufe5b.com", "https://x\u2061y.com", "https://a.\u200b", "https://www.\ufe02:65536", "https://a\u3002\u200b", "https://a.\u00ad:1", "https://x\u04c0y.com", "https://x\u115fy.com", "https://x\uffa0y.com", "https://x\U0001d173y.com", "https://x\u2132y.com", "http://a%\u20d52e.com", "https://a%2\uff45.com", "https://\uff41\uff0fb.com", "https://\uff41\uff1a80.com", "https://\u2100.com", "//\u1e79\ufe64.com", "https://\uff20a.com", "https://a\u2000b.com",
            "http://:80/\u00e9", "http://:99999999999999999999/\u00e9", "http://:/a b", "file://:0/\u0301", "tg://:65536/a b", "http://a@:/\u00e9"]]
fixed += [("see 😀 x.io", [(4, 5, 0, ""), (5, 6, 1, ""), (7, 11, 2, "https://y.io"), (7, 99, 2, "z"), (7, 7, 0, ""), (-1, 3, 0, ""), (0, 3, 3, "")]), ("", [])]


def answers(program, messages, name):
    (out / f"{name}.in").write_bytes(framed(messages))
    subprocess.run([program, out / f"{name}.in", out / f"{name}.out"], check=True)
    data = (out / f"{name}.out").read_bytes()
    at, found = 0, []
    def take(count):
        nonlocal at
        if count > len(data) - at:
            raise SystemExit(f"{name}: incomplete reply for message {len(found) + 1}")
        piece = data[at:at + count]
        at += count
        return piece
    def text():
        take(struct.unpack("<I", take(4))[0])
    while at < len(data):
        start = at
        links = struct.unpack("<I", take(4))[0]
        for _ in range(links):
            text()
            text()
            take(1)
        found.append(data[start:at])
    if len(found) != len(messages):
        raise SystemExit(f"{name}: expected {len(messages)} replies, got {len(found)}")
    return found


messages = fixed + [message() for _ in range(args.count)]
swift = answers(swift_program, messages, "swift")
rust = answers(rust_program, messages, "rust")
different = [(one, a, b) for one, a, b in zip(messages, swift, rust) if a != b]
for one, a, b in different[:10]:
    print("DIFF", repr(one)[:300], "|", a[-80:], "|", b[-80:])
print(f"{len(messages)} messages, {sum(struct.unpack('<I', answer[:4])[0] for answer in swift)} links, {len(different)} differences")
if different:
    raise SystemExit(1)
if args.record:
    lines = [f"{framed([one]).hex()} {answer.hex()}" for one, answer in zip(fixed, swift)]
    (crate / "tests").mkdir(exist_ok=True)
    (crate / "tests/recorded.txt").write_text("\n".join(lines) + "\n")
