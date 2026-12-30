import argparse
import hashlib
import random
import struct
import subprocess
from pathlib import Path

crate = Path(__file__).resolve().parent
packages = crate.parents[1] / "packages"
SOURCES = [
    "PlatformServices/Sources/PlatformServices/IsolatedPayload.swift",
    "TelegramXPC/Sources/LottieRenderCore/LottiePayload.swift",
    "TelegramXPC/Sources/LottieRenderCore/LottieFrameBatch.swift",
    "TelegramXPC/Sources/LottieRenderCore/LottieRenderLimits.swift",
]

stubs = r"""
import Foundation

public enum IsolatedFailureCode: UInt32, Error, CaseIterable {
    case malformedInput = 1, unsupportedInput, resourceLimit, cancelled, internalError
}
public enum IsolatedFrame { public static let maximumPayloadBytes = 64 << 20 }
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
while let line = readLine() {
    let fields = line.split(separator: " ")
    let operation = LottieOperation(rawValue: UInt32(fields[0])!)!
    let body = bytes(fields[1]), reply = bytes(fields[2])
    let duration = Double(bitPattern: UInt64(fields[3])!)
    var request = "refused"
    if let payload = LottiePayload(operation, body: body) {
        request = "\(payload.operation.rawValue):\(hex(payload.encode()!)):\(payload.acceptsReply(reply) ? 1 : 0)"
    }
    let open = LottieOpenReply(reply).map { hex($0.encode()) } ?? "-"
    let frameBytes = max(0, reply.count - LottieRenderReply.timingBytes)
    let timing = LottieRenderReply.duration(reply, frameBytes: frameBytes).map { Int64(bitPattern: $0.bitPattern) } ?? -1
    let written = LottieRenderReply.encode(Data(), duration: duration.isNaN ? 0 : duration)
    print("\(request) \(open) \(timing) \(hex(written))")
}
"""


def bits(value):
    return struct.unpack("<Q", struct.pack("<d", value))[0]


def generated(seed, count):
    rng = random.Random(seed)
    edges = [-2**31, -1, 0, 1, 2, 3, 4, 5, 16, 64, 512, 16383, 16384, 16385, 69632, 69633, 100000, 100001, 2**31 - 1]
    channels = [0.0, -0.0, 0.5, 1.0, 2.0, -3.0, float("nan"), float("inf"), 1e-300]
    special = [0.0, -0.0, -1.0, 1e-9, 0.5, 15.999999999, 16.0, 17.0, 1e30, float("inf"), float("-inf"), float("nan")]

    def text(payload):
        return struct.pack(">I", len(payload)) + payload

    def identifier():
        return struct.pack(">q", rng.choice([1, 2, 7, 0, -1, 2**63 - 1]))

    def batch():
        width = rng.choice([1, 4, 100, 512, 4096, 16384]) if rng.random() < 0.8 else rng.choice(edges)
        height = rng.choice([1, 4, 100, 512, 4096, 16384]) if rng.random() < 0.8 else rng.choice(edges)
        row = width * 4 + rng.choice([0, 0, 0, 4, 4096, 2, -4])
        values = [rng.choice([0, 5, 99999, 100000]) if rng.random() < 0.9 else rng.choice(edges),
                  rng.choice([1, 1, 2, 4]) if rng.random() < 0.9 else rng.choice(edges),
                  rng.choice([1, 2]) if rng.random() < 0.9 else rng.choice(edges),
                  width, height, max(-2**31, min(row, 2**31 - 1))]
        return struct.pack(">6i", *values)

    def color():
        path = rng.choice([b"a", "Слой.é".encode(), b"\xef\xbb\xbfa", b"\xef\xbb\xbf", b"", b"\xff", b"x" * 1024,
                           b"x" * 1025, b"\xed\xa0\x80", b"a\0b"]) if rng.random() < 0.5 else b"Body.Fill"
        return text(path) + b"".join(struct.pack(">d", rng.choice(channels) if rng.random() < 0.25 else rng.random())
                                     for _ in range(3))

    for _ in range(count):
        operation = rng.choice([1, 3, 4, 5, 6, 7])
        if operation == 1:
            options = rng.randbytes(rng.choice([0, 3, 1024, 1025]) if rng.random() < 0.3 else rng.randrange(8))
            body = text(options) + text(rng.randbytes(rng.choice([0, 1, 5, 40])))
        elif operation == 4:
            body = identifier()
        elif operation == 7:
            body = b""
        else:
            colors = [color() for _ in range(rng.choice([0, 0, 1, 2, 5]))]
            if rng.random() < 0.01:
                colors = [color() for _ in range(rng.choice([256, 257]))]
            body = identifier() + batch() + struct.pack(">I", len(colors)) + b"".join(colors)
        damage = rng.random()
        if damage < 0.06:
            body = body[:rng.randrange(len(body) + 1)]
        elif damage < 0.1:
            body += rng.randbytes(rng.randrange(1, 9))
        elif damage < 0.16 and body:
            body = bytearray(body)
            body[rng.randrange(len(body))] ^= 1 << rng.randrange(8)
            body = bytes(body)
        kind = rng.random()
        if kind < 0.3:
            start = rng.choice([0, 1, -1, 50])
            reply = identifier() + struct.pack(">3i", start, rng.choice([start, 100000, 100001, 10]), rng.choice([0, 1, 30, 240, 241]))
        elif kind < 0.55:
            size = rng.choice([0, 0, 4, 16, 64, 4 * 4 * 4, 2 * 64])
            reply = bytes(size) + struct.pack(">Q", rng.choice([0, 1, 10**9, 16 * 10**9, 16 * 10**9 + 1, 2**64 - 1]))
        else:
            reply = rng.randbytes(rng.choice([0, 0, 7, 8, 20, 21]))
        duration = rng.choice(special) if rng.random() < 0.4 else rng.uniform(-1, 20)
        yield f"{operation} {body.hex() or '-'} {reply.hex() or '-'} {bits(duration)}"


