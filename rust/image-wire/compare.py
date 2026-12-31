"""Compare with the last Swift-only image wire sources. Requires 4fc8c6722f in local Git history."""

import argparse
import os
import random
import struct
import subprocess
from pathlib import Path

crate = Path(__file__).resolve().parent
packages = crate.parents[1] / "packages"
xpc = packages / "ImageDecodeXPC/Sources"
swift_reference = "4fc8c6722f9ca01ddfe4e10537f59d43792bda5b:packages/ImageDecodeXPC/Sources/ImageDecodeTransport/"

stubs = r"""
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public enum IsolatedFailureCode: UInt32, Error, CaseIterable {
    case malformedInput = 1, unsupportedInput, resourceLimit, cancelled, internalError
}
public struct IsolatedMessage {
    let head: Data
    let bulk: Data
    init(head: Data, bulk: Data) { (self.head, self.bulk) = (head, bulk) }
}
struct IsolatedBulkMessage {
    let head: Data
    let count: Int
    init?(_ message: IsolatedMessage) { (head, count) = (message.head, message.bulk.count) }
}
public enum ImageDecodeImageIOPolicy { public static let formatsRestricted = false }
public struct ImageDecodeColorSpace: Hashable {
    public let profile: Data
    static func cached(iccData: Data) -> ImageDecodeColorSpace? { nil }
}
public enum ImageDecodeNamedColorSpace: Int { case sRGB = 1 }
extension ImageDecodeRequest {
    static func hasOnlyBytes(_ parts: IsolatedBulkMessage) -> Bool { true }
    static func source(of parts: IsolatedBulkMessage) -> Data? { Data(count: parts.count) }
}
struct ImageDecodeAttachments {
    var count: Int? { nil }
    func copyPixels() -> Data? { nil }
    static func read(_ message: IsolatedMessage) -> (Data, ImageDecodeAttachments)? { (message.head, ImageDecodeAttachments()) }
    func message(head: Data, pixels: Data?) -> IsolatedMessage { IsolatedMessage(head: head, bulk: pixels ?? Data()) }
}
struct ImageDecodeLayout {
    init?(_ reply: ImageDecodeReply, options: ImageDecodeOptions, profile: Data?, expectsPixels: Bool?) { return nil }
}
"""

harness = r"""
func bytes(_ hex: Substring) -> Data {
    if hex == "-" { return Data() }
    var out: [UInt8] = []
    var high: UInt8? = nil
    for c in hex.utf8 {
        let digit = c >= 97 ? c - 87 : c - 48
        if let h = high { out.append(h << 4 | digit); high = nil } else { high = digit }
    }
    return Data(out)
}
func hex(_ data: Data) -> String {
    let digits = Array("0123456789abcdef".utf8)
    var out: [UInt8] = []
    for byte in data { out.append(digits[Int(byte >> 4)]); out.append(digits[Int(byte & 15)]) }
    return String(decoding: out, as: UTF8.self)
}
func put(sorted value: Any, _ writer: inout IsolatedWriter) {
    if let fields = value as? [String: Any] {
        writer.put(UInt8(4))
        writer.put(fields.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }) { writer, key in
            writer.put(key)
            put(sorted: fields[key]!, &writer)
        }
    } else if let items = value as? [Any] {
        writer.put(UInt8(5))
        writer.put(items) { put(sorted: $1, &$0) }
    } else {
        writer.put(property: value)
    }
}
while let line = readLine() {
    let fields = line.split(separator: " ")
    let message = IsolatedMessage(head: bytes(fields[1]), bulk: Data([1]))
    if fields[0] == "q" {
        if let request = ImageDecodeRequest(message) {
            print("\(request.hasValidOptions ? 1 : 0) \(hex(request.message.head))")
        } else {
            print("refused")
        }
    } else if var reply = ImageDecodeReply(message) {
        let properties = reply.properties
        reply.properties = [:]
        var head = reply.message.head
        head.removeLast(5)
        var writer = IsolatedWriter()
        put(sorted: properties, &writer)
        head.append(writer.data)
        print(hex(head))
    } else {
        print("refused")
    }
}
"""


