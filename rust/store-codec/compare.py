import argparse
import os
import random
import struct
import subprocess
from pathlib import Path

crate = Path(__file__).resolve().parent
sources = crate.parent.parent / "packages/LoomStore/Sources/LoomStore"
shim = r"""
import Foundation

public struct Spans { public var string: String }
public struct LoomShape { static func of(sorted keys: [String]) -> [String] { keys } }
public struct LoomRecord {
    var keys: [String]
    var values: [Value]
    init(shape: [String], values: [Value]) { (keys, self.values) = (shape, values) }
}
public indirect enum Value {
    case null, bool(Bool), int(Int), double(Double), string(String), spans(Spans), list([Value]), record(LoomRecord)
}
public enum LoomStoreError: Error { case quota, value }
public struct LoomStoreLimits { var maxKeys: Int; var maxKeyBytes: Int }
"""
program = r"""
import Foundation

func bytes(_ text: Substring) -> [UInt8] {
    var result: [UInt8] = [], high: UInt8?
    for c in text.utf8 {
        let digit = c < 58 ? c - 48 : c - 87
        if let h = high { result.append(h << 4 | digit); high = nil } else { high = digit }
    }
    return result
}
func hex<S: Sequence>(_ data: S) -> String where S.Element == UInt8 {
    let digits = Array("0123456789abcdef".utf8)
    var result: [UInt8] = []
    for byte in data { result.append(digits[Int(byte >> 4)]); result.append(digits[Int(byte & 15)]) }
    return String(decoding: result, as: UTF8.self)
}

struct Parser {
    let text: [UInt8]
    var at = 0
    mutating func until(_ end: UInt8) -> Substring {
        let start = at
        while text[at] != end { at += 1 }
        defer { at += 1 }
        return Substring(String(decoding: text[start ..< at], as: UTF8.self))
    }
    mutating func value() -> Value {
        let tag = text[at]
        at += 1
        switch tag {
        case UInt8(ascii: "t"): return .bool(true)
        case UInt8(ascii: "f"): return .bool(false)
        case UInt8(ascii: "i"): return .int(Int(until(UInt8(ascii: ";")))!)
        case UInt8(ascii: "d"): return .double(Double(bitPattern: UInt64(until(UInt8(ascii: ";")), radix: 16)!))
        case UInt8(ascii: "s"): return .string(String(decoding: bytes(until(UInt8(ascii: ";"))), as: UTF8.self))
        case UInt8(ascii: "["):
            var items: [Value] = []
            while text[at] != UInt8(ascii: "]") { items.append(value()) }
            at += 1
            return .list(items)
        case UInt8(ascii: "{"):
            var keys: [String] = [], values: [Value] = []
            while text[at] != UInt8(ascii: "}") {
                keys.append(String(decoding: bytes(until(UInt8(ascii: ":"))), as: UTF8.self))
                values.append(value())
            }
            at += 1
            return .record(LoomRecord(shape: keys, values: values))
        default: return .null
        }
    }
}

func describe(_ value: Value, _ out: inout String) {
    switch value {
    case .null: out += "n"
    case let .bool(b): out += b ? "t" : "f"
    case let .int(i): out += "i\(i);"
    case let .double(d): out += "d" + String(d.bitPattern, radix: 16) + ";"
    case let .string(s): out += "s" + hex(s.utf8) + ";"
    case let .spans(s): describe(.string(s.string), &out)
    case let .list(items):
        out += "["
        for item in items { describe(item, &out) }
        out += "]"
    case let .record(record):
        out += "{"
        for (key, item) in zip(record.keys, record.values) {
            out += hex(key.utf8) + ":"
            describe(item, &out)
        }
        out += "}"
    }
}

while let line = readLine() {
    let parts = line.split(separator: " ", omittingEmptySubsequences: false)
    var out = ""
    switch parts[0] {
    case "d":
        if let value = LoomStoreCodec.decode(Data(bytes(parts[1]))) { describe(value, &out) } else { out = "nil" }
    case "e":
        var parser = Parser(text: Array(parts[2].utf8))
        switch LoomStoreCodec.encodeChecked(parser.value(), limit: Int(parts[1])!) {
        case let .success(data): out = hex(data)
        case let .failure(error): out = "\(error)"
        }
    default:
        let limits = LoomStoreLimits(maxKeys: Int(parts[1])!, maxKeyBytes: Int(parts[2])!)
        let data = Data(bytes(parts[3]))
        if let entries = LoomStoreCodec.decodeBlob(data, limits: limits) {
            for key in entries.keys.sorted() {
                let (value, slice) = entries[key]!
                out += hex(key.utf8) + "="
                describe(value, &out)
                out += "@\(slice.startIndex - data.startIndex)..\(slice.endIndex - data.startIndex);"
            }
        } else {
            out = "nil"
        }
    }
    print(out)
}
"""

