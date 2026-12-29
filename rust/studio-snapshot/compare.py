import argparse
import plistlib
import random
import struct
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser(description="Compare the Rust crate with the Swift code on the same inputs, byte for byte. Requires Git history through abe8be161.")
parser.add_argument("out", type=Path, help="directory for build products")
parser.add_argument("--count", type=int, default=100_000, help="number of random inputs")
parser.add_argument("--seed", type=int, default=1)
args = parser.parse_args()
if args.count < 0:
    parser.error("--count must be nonnegative")
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
core = "abe8be161dc45d21a405f7cf8e652b3e75714224:packages/AssistantStudio/Sources/StudioCore/"
rng = random.Random(args.seed)


def function(file, head):
    text = subprocess.check_output(["git", "show", core + file], cwd=crate, encoding="utf-8")
    start = text.index(head)
    indent = text[text.rindex("\n", 0, start) + 1: start]
    return text[start: text.index("\n" + indent + "}", start) + len(indent) + 2]


DRIVER = r'''
import Foundation

enum DraftStore {
    static let maxFileBytes = 128 * 1024
    static let maxAssetBytes = 4 << 20
    static let maxFiles = 192
    static let maxTotalBytes = 16 << 20
    static let assetExtensions = Set(["png", "jpg", "jpeg", "usdz", "obj", "glb", "gltf", "wav", "caf", "m4a", "aac"])
    static func fileLimit(for path: String) -> Int { path.hasPrefix("assets/") ? maxAssetBytes : maxFileBytes }
    ALLOWED
}

enum StudioSnapshot {
    static let maximumBytes = DraftStore.maxTotalBytes + (64 << 10)
    DECODE
    INTEGER
}

@main enum Compare {
    static func main() {
        let input = FileHandle.standardInput.readDataToEndOfFile()
        let mode = CommandLine.arguments.dropFirst().first ?? ""
        if mode == "time" {
            var best = UInt64.max
            for _ in 0 ..< 25 {
                let start = DispatchTime.now().uptimeNanoseconds
                guard StudioSnapshot.decode(input) != nil else { fatalError() }
                best = min(best, DispatchTime.now().uptimeNanoseconds - start)
            }
            print(String(format: "%.1f", Double(best) / 1000))
            return
        }
        var at = 0
        var output = Data()
        func put(_ value: Int) {
            var word = UInt32(truncatingIfNeeded: value).littleEndian
            withUnsafeBytes(of: &word) { output.append(contentsOf: $0) }
        }
        while at < input.count {
            let count = (0 ..< 4).reduce(0) { $0 | Int(input[at + $1]) << (8 * $1) }
            at += 4
            let bytes = input.subdata(in: at ..< at + count)
            at += count
            guard let files = StudioSnapshot.decode(bytes) else {
                if mode != "write" { put(0xffff_ffff) }
                continue
            }
            if mode == "write" {
                let encoder = PropertyListEncoder()
                encoder.outputFormat = .binary
                let written = try! encoder.encode(files)
                put(written.count)
                output.append(written)
                continue
            }
            put(files.count)
            for (path, data) in files.sorted(by: { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }) {
                put(path.utf8.count)
                output.append(contentsOf: path.utf8)
                put(data.count)
                output.append(data)
            }
        }
        FileHandle.standardOutput.write(output)
    }
}
'''

driver = (DRIVER.replace("ALLOWED", function("DraftStore.swift", "package static func allowedPath"))
          .replace("DECODE", function("StudioSnapshot.swift", "package static func decode("))
          .replace("INTEGER", function("StudioSnapshot.swift", "private static func integer(")))
(out / "driver.swift").write_text(driver.replace("package static func", "static func"))
subprocess.run(["swiftc", "-O", "-parse-as-library", "-o", str(out / "swift"), str(out / "driver.swift")], check=True)
subprocess.run(["cargo", "build", "--release", "-q", "-p", "telegram-studio-snapshot", "--example", "decode",
                "--target-dir", str(out / "target")], cwd=crate.parent, check=True)

PARTS = ["plugin.json", "documents", "l10n", "tests", "assets", "a", "B", "main.loom", "en.json", "x.test.loom",
         "x.mock.loom", "x.mock.json", "i.png", "I.PNG", "m.glb", "s.wav", "t.txt", ".hidden", "end.", "", "é", "a b", "-_"]


def path():
    if rng.random() < 0.6:
        return rng.choice(["plugin.json", "documents/main.loom", "documents/Main.loom", "documents/a/b/c.loom",
                           "l10n/en.json", "tests/a.test.loom", "tests/a.mock.json", "assets/i.png", "assets/I.PNG",
                           "assets/m.usdz", "assets/a." + rng.choice(["gltf", "Aac", "caf", "jpeg", "gif"])])
    return "/".join(rng.choice(PARTS) for _ in range(rng.choice([1, 2, 2, 3, 4, 5])))


def files():
    found = {}
    for _ in range(rng.choice([0, 1, 1, 2, 3, 5, 9])):
        size = rng.choice([0, 1, 14, 15, 16, 100, 255, 256, 300])
        found[path()] = bytes(rng.getrandbits(8) for _ in range(size))
    return found