def program():
    def text(path):
        lines = (xpc / path).read_text(encoding="utf-8").split("\n")
        return "\n".join(line for line in lines if not line.startswith(("import ", "@_exported", "#if canImport(IsolatedBulk)", "#endif")))

    def reference(name):
        return subprocess.check_output(["git", "show", swift_reference + name], cwd=crate).decode("utf-8")

    request = (xpc / "ImageDecodeTransport/ImageDecodeRequest.swift").read_text(encoding="utf-8")
    request = request[request.index("public struct ImageDecodeRequest"):]
    reply = reference("ImageDecodeReply.swift")
    reply = reply[reply.index("public struct ImageDecodeReply"):]
    options = (xpc / "ImageDecodeTransport/ImageDecodeOptions.swift").read_text(encoding="utf-8")
    options = options[options.index("public struct ImageDecodeSVGSlot"):options.index("public struct ImageDecodeResult")]
    limits = text("ImageDecodeValidation/ImageDecodeLimits.swift")
    wire = (packages / "PlatformServices/Sources/PlatformServices/IsolatedPayload.swift").read_text(encoding="utf-8")
    wire = wire.replace("import Foundation\n", "")
    return stubs + wire + limits + options + request + reply + harness


def bits(value):
    return struct.unpack("<Q", struct.pack("<d", value))[0]