texts = ["", "a", "b", "title", "done", "id", "ß", "é", "e\u0301", "Å", "A\u030a", "\u212b", "Ω", "\u2126", "한", "\u1112\u1161\u11ab",
         "😀", "👨‍👩‍👧", "a\u0301\u0327", "a\u0327\u0301", "שלום", "مرحبا", "a b", "~", "\u007f", "\u0085", "\u00ad", "\u200b",
         "\u2028", "\ue000", "\ufeff", "\ufeffx", "\U000e0001", "\u0378", "\U0001fae9", "\n", "\x00", "Z", "z", "\u09dc", "\u09dc\u09c7", "\u09a1\u09bc", "\u0958", "\u0915\u093c", "\u0f43", "\ufb1d", "x" * 255, "x" * 256, "x" * 257]


def varint(number):
    out = bytearray()
    while number >= 0x80:
        out.append(number & 0x7F | 0x80)
        number >>= 7
    out.append(number)
    return bytes(out)


def packed(text):
    raw = text if isinstance(text, bytes) else text.encode()
    return varint(len(raw)) + raw


def value(random_, depth=0):
    kind = random_.randrange(6 if depth > 3 else 8)
    if kind == 0:
        return "n"
    if kind == 1:
        return random_.choice("tf")
    if kind == 2:
        return f"i{random_.choice([0, 1, -1, 63, 64, -64, -65, 2**31, 2**63 - 1, -2**63, random_.randrange(-10**6, 10**6)])};"
    if kind == 3:
        number = random_.choice([0.0, -0.0, 1.5, -2.25, float("inf"), float("-inf"), float("nan"), 1e308, 5e-324, random_.random()])
        return f"d{struct.unpack('<Q', struct.pack('<d', number))[0]:x};"
    if kind in (4, 5):
        return f"s{random_.choice(texts).encode().hex()};"
    if kind == 6:
        return "[" + "".join(value(random_, depth + 1) for _ in range(random_.randrange(5))) + "]"
    keys = random_.sample(texts, random_.randrange(5))
    if random_.random() < 0.5:
        keys.sort()
    return "{" + "".join(f"{key.encode().hex()}:{value(random_, depth + 1)}" for key in keys) + "}"


def raw(random_, depth=0):
    kind = random_.randrange(6 if depth > 3 else 8)
    if kind < 3:
        return bytes([kind])
    if kind == 3:
        return b"\x03" + varint(random_.choice([0, 1, 127, 128, 2**32, 2**64 - 1]))
    if kind == 4:
        return b"\x04" + struct.pack("<d", random_.choice([0.0, 2.5, float("inf"), float("nan")]))
    if kind == 5:
        return b"\x05" + packed(random_.choice(texts + [b"\xff", b"\xc0\x80", b"\xed\xa0\x80"]))
    if kind == 6:
        count = random_.randrange(4)
        return b"\x06" + varint(count) + b"".join(raw(random_, depth + 1) for _ in range(count))
    keys = random_.sample(texts, random_.randrange(4))
    if random_.random() < 0.8:
        keys.sort(key=lambda key: key.encode())
    return b"\x07" + varint(len(keys)) + b"".join(packed(key) + raw(random_, depth + 1) for key in keys)


