import argparse
import os
import random
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser(description="Run the Swift sources of the PDF budget and the Rust crate on the same object graphs and end with an error at the first difference.")
parser.add_argument("out", type=Path, help="directory for build products")
parser.add_argument("--cases", type=int, default=200000)
parser.add_argument("--seed", type=int, default=1)
parser.add_argument("--record", type=Path, help="write a small part of the cases with the answers of Swift to this file")
args = parser.parse_args()
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
sources = out / "reference" / "packages" / "ImageDecodeXPC" / "Sources"
REFERENCE = "a12b576316b31f77e4b8670e3c0385fdd161de5f"
archive = subprocess.run(["git", "archive", REFERENCE, "packages/ImageDecodeXPC/Sources"], cwd=crate.parents[1], stdout=subprocess.PIPE, check=True).stdout
(out / "reference").mkdir(exist_ok=True)
subprocess.run(["tar", "xf", "-", "-C", out / "reference"], input=archive, check=True)

DRIVER = r"""
import Foundation
import ImageDecodeValidation

struct Objects {
    var dictionaries: [[(String, Value)]] = []
    var arrays: [[Value]] = []
    var streams: [(dictionary: Int?, image: Data?)] = []
}

struct ListIndex { let index: Int }
struct StreamIndex { let index: Int }
typealias Value = ImageDecodePDFValue<Int, ListIndex, StreamIndex, Data>

struct Reader: ImageDecodePDFReader {
    typealias Dictionary = Int
    typealias List = ListIndex
    typealias Stream = StreamIndex
    typealias Text = Data
    typealias Content = Data
    let objects: Objects

    func identity(_ value: Int) -> UInt { UInt(value) }
    func identity(_ stream: StreamIndex) -> UInt { UInt(stream.index) }
    func count(_ dictionary: Int) -> Int { objects.dictionaries[dictionary].count }
    func count(_ list: ListIndex) -> Int { objects.arrays[list.index].count }
    func value(_ list: ListIndex, _ index: Int) -> Value? { objects.arrays[list.index][index] }
    func forEach(_ dictionary: Int, _ body: (String, Value?) -> Void) {
        for (key, value) in objects.dictionaries[dictionary] { body(key, value) }
    }
    func value(_ dictionary: Int, _ key: String) -> Value? { objects.dictionaries[dictionary].first { $0.0 == key }?.1 }
    func bytes(_ text: Data) -> Data? { text }
    func dictionary(_ stream: StreamIndex) -> Int? { objects.streams[stream.index].dictionary }
    func rawContent(_ stream: StreamIndex) -> (content: Data, count: Int)? { nil }
    func imageContent(_ stream: StreamIndex) -> Data? { objects.streams[stream.index].image }
    func measure(_ content: Data, offset: Int, limit: Int) -> (length: Int, consumed: Int, complete: Bool) { measured(content[(content.startIndex + offset)...]) }
    func integer(_ dictionary: Int, _ key: String) -> Int? {
        guard case let .integer(number)? = value(dictionary, key) else { return nil }
        return number
    }
}

func measured(_ data: Data) -> (length: Int, consumed: Int, complete: Bool) {
    let bytes = [UInt8](data.prefix(5))
    guard bytes.count == 5 else { return (0, 0, false) }
    return (Int(bytes[0]) << 16 | Int(bytes[1]) << 8 | Int(bytes[2]), Int(bytes[3]), bytes[4] & 1 == 1)
}
"""
CONTAINERS = r"""
func hex(_ text: Substring) -> Data {
    let digits = text.drop { $0 == "x" }.utf8.map { byte in UInt8(String(UnicodeScalar(byte)), radix: 16) ?? 0 }
    return Data(stride(from: 0, to: digits.count - 1, by: 2).map { digits[$0] << 4 | digits[$0 + 1] })
}

func value(_ token: Substring) -> Value {
    let rest = token.dropFirst()
    switch token.first {
    case "d": return .dictionary(Int(rest)!)
    case "a": return .array(ListIndex(index: Int(rest)!))
    case "s": return .stream(StreamIndex(index: Int(rest)!))
    case "n": return .name(hex(rest))
    case "t": return .string(Data())
    case "i": return .integer(Int(rest)!)
    case "r": return .real(0)
    case "b": return .boolean(rest == "1")
    case "z": return .null
    case "m": return .missing
    default: return .unreadable
    }
}

func outcome(_ body: () throws -> Void) -> String {
    do {
        try body()
        return "ok"
    } catch ImageDecodeWorkingSet.Failure.busy {
        return "busy"
    } catch {
        return "limit"
    }
}

while let read = readLine() {
    let timed = read.hasPrefix("T "), line = timed ? String(read.dropFirst(2)) : read
    var words = line.split(separator: " ")[...]
    func next() -> Substring { words.removeFirst() }
    func number() -> Int { Int(next())! }
    let mode = next(), maximum = number()
    let shared = number()
    var answer = ""
    if mode == "S" {
        let set = ImageDecodeWorkingSet(budget: ImageDecodeOutputBudget(maximumBytes: shared), maximumBytes: maximum)
        let data = hex(next())
        guard let scan = ImageDecodePDFStreamScan(data) else { print("noscan"); continue }
        let result = outcome { try set.reserve(structuresOf: scan, in: data) { structure, _ in measured(data[structure.start...]) } }
        print(result, set.bytes)
        continue
    }
    let input = number()
    var objects = Objects()
    for _ in 0 ..< number() {
        objects.dictionaries.append((0 ..< number()).map { _ in (String(decoding: hex(next()), as: UTF8.self), value(next())) })
    }
    for _ in 0 ..< number() { objects.arrays.append((0 ..< number()).map { _ in value(next()) }) }
    for _ in 0 ..< number() {
        let dictionary = Int(next()), image = next()
        objects.streams.append((dictionary, image == "-" ? nil : hex(image)))
    }
    var encoded: [UInt: Data] = [:]
    for _ in 0 ..< number() {
        let stream = UInt(number())
        encoded[stream] = hex(next())
    }
    let page = number()
    let inline = (0 ..< number()).map { _ in (number(), number()) }
    func run() -> ImageDecodePDFBudget<Reader> {
        let set = ImageDecodeWorkingSet(budget: ImageDecodeOutputBudget(maximumBytes: shared), maximumBytes: maximum)
        let budget = ImageDecodePDFBudget(reader: Reader(objects: objects), workingSet: set, inputBytes: input)
        let result = outcome {
            try budget.reserve(page: page, encodedStreams: encoded)
            for (stream, bytes) in inline { try budget.reserve(inlineImage: StreamIndex(index: stream), contentBytes: bytes) }
        }
        answer = ([result, String(set.bytes)] + budget.contentStreams.map { String($0.index) }).joined(separator: " ")
        return budget
    }
    if timed {
        let times = (0 ..< 101).map { _ -> Double in
            let start = DispatchTime.now().uptimeNanoseconds
            _ = run()
            return Double(DispatchTime.now().uptimeNanoseconds - start) / 1000
        }.sorted()
        print("\((times[50] * 10).rounded() / 10):\(answer.prefix { $0 != " " })")
    } else {
        _ = run()
        print(answer)
    }
}
"""

