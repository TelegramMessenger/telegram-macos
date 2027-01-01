import argparse
import os
import random
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser(description="Compare the Rust CBOR reader and writer with the Swift ones of the app.")
parser.add_argument("out", type=Path, help="directory for build products")
parser.add_argument("--cases", type=int, default=200_000)
parser.add_argument("--seed", type=int, default=4493)
parser.add_argument("--record", type=Path, help="write inputs with the bytes Swift writes back")
args = parser.parse_args()
if args.cases <= 0:
    parser.error("--cases must be positive")
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
source = crate.parents[1] / "packages/PlatformServices/Sources/PlatformLinux/SecurityKeyCBOR.swift"

(out / "main.swift").write_text(r'''
import Foundation

func unhex(_ text: Substring) -> [UInt8] {
    var bytes: [UInt8] = []
    var high: UInt8? = nil
    for c in text.utf8 {
        let v = c <= 57 ? c - 48 : c - 87
        if let h = high { bytes.append(h << 4 | v); high = nil } else { high = v }
    }
    return bytes
}
func hex(_ bytes: [UInt8]) -> String {
    let digits = Array("0123456789abcdef".utf8)
    return String(decoding: bytes.flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] }, as: UTF8.self)
}
func dump(_ value: CBORValue, _ out: inout String) {
    switch value {
    case let .unsigned(v): out += "u\(v);"
    case let .negative(v): out += "n\(v);"
    case let .bytes(v): out += "b\(hex(v));"
    case let .text(v): out += "t\(hex(Array(v.utf8)));"
    case let .list(v): out += "["; v.forEach { dump($0, &out) }; out += "]"
    case let .map(entries):
        out += "{"
        for (_, key, item) in entries.map({ ($0.key.encoded, $0.key, $0.value) }).sorted(by: { $0.0.lexicographicallyPrecedes($1.0) }) {
            dump(key, &out); dump(item, &out); out += value[key] == item ? "+" : "!"
        }
        out += "}"
    case let .flag(v): out += v ? "T;" : "F;"
    case .null: out += "N;"
    }
}
func build(_ words: inout IndexingIterator<[Substring]>) -> CBORValue {
    let word = words.next()!
    let rest = word.dropFirst()
    switch word.first! {
    case "u": return .unsigned(UInt64(rest)!)
    case "n": return .negative(UInt64(rest)!)
    case "b": return .bytes(unhex(rest))
    case "t": return .text(String(decoding: unhex(rest), as: UTF8.self))
    case "l": return .list((0 ..< Int(rest)!).map { _ in build(&words) })
    case "m":
        var entries: [CBORValue: CBORValue] = [:]
        for _ in 0 ..< Int(rest)! { let key = build(&words); entries[key] = build(&words) }
        return .map(entries)
    case "T": return .flag(true)
    case "F": return .flag(false)
    default: return .null
    }
}
while let line = readLine() {
    let rest = line.dropFirst(2)
    if line.hasPrefix("d") {
        if let value = CBORValue(encoded: unhex(rest)) {
            var text = ""
            dump(value, &text)
            print(text, hex(value.encoded))
        } else {
            print("-")
        }
    } else {
        var words = rest.split(separator: " ").makeIterator()
        print(hex(build(&words).encoded))
    }
}
''')
swift = out / "swift-reference"
subprocess.run([os.environ.get("SWIFTC", "swiftc"), "-O", "-wmo", "-module-cache-path", str(out / "modules"), str(source), str(out / "main.swift"), "-o", str(swift)], check=True)
env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"))
subprocess.run(["cargo", "build", "--release", "--offline", "--manifest-path", str(crate / "Cargo.toml"), "--example", "swift_compare"], check=True, env=env)
rust = out / "target/release/examples/swift_compare"

rng = random.Random(args.seed)
TEXTS = ["id", "type", "name", "", "a", "K", "\u212a", "é", "e\u0301", ";", "\u037e", "\u00c5", "\u212b", "A\u030a", "\ud55c", "\u1112\u1161\u11ab", "a\u0323\u0302", "a\u0302\u0323", "\ufffd", "\U0001f600"]
BAD = [b"\xff", b"\xc0\xaf", b"\xed\xa0\x80", b"\xf4\x90\x80\x80", b"\xe2\x82", b"\x80", b"\xf0\x9f\x98", b"\xef\xbb\xbf"]


def head(major, value, width=None):
    if width is None:
        width = 0 if value <= 23 else 1 if value <= 0xff else 2 if value <= 0xffff else 4 if value <= 0xffff_ffff else 8
    if width == 0:
        return bytes([major << 5 | value & 31])
    return bytes([major << 5 | {1: 24, 2: 25, 4: 26, 8: 27}[width]]) + (value % (1 << 8 * width)).to_bytes(width, "big")