def damaged(random_, data):
    choice = random_.randrange(6)
    if choice == 0 and data:
        return data[: random_.randrange(len(data))]
    if choice == 1 and data:
        at = random_.randrange(len(data))
        return data[:at] + bytes([random_.randrange(256)]) + data[at + 1 :]
    if choice == 2:
        return data + bytes([random_.randrange(256)])
    if choice == 3:
        return random_.randbytes(random_.randrange(24))
    return data


def blob(random_):
    keys = random_.sample(texts, random_.randrange(5))
    if random_.random() < 0.8:
        keys.sort(key=lambda key: key.encode())
    body = b"".join(packed(key) + raw(random_, 1) for key in keys)
    count = len(keys) if random_.random() < 0.95 else len(keys) + 1
    return (b"LST1" if random_.random() < 0.95 else b"LST2") + varint(count) + body


def limits():
    cases = []
    for depth in (16, 17):
        cases.append("d " + (b"\x06\x01" * depth + b"\x00").hex())
        cases.append(f"e {1 << 30} " + "[" * depth + "n" + "]" * depth)
    for count in (99_999, 100_000):
        cases.append("d " + (b"\x06" + varint(count) + bytes(count)).hex())
        cases.append(f"e {1 << 30} [" + "n" * count + "]")
    for size in (1 << 20, (1 << 20) + 1):
        cases.append("d " + (b"\x05" + varint(size) + b"a" * size).hex())
        cases.append(f"e {1 << 30} s" + "61" * size + ";")
    for limit in (3, 4, 5):
        cases.append(f"e {limit} [nnn]")
        cases.append(f"e {limit} [s616263;]")
    for huge in (2**32, 2**63, 2**64 - 1):
        for tag in (b"\x05", b"\x06", b"\x07"):
            cases.append("d " + (tag + varint(huge)).hex())
        cases.append("b 5000 256 " + (b"LST1" + varint(huge)).hex())
    cases.append("d " + (b"\x03" + b"\xff" * 9 + b"\x02").hex())
    cases.append("d " + (b"\x03" + b"\x80" * 10 + b"\x00").hex())
    for keys, most in ((2, 2), (3, 2)):
        body = b"".join(packed(chr(97 + index)) + b"\x00" for index in range(keys))
        cases.append(f"b {most} 256 " + (b"LST1" + varint(keys) + body).hex())
    for length in (256, 257):
        cases.append("b 5000 256 " + (b"LST1\x01" + packed("k" * length) + b"\x00").hex())
    return cases


def generated(count, seed):
    random_ = random.Random(seed)
    for _ in range(count):
        kind = random_.randrange(3)
        if kind == 0:
            yield f"e {random_.choice([1 << 30, random_.randrange(60)])} {value(random_)}"
        elif kind == 1:
            yield "d " + damaged(random_, raw(random_)).hex()
        else:
            yield f"b {random_.choice([5000, 2])} {random_.choice([256, 3])} " + damaged(random_, blob(random_)).hex()


def build(out):
    codec = (sources / "LoomStoreCodec.swift").read_text(encoding="utf-8").replace("import LoomCore\n", "")
    keys = (sources / "LoomStoreLimits.swift").read_text(encoding="utf-8")
    start = keys.index("enum LoomStoreKey {")
    (out / "Codec.swift").write_text(codec + "\n" + keys[start : keys.index("\n}\n", start) + 3], encoding="utf-8")
    (out / "Shim.swift").write_text(shim, encoding="utf-8")
    (out / "main.swift").write_text(program, encoding="utf-8")
    subprocess.run(["swiftc", "-O", "-module-cache-path", out / "modules", "Shim.swift", "Codec.swift", "main.swift", "-o", "reference"], cwd=out, check=True)
    return out / "reference"