BATCH_BYTES = 4 * 1024 * 1024
BATCH_CASES = 4096


def batches(cases):
    batch = []
    size = 0
    for case in cases:
        length = len(case) + 1
        if batch and (size + length > BATCH_BYTES or len(batch) == BATCH_CASES):
            yield batch
            batch, size = [], 0
        batch.append(case)
        size += length
    if batch:
        yield batch


def answers(program, data, count):
    output = subprocess.check_output([program], input=data)
    if output and not output.endswith(b"\n"):
        raise SystemExit(f"{program}: incomplete last answer")
    rows = [row.removesuffix(b"\r").decode() for row in output.split(b"\n")[:-1]]
    if len(rows) != count:
        raise SystemExit(f"{program}: expected {count} answers, got {len(rows)}")
    if any(len(row.split()) != 4 or any(c in row for c in "\r\v\f") for row in rows):
        raise SystemExit(f"{program}: malformed answer")
    return rows


def compare_cases(cases, swift, rust, record=None):
    total = differences = refused = accepted = 0
    short = []
    for batch in batches(cases):
        data = "".join(case + "\n" for case in batch).encode()
        expected = answers(swift, data, len(batch))
        actual = answers(rust, data, len(batch))
        for case, left, right in zip(batch, expected, actual, strict=True):
            if left != right:
                if differences < 3:
                    print(case[:600], "\nSwift", left[:400], "\nRust ", right[:400])
                differences += 1
            refused += left.startswith("refused")
            accepted += left.split()[0].endswith(":1")
            if record is not None and len(short) < 300 and len(case) < 600:
                short.append((case, left))
        total += len(batch)
    print(f"{total} cases, {differences} differences; refused {refused}, reply accepted {accepted}")
    if record is not None and not differences:
        record.write_text("".join(f"{case}\t{answer}\n" for case, answer in short), encoding="utf-8")
    return int(bool(differences))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--count", type=int, default=200000)
    parser.add_argument("--seed", type=int, default=4493)
    parser.add_argument("--record", action="store_true")
    parser.add_argument("--reference", required=True, type=Path, help="packages directory at f9277134b13195c362836d0d28dbaaa32a0743bd")
    args = parser.parse_args()
    if args.count <= 0:
        parser.error("--count must be positive")
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    hashes = ['7d950b255cbcb5434c2f2bb6526f3dd73c766467eb094eabed198a5ded85964f', '221d1325bfc5415afe591caeb5a596c843d0257152434184c37777920d635336', '27852343485536c8265ee3bd567f4d5462c5bf279973b5bb423594b17585b9c7', '0a23442f9971ea1b61ced885b32d89a14c0a225364707c804b81642a7698e357']
    files = [(args.reference / name).read_bytes() for name in SOURCES]
    if [hashlib.sha256(data).hexdigest() for data in files] != hashes:
        raise SystemExit("Swift reference does not match the recorded hashes")
    parts = [data.decode("utf-8").replace("import Foundation\n", "").replace("import PlatformServices\n", "") for data in files]
    (out / "main.swift").write_text(stubs + "".join(parts) + harness, encoding="utf-8")
    swift = out / "reference"
    subprocess.run(["swiftc", "-O", "-package-name", "lottie", "-module-cache-path", out / "modules", out / "main.swift",
                    "-o", swift], check=True, cwd=out)
    subprocess.run(["cargo", "build", "--release", "--example", "requests", "--target-dir", out / "target",
                    "--config", "profile.release.overflow-checks=true"], check=True, cwd=crate)
    record = out / "recorded.txt" if args.record else None
    raise SystemExit(compare_cases(generated(args.seed, args.count), swift,
                                   out / "target/release/examples/requests", record))


if __name__ == "__main__":
    main()