def number():
    return rng.choice([0, 1, 23, 24, 255, 256, 65535, 65536, 2**32 - 1, 2**32, 2**64 - 1, rng.randrange(1000)])


def text():
    if rng.random() < 0.15:
        return rng.choice(BAD) + rng.choice(TEXTS).encode()
    return "".join(rng.choice(TEXTS) for _ in range(rng.choice([1, 1, 1, 2, 3]))).encode()


def encoded(depth, loose):
    kind = rng.choice([0, 1, 2, 3, 4, 5, 7] if depth < 6 else [0, 1, 2, 3, 7])
    width = rng.choice([1, 2, 4, 8]) if loose and rng.random() < 0.05 else None
    if kind < 2:
        return head(kind, number(), width)
    if kind < 4:
        body = text() if kind == 3 else rng.randbytes(rng.choice([0, 1, 5, 30]))
        return head(kind, len(body), width) + body
    if kind == 4:
        count = rng.randrange(4)
        return head(4, count, width) + b"".join(encoded(depth + 1, loose) for _ in range(count))
    if kind == 5:
        keys = []
        for _ in range(rng.randrange(5)):
            shape = rng.choice([0, 1, 3, 3, 3])
            body = text() if shape == 3 else b""
            keys.append(head(3, len(body)) + body if shape == 3 else head(shape, number()))
        if not loose or rng.random() < 0.8:
            keys = sorted(set(keys))
        return head(5, len(keys), width) + b"".join(key + encoded(depth + 1, loose) for key in keys)
    return bytes([0xe0 | rng.choice([20, 21, 22, 20, 21, 22, rng.randrange(32)])])


def words(depth):
    kind = rng.choice("unbtlmTFN" if depth < 4 else "unbtTFN")
    if kind in "un":
        return [kind + str(number())]
    if kind == "b":
        return ["b" + rng.randbytes(rng.choice([0, 3, 30, 300])).hex()]
    if kind == "t":
        return ["t" + "".join(rng.choice(TEXTS) for _ in range(rng.randrange(4))).encode().hex()]
    if kind == "l":
        count = rng.randrange(4)
        return ["l%d" % count] + [w for _ in range(count) for w in words(depth + 1)]
    if kind == "m":
        keys = rng.sample(["u0", "u1", "u24", "u256", "n0", "n30"] + ["t" + t.encode().hex() for t in ["", "a", "id", "type", "zz", "é"]], rng.randrange(6))
        return ["m%d" % len(keys)] + [w for key in keys for w in [key, *words(depth + 1)]]
    return [kind]


def line():
    if rng.random() < 0.2:
        return "e " + " ".join(words(0))
    data = bytearray(encoded(0, rng.random() < 0.5))
    if rng.random() < 0.3 and data:
        choice = rng.randrange(4)
        at = rng.randrange(len(data))
        if choice == 0:
            del data[at:]
        elif choice == 1:
            data[at] = rng.randrange(256)
        elif choice == 2:
            data.insert(at, rng.randrange(256))
        else:
            data += rng.randbytes(2)
    return "d " + data.hex()


lines = [line() for _ in range(args.cases)] + ["d " + rng.randbytes(rng.randrange(12)).hex() for _ in range(args.cases // 10)]
feed = ("\n".join(lines) + "\n").encode()
answers = [subprocess.run([program], input=feed, capture_output=True, check=True).stdout.decode().split("\n")[:-1] for program in (swift, rust)]
if len(answers[0]) != len(lines) or len(answers[1]) != len(lines):
    raise SystemExit(f"answers: Swift {len(answers[0])}, Rust {len(answers[1])}, inputs {len(lines)}")
for given, expected, found in zip(lines, *answers):
    if expected != found:
        raise SystemExit(f"difference for {given[:300]}: Swift {expected[:300]}, Rust {found[:300]}")
read = [a for g, a in zip(lines, answers[0]) if g[0] == "d"]
refused = sum(a == "-" for a in read)
print(f"{len(lines)} inputs ({len(read)} read: {len(read) - refused} accepted, {refused} refused; {len(lines) - len(read)} written), seed {args.seed}, zero differences")
if args.record:
    kept = [(g[2:], a.split(" ")[-1]) for g, a in zip(lines, answers[0]) if g[0] == "d" and 2 < len(g) < 120]
    good = [k for k in kept if k[1] != "-"][:150]
    args.record.write_text("".join(f"{a} {b}\n" for a, b in good + [k for k in kept if k[1] == "-"][:80]))