def generated(seed, count):
    rng = random.Random(seed)
    numbers = [0.0, -0.0, 0.5, 1.0, 2.0, 4.0, 4.5, 512.0, 2048.0, 4096.0, 8192.0, 8193.0, 65536.0, 65537.0, -1.0,
               float("nan"), float("inf"), 1e300]

    def word(payload):
        return struct.pack(">I", len(payload)) + payload

    def long(value):
        return struct.pack(">q", value)

    def double():
        return struct.pack(">d", rng.choice(numbers) if rng.random() < 0.2 else rng.choice([1.0, 2.0, 100.0, 512.0]))

    def optional(make):
        if rng.random() < 0.6:
            return b"\0"
        return b"\1" + make()

    def flag(chance=0.15):
        return bytes([int(rng.random() < chance)])

    def request():
        side = rng.choice([1, 100, 1024, 1025, 4096, 8192]) if rng.random() < 0.9 else rng.choice([0, -1, 8193, 2**63 - 1])
        frame = rng.choice([0, 0, 0, 1, 4095]) if rng.random() < 0.95 else rng.choice([-1, 4096])
        out = long(side) + long(frame) + bytes([rng.choice([0, 0, 1, 2, 3, 4, 5, 6, 7, 8]) if rng.random() < 0.97 else 9])
        out += b"".join(flag() for _ in range(10))
        out += optional(lambda: double() + double())
        out += optional(double)
        out += double() if rng.random() < 0.3 else struct.pack(">d", 1.0)
        for _ in range(2):
            out += optional(lambda: (lambda n: struct.pack(">I", n) + b"".join(double() for _ in range(min(n, 5))))(rng.choice([0, 3, 4, 4, 5])))
        out += optional(lambda: word(rng.randbytes(rng.choice([0, 1, 16]))))
        out += struct.pack(">Q", rng.choice([0, 1, 2**64 - 1]))
        sessions = rng.choice([0, 0, 1, 2, 16, 17])
        out += struct.pack(">I", sessions) + b"".join(struct.pack(">Q", rng.randrange(100)) for _ in range(sessions))
        slots = rng.choice([0, 0, 0, 1, 2])
        out += struct.pack(">I", slots)
        for _ in range(slots):
            width, height = rng.choice([1, 2, 3, 0]), rng.choice([1, 2, 3])
            size = width * height * 4 + rng.choice([0, 0, 0, 0, 1, -4])
            out += struct.pack(">II", width, height) + flag(0.5) + word(bytes(max(size, 0)))
        return out

    names = [b"PixelWidth", b"{GIF}", b"DelayTime", "caf\u00e9".encode(), "cafe\u0301".encode(), b"", b"a", b"b", b"x" * 256,
             b"x" * 257, b"\xff", b"\xef\xbb\xbfa"]

    def tree(depth, top=False):
        tag = 4 if top else rng.choice([0, 1, 1, 2, 3, 4, 5]) if depth < 8 else rng.choice([0, 1, 3])
        if rng.random() < 0.005:
            tag = 6
        if tag == 0:
            return bytes([0, rng.choice([0, 1, 1, 0, 2])])
        if tag == 1:
            return b"\1" + long(rng.choice([0, 1, -1, 640, 2**63 - 1, 2**63 - 512, 2**63 - 513, -2**63]))
        if tag == 2:
            return b"\2" + struct.pack(">d", rng.choice(numbers) if rng.random() < 0.3 else rng.random() * 100)
        if tag == 3:
            return b"\3" + word(rng.choice([b"public.png", "привет".encode(), b"", b"\xef\xbb\xbf", b"\xed\xa0\x80", b"y" * 1024, b"y" * 1025]))
        size = rng.choice([0, 1, 2, 3]) if depth < 5 else rng.choice([0, 1])
        if rng.random() < 0.004:
            size = rng.choice([129, 257])
        if tag == 4:
            keys = [rng.choice(names) if rng.random() < 0.5 else b"k%d" % i for i in range(size)]
            return b"\4" + struct.pack(">I", size) + b"".join(word(key) + tree(depth + 1) for key in keys)
        if tag == 5:
            return b"\5" + struct.pack(">I", size) + b"".join(tree(depth + 1) for _ in range(size))
        return bytes([tag])

    def reply():
        out = b"".join(long(rng.choice([0, 1, 640, -5, 2**62])) for _ in range(7)) + flag(0.5)
        out += optional(lambda: word(rng.choice([b"public.jpeg", b"", b"z" * 256, b"z" * 257, b"\xc3"])))
        out += optional(lambda: word(rng.randbytes(rng.choice([0, 4, 128]))))
        out += optional(lambda: long(rng.randrange(-2, 9)))
        out += optional(lambda: long(rng.choice([8, 16, -1])))
        return out + (tree(0, True) if rng.random() < 0.95 else tree(0))

    for index in range(count):
        kind = "q" if index % 2 == 0 else "r"
        head = request() if kind == "q" else reply()
        damage = rng.random()
        if damage < 0.05:
            head = head[:rng.randrange(len(head) + 1)]
        elif damage < 0.08:
            head += rng.randbytes(rng.randrange(1, 9))
        elif damage < 0.14:
            head = bytearray(head)
            head[rng.randrange(len(head))] ^= 1 << rng.randrange(8)
            head = bytes(head)
        yield f"{kind} {head.hex() or '-'}"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--count", type=int, default=200000)
    parser.add_argument("--seed", type=int, default=4493)
    parser.add_argument("--record", action="store_true")
    args = parser.parse_args()
    if args.count <= 0:
        parser.error("--count must be positive")
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    (out / "main.swift").write_text(program(), encoding="utf-8")
    exe = ".exe" if os.name == "nt" else ""
    swift = out / ("reference" + exe)
    subprocess.run(["swiftc", "-O", "-module-cache-path", out / "modules", out / "main.swift", "-o", swift], check=True, cwd=out)
    subprocess.run(["cargo", "build", "--release", "--example", "wire", "--target-dir", out / "target",
                    "--config", "profile.release.overflow-checks=true"], check=True, cwd=crate)
    cases = list(generated(args.seed, args.count))
    data = "".join(case + "\n" for case in cases).encode()

    def answers(binary):
        output = subprocess.check_output([binary], input=data).decode()
        if not output.endswith("\n"):
            raise SystemExit(f"{binary}: missing final newline in replies")
        rows = output.replace("\r\n", "\n")[:-1].split("\n")
        if len(rows) != len(cases):
            raise SystemExit(f"{binary}: expected {len(cases)} replies, got {len(rows)}")
        if any(not row.strip() or "\r" in row for row in rows):
            raise SystemExit(f"{binary}: malformed reply")
        return rows

    expected = answers(swift)
    actual = answers(out / ("target/release/examples/wire" + exe))
    differences = [i for i in range(len(cases)) if expected[i] != actual[i]]
    for i in differences[:3]:
        print(cases[i][:700], "\nSwift", expected[i][:500], "\nRust ", actual[i][:500])
    refused = [sum(answer == "refused" for answer in expected[start::2]) for start in (0, 1)]
    valid = sum(answer.startswith("1 ") for answer in expected[0::2])
    print(f"{len(cases)} cases, {len(differences)} differences; requests refused {refused[0]}, with valid options {valid}; replies refused {refused[1]}")
    if args.record and not differences:
        short = [(case, answer) for case, answer in zip(cases, expected) if len(case) < 900][:300]
        (out / "recorded.txt").write_text("".join(f"{case}\t{answer}\n" for case, answer in short), encoding="utf-8")
    raise SystemExit(int(bool(differences)))


if __name__ == "__main__":
    main()