def damaged(data):
    data = bytearray(data)
    for _ in range(rng.choice([1, 1, 2, 4])):
        place = rng.randrange(len(data)) if rng.random() < 0.6 else max(0, len(data) - 1 - rng.randrange(48))
        what = rng.randrange(5)
        if what == 0:
            data[place] ^= 1 << rng.randrange(8)
        elif what == 1:
            data[place] = rng.choice([0, 1, 8, 9, 15, 0x1f, 0x4f, 0x5f, 0xdf, 0x13, 0x14, 255])
        elif what == 2:
            data[place] = rng.getrandbits(8)
        elif what == 3:
            del data[place]
        else:
            data.insert(place, rng.getrandbits(8))
        if not data:
            break
    return bytes(data)


def edges():
    long_name = "documents/" + "a" * 185
    for found in [{}, {long_name + ".loom": b""}, {long_name + "a.loom": b""},
                  {"plugin.json": bytes(128 * 1024)}, {"plugin.json": bytes(128 * 1024 + 1)},
                  {"assets/a.png": bytes(4 << 20)}, {"assets/a.png": bytes((4 << 20) + 1)},
                  {f"assets/{n}.png": bytes([n]) * (4 << 20) for n in range(4)},
                  {f"assets/{n}.png": bytes([n]) * (4 << 20) for n in range(5)},
                  {f"documents/{n}.loom": b"x" for n in range(192)}, {f"documents/{n}.loom": b"x" for n in range(193)},
                  {"documents/A.loom": b"1", "documents/a.loom": b"2"}]:
        yield plistlib.dumps(found, fmt=plistlib.FMT_BINARY)
    for other in [[], "text", 1, {"plugin.json": "not data"}, {"plugin.json": 1}, {"é": b""}]:
        yield plistlib.dumps(other, fmt=plistlib.FMT_BINARY)
    yield b""
    yield b"bplist00" + bytes(40)


def inputs():
    yield from edges()
    for _ in range(args.count):
        data = plistlib.dumps(files(), fmt=plistlib.FMT_BINARY, sort_keys=rng.random() < 0.5)
        yield damaged(data) if rng.random() < 0.6 else data


def answers(data):
    data = memoryview(data)
    at = 0
    while at < len(data):
        start = at
        if len(data) - at < 4:
            raise SystemExit("incomplete snapshot reply header")
        count = struct.unpack_from("<I", data, at)[0]
        at += 4
        for _ in range(0 if count == 0xffffffff else count * 2):
            if len(data) - at < 4:
                raise SystemExit("incomplete snapshot field header")
            at += 4 + struct.unpack_from("<I", data, at)[0]
            if at > len(data):
                raise SystemExit("incomplete snapshot field body")
        yield data[start:at]


def framed(cases):
    return b"".join(struct.pack("<I", len(case)) + case for case in cases)


def run(binary, data, *options):
    return subprocess.run([binary, *options], input=data, stdout=subprocess.PIPE, check=True).stdout


BATCH_BYTES = 16 * 1024 * 1024
BATCH_CASES = 4096


def batches(values):
    batch, size = [], 0
    for value in values:
        length = len(value) + 4
        if batch and (size + length > BATCH_BYTES or len(batch) == BATCH_CASES):
            yield batch
            batch, size = [], 0
        batch.append(value)
        size += length
    if batch:
        yield batch


def writer_frames(data):
    at = 0
    while at < len(data):
        if len(data) - at < 4:
            raise SystemExit("incomplete Swift writer frame header")
        length = struct.unpack_from("<I", data, at)[0]
        end = at + 4 + length
        if end > len(data):
            raise SystemExit("incomplete Swift writer frame body")
        yield data[at + 4:end]
        at = end


def compare_batch(cases):
    stream = framed(cases)
    swift, rust = [list(answers(run(binary, stream)))
                   for binary in (out / "swift", out / "target/release/examples/decode")]
    if len(swift) != len(cases) or len(rust) != len(cases):
        raise SystemExit(f"expected {len(cases)} replies, got Swift {len(swift)} and Rust {len(rust)}")
    return swift, rust


refused_reply = b"\xff\xff\xff\xff"
original_count = rewritten = accepted = differing = 0
for batch in batches(inputs()):
    to_write = min(len(batch), max(0, 20_000 - original_count))
    encoded = list(writer_frames(run(out / "swift", framed(batch[:to_write]), "write"))) if to_write else []
    swift, rust = compare_batch(batch + encoded)
    original_swift = swift[:len(batch)]
    expected = [reply for reply in original_swift[:to_write] if reply != refused_reply]
    if len(encoded) != len(expected):
        raise SystemExit(f"expected {len(expected)} Swift-written snapshots, got {len(encoded)}")
    written_swift, written_rust = swift[len(batch):], rust[len(batch):]
    if written_swift != expected or written_rust != written_swift:
        raise SystemExit(f"Swift writer round trip differs in batch starting at original input {original_count}")
    for index, (case, left, right) in enumerate(zip(batch, original_swift, rust[:len(batch)], strict=True)):
        if left != right:
            if differing < 5:
                print(original_count + index, case[:200], bytes(left[:80]), bytes(right[:80]))
            differing += 1
    accepted += sum(reply != refused_reply for reply in swift)
    rewritten += len(encoded)
    original_count += len(batch)

total = original_count + rewritten
print(f"seed {args.seed}: {total} inputs, {accepted} accepted, {total - accepted} refused, "
      f"{rewritten} of them written by PropertyListEncoder, {differing} differ")
raise SystemExit(1 if differing else 0)