swiftc = os.environ.get("SWIFTC", "swiftc")
core = sources / "ImageDecodeCore"
flags = ["-O", "-module-cache-path", str(out / "modules")]
subprocess.run([swiftc, *flags, "-wmo", "-parse-as-library", "-emit-object", "-emit-module", "-module-name", "ImageDecodeValidation",
                "-emit-module-path", out / "ImageDecodeValidation.swiftmodule", *sorted((sources / "ImageDecodeValidation").glob("*.swift")),
                "-o", out / "validation.o"], check=True, cwd=out)
budget_source = (core / "ImageDecodePDFBudget.swift").read_text(encoding="utf-8")
(out / "main.swift").write_text(DRIVER + CONTAINERS, encoding="utf-8")
(out / "budget.swift").write_text(budget_source, encoding="utf-8")
subprocess.run([swiftc, *flags, "-I", out, out / "main.swift", out / "budget.swift", core / "ImageDecodeWorkingSet.swift",
                core / "ImageDecodeOutputBudget.swift", core / "ImageDecodeServiceAdmission.swift", out / "validation.o",
                "-o", out / "swift-budget"], check=True, cwd=out)
env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"), RUSTFLAGS="-C overflow-checks=on")
subprocess.run(["cargo", "build", "--release", "--offline", "--manifest-path", crate / "Cargo.toml", "--example", "budget"], env=env, check=True)

rng = random.Random(args.seed)
KEYS = ["Subtype", "Width", "W", "Height", "H", "BitsPerComponent", "BPC", "Filter", "F", "DecodeParms", "DP", "Parent", "Resources",
        "Contents", "CharProcs", "PatternType", "XObject", "Other"]
