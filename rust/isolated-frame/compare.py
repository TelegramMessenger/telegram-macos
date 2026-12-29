#!/usr/bin/env python3
import argparse
import math
import random
import re
import struct
import subprocess
import sys
from pathlib import Path

SOURCES = "packages/PlatformServices/Sources/PlatformServices"
BIG = [0, 1, 2, 5, 6, 1_000_000, 1_000_001, 2**32 - 1]

DRIVER = r'''import Foundation

func bytes(_ word: Substring) -> Data {
    let digits = Array(word.utf8.dropFirst())
    var out = Data()
    for start in stride(from: 0, to: digits.count, by: 2) { out.append(UInt8(String(decoding: digits[start..<start + 2], as: UTF8.self), radix: 16)!) }
    return out
}
func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
struct Refused: Error {}
func describe(_ error: Error) -> String {
    if error is Refused { return "NotAdmitted(())" }
    let name = String(describing: error as! IsolatedFrameError)
    let capital = name.prefix(1).uppercased() + name.dropFirst()
    return "Frame(\(capital))"
}
final class Attached {}

while let line = readLine() {
    var words = line.split(separator: " ")[...]
    let kind = words.removeFirst()
    func next() -> Substring { words.removeFirst() }
    func number() -> UInt64 { UInt64(next())! }
    if kind == "m" {
        print(IsolatedFrame.milliseconds(Double(bitPattern: UInt64(next(), radix: 16)!)))
        continue
    }
    if kind == "e" {
        let frameKind = IsolatedFrame.Kind(rawValue: UInt8(number()))!
        let generation = number(), request = number()
        let operation = IsolatedOperationID(rawValue: UInt32(number()))
        let header = IsolatedFrame.Header(kind: frameKind, generation: generation, requestID: request, operation: operation, detail: UInt32(number()))
        let frame = IsolatedFrame(header, payload: bytes(next()))
        print("\(frame.header.isCanonical) \(hex(frame.encoded))")
        continue
    }
    let refused = number()
    var decoder = IsolatedFrameDecoder()
    var out = ""
    for _ in 0..<number() {
        switch next() {
        case "a": decoder.append(bytes(next()))
        case "w":
            let attached = number() == 1
            let attachments = attached ? IsolatedAttachments(surfaces: [Attached()]) : IsolatedAttachments()
            decoder.append(IsolatedMessage(bytes(next()), attachments: attachments))
        case "f":
            do {
                try decoder.finish()
                out += " finish Ok(())"
            } catch {
                let text = describe(error)
                out += " finish Err(\(text.dropFirst(6).dropLast()))"
            }
        default:
            do {
                if let frame = try decoder.next(admit: { if $0.requestID == refused { throw Refused() } }) {
                    out += " frame \(frame.header.kind.rawValue) \(frame.header.generation) \(frame.header.requestID) \(frame.header.operation.rawValue) \(frame.header.detail) \(!frame.attachments.isEmpty) \(hex(frame.payload))"
                } else {
                    out += " none"
                }
            } catch {
                out += " \(describe(error))"
            }
        }
    }
    print(out)
}
'''


def stubs(service):
    names = ["public enum IsolatedFailureCode", "public struct IsolatedOperationID"]
    blocks = [re.search(rf"^{name}\b.*?^}}", service, re.M | re.S).group(0) for name in names]
    limit = re.search(r"public static let maximumTimeLimit: TimeInterval = (\d+)", service).group(1)
    return "import Foundation\n" + "\n".join(blocks) + f"\nenum IsolatedOperation {{ static let maximumTimeLimit: TimeInterval = {limit} }}\n"


def number(rng, small):
    choice = rng.random()
    if choice < 0.5:
        return rng.randint(0, small)
    if choice < 0.8:
        return rng.choice(BIG)
    return rng.getrandbits(rng.choice([16, 32, 64]))


def header(rng):
    kind = rng.randint(1, 8)
    addressed = kind in (3, 4, 5, 6, 7)
    good = rng.random() < 0.8
    generation = rng.randint(1, 5) if good else rng.choice([0, 1, 2**64 - 1])
    request = rng.randint(1, 6) if addressed and good else (0 if good else number(rng, 6))
    operation = rng.randint(1, 3) if addressed and good else (0 if good else number(rng, 3) % 2**32)
    detail = {3: 7, 5: rng.randint(1, 5), 7: rng.randint(0, 1_000_000)}.get(kind, 0) if good else number(rng, 8) % 2**32
    length = rng.choice([0, 1, 3, 40, 200]) if kind in (3, 4, 8) or not good else 0
    if kind == 8 and good and length == 0:
        length = 5
    return kind, generation, request % 2**64, operation, detail, bytes(rng.getrandbits(8) for _ in range(length))