def answers(reference, cases):
    return subprocess.run([reference], input="\n".join(cases) + "\n", capture_output=True, text=True, check=True).stdout.split("\n")[: len(cases)]


timer = r"""
import Foundation

func time(_ work: () -> Void) -> String {
    var times: [Double] = []
    for _ in 0 ..< 9 {
        let start = DispatchTime.now().uptimeNanoseconds
        work()
        times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
    }
    return String(format: "%.3f ms", times.sorted()[4])
}

for path in CommandLine.arguments.dropFirst() {
    let data = FileManager.default.contents(atPath: path)!
    let limits = LoomStoreLimits(maxKeys: 5000, maxKeyBytes: 256)
    let entries = LoomStoreCodec.decodeBlob(data, limits: limits)!
    let (value, one) = entries[entries.keys.sorted()[0]]!
    print("\(data.count) bytes: store \(time { _ = LoomStoreCodec.decodeBlob(data, limits: limits) }), value read \(time { _ = LoomStoreCodec.decode(one) }), value write \(time { _ = LoomStoreCodec.encode(value) })")
}
print(try! String(contentsOfFile: "/proc/self/status", encoding: .utf8).split(separator: "\n").first { $0.hasPrefix("VmHWM") }!)
"""


def store(values, rows):
    def record(index):
        text = f"Задача номер {index} buy milk".encode()
        return b"\x07\x03" + packed("done") + b"\x02" + packed("id") + b"\x03" + varint(index * 2) + packed("title") + b"\x05" + packed(text)

    value = b"\x06" + varint(rows) + b"".join(record(index) for index in range(rows))
    return b"LST1" + varint(values) + b"".join(packed(f"list{index}") + value for index in range(values))


parser = argparse.ArgumentParser()
parser.add_argument("out", type=Path)
parser.add_argument("--cases", type=int, default=200_000)
parser.add_argument("--seed", type=int, default=1)
parser.add_argument("--no-rust", action="store_true", help="write Swift's answers only")
arguments = parser.parse_args()
arguments.out.mkdir(parents=True, exist_ok=True)
reference = build(arguments.out)
recorded = list(generated(600, 0)) + [case for case in limits() if len(case) < 2000]
(crate / "tests/swift.tsv").write_text("".join(f"{case}\t{answer}\n" for case, answer in zip(recorded, answers(reference, recorded))), encoding="utf-8")
cases = limits() + list(generated(arguments.cases, arguments.seed))
expected = answers(reference, cases)
(arguments.out / "all.tsv").write_text("".join(f"{case}\t{answer}\n" for case, answer in zip(cases, expected)), encoding="utf-8")
files = []
for name, values, rows in (("small", 1, 20), ("value", 1, 14_000), ("store", 5, 14_000)):
    files.append(arguments.out / f"{name}.store")
    files[-1].write_bytes(store(values, rows))
(arguments.out / "main.swift").write_text(timer, encoding="utf-8")
subprocess.run(["swiftc", "-O", "-module-cache-path", arguments.out / "modules", "Shim.swift", "Codec.swift", "main.swift", "-o", "timer"], cwd=arguments.out, check=True)
print("Swift")
for chosen in (files, files[-1:]):
    print(subprocess.run([arguments.out / "timer", *chosen], capture_output=True, text=True, check=True).stdout)
print(len(cases), "cases,", sum(answer == "nil" for answer in expected), "refused readings;", len(recorded), "recorded")
if not arguments.no_rust:
    subprocess.run(["cargo", "test", "--release", "--offline", "-p", "telegram-store-codec", "--test", "swift", "gives", "--", "--nocapture"], cwd=crate.parent, env={**os.environ, "STORE_CODEC_CASES": str((arguments.out / "all.tsv").resolve()), "RUSTFLAGS": "-C overflow-checks=on"}, check=True)