NAMES = ["Image", "Form", "FlateDecode", "Fl", "LZWDecode", "LZW", "RunLengthDecode", "RL", "ASCIIHexDecode", "AHx", "ASCII85Decode",
         "A85", "DCTDecode", "DCT", "JPXDecode", "CCITTFaxDecode", "CCF", "Crypt", ""]
NUMBERS = [-1, 0, 1, 2, 3, 8, 9, 10, 12, 15, 16, 32, 33, 64, 1000, 65536, 65537, 1 << 40]


def hexed(data):
    return "x" + data.hex()


def name(text=None):
    return "n" + hexed((rng.choice(NAMES) if text is None else text).encode())


def measure_bytes():
    length = rng.choice([0, 1, 100, 1 << 16, 1 << 20, (1 << 24) - 1])
    return length.to_bytes(3, "big") + bytes([rng.randrange(8), rng.randrange(2)]) + bytes(rng.randrange(4))


def jpeg():
    width, height, bits = rng.choice(NUMBERS[2:-2]), rng.choice(NUMBERS[2:-2]), rng.choice([8, 12, 16])
    data = b"\xff\xd8\xff\xc0\x00\x0b" + bytes([bits]) + (height & 65535).to_bytes(2, "big") + (width & 65535).to_bytes(2, "big") + b"\x01\x01\x11\x00\xff\xda"
    return data[:rng.randrange(len(data) + 1)] if rng.random() < 0.2 else data


def graph_case():
    dictionaries, arrays, streams = rng.randrange(1, 9), rng.randrange(1, 6), rng.randrange(1, 6)

    def value():
        kind = rng.choices("dasntirbzmu", weights=[10, 8, 10, 12, 1, 14, 1, 4, 2, 1, 1])[0]
        if kind == "d":
            return f"d{rng.randrange(dictionaries)}"
        if kind == "a":
            return f"a{rng.randrange(arrays)}"
        if kind == "s":
            return f"s{rng.randrange(streams)}"
        if kind == "n":
            return name()
        if kind == "i":
            return f"i{rng.choice(NUMBERS)}"
        if kind == "b":
            return f"b{rng.randrange(2)}"
        return kind

    def shaped(key):
        if rng.random() < 0.08:
            return value()
        if key == "Subtype":
            return name(rng.choice(["Image", "Image", "Form", "XML"]))
        if key in ("Width", "W", "Height", "H"):
            return f"i{rng.choice([1, 2, 16, 1000, 8000, 65536, 65537, 0])}"
        if key in ("BitsPerComponent", "BPC"):
            return f"i{rng.choice([1, 8, 16, 32, 33, 0])}"
        if key in ("Filter", "F"):
            return f"a{rng.randrange(arrays)}" if rng.random() < 0.3 else name(rng.choice(NAMES[2:]))
        if key in ("DecodeParms", "DP"):
            return rng.choice([f"d{rng.randrange(dictionaries)}", f"a{rng.randrange(arrays)}", "z", "m"])
        if key in ("Predictor", "Columns", "Rows", "Colors"):
            return f"i{rng.choice(NUMBERS)}"
        if key == "EndOfBlock":
            return rng.choice(["b0", "b0", "b1", "i0"])
        return value()

    keys = KEYS + ["Predictor", "Columns", "Rows", "Colors", "EndOfBlock"]
    words = [str(dictionaries)]
    for _ in range(dictionaries):
        chosen = rng.sample(keys, rng.randrange(8))
        if rng.random() < 0.05 and chosen:
            chosen.append(chosen[0])
        words.append(str(len(chosen)))
        for key in chosen:
            words += [hexed(key.encode()), shaped(key)]
    words.append(str(arrays))
    for _ in range(arrays):
        count = rng.choice([0, 1, 1, 2, 3, 8, 9])
        kind = rng.choice(["names", "parameters", "any"])
        words.append(str(count))
        for _ in range(count):
            if rng.random() < 0.1 or kind == "any":
                words.append(value())
            elif kind == "names":
                words.append(name(rng.choice(NAMES[2:-2])))
            else:
                words.append(rng.choice([f"d{rng.randrange(dictionaries)}", "z"]))
    words.append(str(streams))
    for _ in range(streams):
        words += [str(rng.randrange(dictionaries)) if rng.random() < 0.95 else "-", hexed(jpeg()) if rng.random() < 0.8 else "-"]
    encoded = rng.sample(range(streams), rng.randrange(streams + 1))
    words.append(str(len(encoded)))
    for stream in encoded:
        data = measure_bytes() + (rng.choice([b"", b"/Filter", b"Filter /Fl", b"/F#69lter"]) if rng.random() < 0.3 else b"")
        words += [str(stream), hexed(data)]
    words.append(str(rng.randrange(dictionaries)))
    inline = rng.randrange(3) if rng.random() < 0.2 else 0
    words.append(str(inline))
    for _ in range(inline):
        words += [str(rng.randrange(streams)), str(rng.choice([0, 100, 1 << 20, 1 << 28, 1 << 29]))]
    maximum = rng.choice([512 << 20, 512 << 20, 512 << 20, 1 << 20, 1 << 24])
    shared = rng.choice([512 << 20, 512 << 20, 1 << 20, 1 << 14])
    size = rng.choice([0, 100, 1000, 1 << 20, 64 << 20, 1 << 28])
    return f"P {maximum} {shared} {size} " + " ".join(words)