def framed(rng):
    kind, generation, request, operation, detail, payload = header(rng)
    data = bytearray(struct.pack(">IIHBBQQII", 32 + len(payload), 0x54474953, 1, kind, 0, generation, request, operation, detail) + payload)
    if rng.random() < 0.25:
        place = rng.randrange(36)
        choice = rng.random()
        if choice < 0.6:
            data[place] ^= 1 << rng.randrange(8)
        elif choice < 0.8:
            data[place] = rng.getrandbits(8)
        else:
            data[0:4] = struct.pack(">I", rng.choice([0, 31, 32, 33, 1000, (64 << 20) + 32, (64 << 20) + 33, 2**32 - 1]))
    return bytes(data)


def case(rng):
    choice = rng.random()
    if choice < 0.05:
        value = rng.choice([0.0, -1.0, 0.0001, 0.001, 1.0, 1.0004, 599.9999, 600.0, 601.0, 1e300, math.inf, -math.inf, math.nan, rng.uniform(-1, 700)])
        return "m " + format(struct.unpack("<Q", struct.pack("<d", value))[0], "x")
    if choice < 0.25:
        kind, generation, request, operation, detail, payload = header(rng)
        return f"e {kind} {generation} {request} {operation} {detail} x{payload.hex()}"
    stream = b"".join(framed(rng) for _ in range(rng.randint(1, 4)))
    if rng.random() < 0.15:
        stream = stream[: rng.randrange(len(stream) + 1)]
    if rng.random() < 0.03:
        stream = bytes(rng.getrandbits(8) for _ in range(rng.randint(0, 80)))
    steps = []
    at = 0
    attaches = rng.random() < 0.2
    while at < len(stream) or rng.random() < 0.3:
        size = rng.choice([1, 4, 5, 36, 37, 100, len(stream)])
        part = stream[at : at + size]
        at += size
        if attaches and rng.random() < 0.5:
            steps.append(f"w {int(rng.random() < 0.5)} x{part.hex()}")
        else:
            steps.append(f"a x{part.hex()}")
        for _ in range(rng.choice([0, 1, 1, 2, 4])):
            steps.append("n")
        if rng.random() < 0.1:
            steps.append("f")
        if len(steps) > 300:
            break
    steps += ["n", "n", "n", "n", "n", "f"]
    return f"d {rng.randint(1, 30)} {len(steps)} " + " ".join(steps)


def run(program, text):
    done = subprocess.run([str(program)], input=text, capture_output=True, text=True, check=True)
    return done.stdout.splitlines()


def main():
    parser = argparse.ArgumentParser(description="Compare the crate with the Swift source of the app")
    parser.add_argument("out", type=Path, help="directory for build products")
    parser.add_argument("--cases", type=int, default=100_000)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--record", type=Path, help="write cases with Swift's answers to this file")
    args = parser.parse_args()
    if args.cases <= 0:
        parser.error("--cases must be positive")
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    crate = Path(__file__).resolve().parent
    sources = crate.parents[1] / SOURCES
    for name in ["IsolatedFrame.swift", "IsolatedMessage.swift"]:
        (out / name).write_text((sources / name).read_text())
    (out / "Stubs.swift").write_text(stubs((sources / "IsolatedService.swift").read_text()))
    (out / "main.swift").write_text(DRIVER)
    swift = out / "compare-swift"
    files = [out / name for name in ["IsolatedFrame.swift", "IsolatedMessage.swift", "Stubs.swift", "main.swift"]]
    subprocess.run(["swiftc", "-O", "-wmo", "-package-name", "Telegram", *files, "-o", swift], check=True)
    subprocess.run(["cargo", "build", "--quiet", "--release", "--offline", "--manifest-path", crate / "Cargo.toml",
                    "--example", "compare", "--target-dir", out / "target"], check=True)
    rust = out / "target" / "release" / "examples" / "compare"
    rng = random.Random(args.seed)
    cases = [case(rng) for _ in range(args.cases)]
    text = "".join(line + "\n" for line in cases)
    expected, actual = run(swift, text), run(rust, text)
    if len(expected) != len(cases) or len(actual) != len(cases):
        sys.exit(f"answers: {len(cases)} cases, Swift {len(expected)}, Rust {len(actual)}")
    different = [index for index, pair in enumerate(zip(expected, actual)) if pair[0] != pair[1]]
    for index in different[:3]:
        print(f"case {cases[index][:600]}\n  Swift {expected[index][:600]}\n  Rust  {actual[index][:600]}")
    frames = sum(answer.count(" frame ") for answer in expected)
    print(f"{len(cases)} cases, {frames} frames decoded, {len(different)} different")
    if args.record and not different:
        args.record.write_text("".join(f"{case}\t{answer}\n" for case, answer in zip(cases, expected)))
    sys.exit(1 if different else 0)


if __name__ == "__main__":
    main()