def scan_case():
    data = b""
    for number in range(rng.randrange(1, 6)):
        name_ = rng.choice([b"/ObjStm", b"/XRef", b"/XObject", b"/Other"])
        filtered = rng.choice([b"", b"/Filter /FlateDecode", b"/Filter/Fl", b"/Filter /LZWDecode", b"/Filter [/FlateDecode]"])
        body = measure_bytes() + bytes(rng.randrange(6))
        data += b"%d 0 obj <<%s %s /Length %d>>\nstream\n" % (number + 1, b"/Type " + name_, filtered, len(body)) + body + b"\nendstream endobj\n"
    if rng.random() < 0.3:
        at = rng.randrange(len(data))
        data = data[:at] + bytes([rng.randrange(256)]) + data[at + rng.randrange(2):]
    return f"S {rng.choice([512 << 20, 1 << 20, 1 << 24])} {rng.choice([512 << 20, 1 << 14])} {hexed(data)}"


cases = [graph_case() if rng.random() < 0.85 else scan_case() for _ in range(args.cases)]
text = "".join(case + "\n" for case in cases).encode()
swift = subprocess.run([out / "swift-budget"], input=text, stdout=subprocess.PIPE, check=True).stdout.decode().splitlines()
rust = subprocess.run([out / "target" / "release" / "examples" / "budget"], input=text, stdout=subprocess.PIPE, check=True).stdout.decode().splitlines()
assert len(swift) == len(rust) == len(cases), (len(swift), len(rust), len(cases))
for case, expected, got in zip(cases, swift, rust):
    if expected != got:
        raise SystemExit(f"difference: Swift {expected} Rust {got}\n{case}")
kinds = {}
for case, line in zip(cases, swift):
    key = case[0] + " " + line.split()[0]
    kinds[key] = kinds.get(key, 0) + 1
print(f"seed {args.seed}: {len(cases)} cases, 0 differences, {dict(sorted(kinds.items()))}")


def page_of(images):
    dictionaries = [[("Resources", "d1"), ("Contents", f"s{images}")], [("XObject", "d2")], [(f"Im{n}", f"s{n}") for n in range(images)], []]
    for _ in range(images):
        dictionaries.append([("Subtype", name("Image")), ("Width", "i64"), ("Height", "i64"), ("BitsPerComponent", "i8"),
                             ("Filter", name("FlateDecode")), ("DecodeParms", f"d{len(dictionaries) + 1}")])
        dictionaries.append([("Predictor", "i12"), ("Columns", "i64"), ("Colors", "i3")])
    at = [4 + 2 * n for n in range(images)] + [3]
    words = [str(len(dictionaries))]
    for entries in dictionaries:
        words.append(str(len(entries)))
        for key, value_ in entries:
            words += [hexed(key.encode()), value_]
    words += ["0", str(len(at))]
    for dictionary in at:
        words += [str(dictionary), "-"]
    words += ["0", "0", "0"]
    return f"T P {512 << 20} {512 << 20} 16 " + " ".join(words)


sizes = [1, 40, 1500]
timed = "".join(page_of(images) + "\n" for images in sizes).encode()
swift_times = subprocess.run([out / "swift-budget"], input=timed, stdout=subprocess.PIPE, check=True).stdout.decode().split()
rust_times = subprocess.run([out / "target" / "release" / "examples" / "budget"], input=timed, stdout=subprocess.PIPE, check=True).stdout.decode().split()
for images, expected, got in zip(sizes, swift_times, rust_times):
    print(f"page with {images} images, median of 101, microseconds: Swift {expected} Rust {got}")
if args.record:
    step = max(1, len(cases) // 200)
    args.record.write_text("".join(f"{case}\t{line}\n" for case, line in zip(cases[::step], swift[::step])), encoding="utf-8")
