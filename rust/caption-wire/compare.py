#!/usr/bin/env python3
import argparse
import os
import random
import re
import struct
import subprocess
import sys
from pathlib import Path

CONTRACT = "packages/LiveCaptions/Sources/LiveCaptionsContract"
PLATFORM = "packages/PlatformServices/Sources/PlatformServices"
SWIFT_REFERENCE = "1b9c6200ffafbdf57669b180934a10bf9386ae0c:" + CONTRACT + "/"
TEXTS = ["a", "b c", "é", "e\u0301", "ש", "中", "😀", "👩🏽‍💻", "🇺🇸", "\r\n", "\ufeff", "\x00", "क्ष", "가"]
FLOATS = [0x00000000, 0x80000000, 0x3F800000, 0x7F800000, 0xFF800000, 0x7FC00000, 0x00000001, 0xBF800001, 0x3F800001]

DRIVER = r'''import Foundation

func bytes(_ word: Substring) -> Data {
    let digits = Array(word.utf8.dropFirst())
    var out = Data()
    for start in stride(from: 0, to: digits.count, by: 2) { out.append(UInt8(String(decoding: digits[start..<start + 2], as: UTF8.self), radix: 16)!) }
    return out
}
func hex<S: Sequence>(_ data: S) -> String where S.Element == UInt8 { data.map { String(format: "%02x", $0) }.joined() }
func hex(_ value: Float) -> String { String(value.bitPattern, radix: 16) }

func describe(_ list: [CaptionWord]) -> String {
    var out = " \(list.count)"
    for word in list { out += " \(hex(word.text.utf8)):\(hex(word.start)):\(hex(word.end)):\(word.join)" }
    return out
}
func describe(_ events: [CaptionEvent]) -> String {
    var out = " [\(events.count)"
    for event in events {
        switch event {
        case let .commit(words): out += " c" + describe(words)
        case let .partial(open, tail): out += " p" + describe(open) + describe(tail)
        case let .language(code): out += " l \(hex(code.utf8))"
        case let .endOfTurn(at, probability): out += " e \(hex(at)) \(hex(probability))"
        }
    }
    return out + "]"
}
func describe(_ request: CaptionRequest) -> String {
    switch request {
    case let .beginLoad(recognizer, detector, threads): return "begin \(recognizer) \(detector) \(threads)"
    case let .modelPart(part, offset, data): return "part \(part.rawValue) \(offset) \(hex(data))"
    case .finishLoad: return "finishLoad"
    case let .open(stream, languages): return "open \(stream) \(hex(languages.utf8))"
    case let .append(stream, sequence, samples): return "append \(stream) \(sequence) \(hex(samples))"
    case let .finish(stream, sequence): return "finish \(stream) \(sequence)"
    case let .close(stream): return "close \(stream)"
    case .release: return "release"
    }
}

while let line = readLine() {
    var words = line.split(separator: " ")[...]
    let kind = words.removeFirst()
    func next() -> Substring { words.removeFirst() }
    func operation() -> CaptionOperation { CaptionOperation(rawValue: UInt16(next())!)! }
    switch kind {
    case "q":
        let op = operation()
        if let request = CaptionRequest(op, bytes(next())) { print("\(describe(request)) \(hex(request.encode()!))") } else { print("none") }
    case "c":
        let op = operation()
        if let call = CaptionCall(op, bytes(next())) { print("\(call.session) \(describe(call.request)) \(hex(call.encode()!))") } else { print("none") }
    case "r":
        let op = operation()
        guard let request = CaptionRequest(op, bytes(next())) else {
            print("no request")
            continue
        }
        guard let reply = CaptionReply(bytes(next()), answering: request) else {
            print("none")
            continue
        }
        var out: String
        switch reply {
        case .accepted: out = "accepted"
        case let .languages(codes): out = "languages" + codes.map { " \(hex($0.utf8))." }.joined()
        case let .transcript(stream, sequence, events): out = "transcript \(stream) \(sequence)" + describe(events)
        case let .loadFailed(reason): out = "failed \(hex(reason.utf8))"
        case let .refused(refusal): out = "refused \(refusal.rawValue)"
        }
        print("\(out) \(hex(reply.encode()!))")
    case "e":
        if let events = CaptionEventWire.decode(bytes(next())) { print("\(describe(events)) \(hex(CaptionEventWire.encode(events)!))") } else { print("none") }
    case "s":
        let reason = String(decoding: bytes(next()), as: UTF8.self)
        print(hex(CaptionReply.loadFailed(reason).encode()!))
    default:
        if let samples = LiveCaptionsXPCInterface.decode(bytes(next())) { print(hex(LiveCaptionsXPCInterface.encode(samples))) } else { print("none") }
    }
}
'''


def sources(root):
    contract, platform = root / CONTRACT, root / PLATFORM
    strip = lambda text: text.replace("import PlatformServices\n", "")
    reference = lambda name: subprocess.check_output(["git", "show", SWIFT_REFERENCE + name], cwd=root).decode("utf-8")
    service = reference("CaptionService.swift")
    call = re.search(r"^public struct CaptionCall\b.*?^}", service, re.M | re.S).group(0)
    platform_service = (platform / "IsolatedService.swift").read_text(encoding="utf-8")
    stubs = [re.search(rf"^{name}\b.*?^}}", platform_service, re.M | re.S).group(0)
             for name in ["public enum IsolatedFailureCode", "public struct IsolatedOperationID"]]
    calls = "public extension CaptionOperation {\n    var maximumCallBytes: Int { 8 + maximumRequestBytes }\n}\n"
    files = {name: strip(reference(name)) for name in
             ["CaptionMessages.swift", "CaptionWire.swift", "LiveCaptionsInterface.swift"]}
    files["CaptionEvent.swift"] = strip((contract / "CaptionEvent.swift").read_text(encoding="utf-8"))
    files["IsolatedPayload.swift"] = (platform / "IsolatedPayload.swift").read_text(encoding="utf-8")
    files["Stubs.swift"] = "import Foundation\n" + "\n".join(stubs) + "\n" + call + "\n" + calls
    return files


def text(rng, most):
    return "".join(rng.choice(TEXTS) for _ in range(rng.randint(0, most))).encode()


def counted(data):
    return struct.pack(">I", len(data)) + data


def number(rng, low, high):
    if rng.random() < 0.7:
        return rng.randint(low, high)
    return rng.choice([0, 1, low, high, high + 1, 2**31 - 1, 2**32 - 1])


def float_bits(rng):
    return struct.pack(">I", rng.choice(FLOATS) if rng.random() < 0.3 else struct.unpack(">I", struct.pack(">f", rng.uniform(-2, 2)))[0])


def stream_id(rng):
    return struct.pack(">q", rng.choice([1, 2, 3, 0, -1, 2**63 - 1]) if rng.random() < 0.4 else rng.randint(1, 8))


def request(rng, operation):
    if operation == 1:
        return struct.pack(">III", number(rng, 1, 256 << 20) % 2**32, number(rng, 1, 16 << 20) % 2**32, number(rng, 1, 8) % 2**32)
    if operation == 2:
        return struct.pack(">BI", rng.choice([1, 2, 1, 2, 0, 3]), number(rng, 0, 256 << 20) % 2**32) + counted(rng.randbytes(rng.choice([0, 1, 5, 40])))
    if operation == 4:
        return stream_id(rng) + counted(text(rng, rng.choice([0, 3, 8, 40])))
    if operation == 5:
        return stream_id(rng) + struct.pack(">I", rng.randint(0, 3)) + counted(rng.randbytes(rng.choice([0, 3, 4, 8, 40])))
    if operation == 6:
        return stream_id(rng) + struct.pack(">I", rng.randint(0, 3))
    if operation == 7:
        return stream_id(rng)
    return b""


def words(rng):
    count = rng.randint(0, 3)
    body = struct.pack(">I", count)
    for _ in range(count):
        body += counted(text(rng, 4)) + float_bits(rng) + float_bits(rng) + bytes([rng.choice([0, 1, 1, 0, 2])])
    return body


def event_list(rng):
    count = rng.randint(0, 4)
    body = struct.pack(">I", count)
    for _ in range(count):
        kind = rng.choice([1, 2, 3, 4, 1, 2, 3, 4, 0, 5])
        body += bytes([kind])
        if kind == 1:
            body += words(rng)
        elif kind == 2:
            body += words(rng) + words(rng)
        elif kind == 3:
            body += counted(text(rng, 3))
        elif kind == 4:
            body += float_bits(rng) + float_bits(rng)
    return body


def damaged(rng, data):
    if rng.random() > 0.2:
        return data
    data = bytearray(data)
    choice = rng.random()
    if data and choice < 0.5:
        data[rng.randrange(len(data))] = rng.getrandbits(8)
    elif data and choice < 0.75:
        del data[rng.randrange(len(data)) :]
    elif choice < 0.9:
        data += rng.randbytes(rng.randint(1, 4))
    elif len(data) >= 4:
        data[0:4] = struct.pack(">I", rng.choice([1025, 2**32 - 1, 257, 16385]))
    return bytes(data)


def reply(rng, stream, sequence):
    tag = rng.choice([0, 1, 2, 3, 4, 2, 2, 5])
    body = bytes([tag])
    if tag == 1:
        count = rng.randint(0, 4)
        body += struct.pack(">I", count) + b"".join(counted(text(rng, 3)) for _ in range(count))
    elif tag == 2:
        body += stream + sequence + counted(damaged(rng, event_list(rng)))
    elif tag == 3:
        body += counted(text(rng, 6))
    elif tag == 4:
        body += bytes([rng.randint(0, 7)])
    return damaged(rng, body)


def case(rng):
    kind = rng.choices("qcresf", [25, 10, 35, 20, 2, 8])[0]
    operation = rng.randint(1, 8)
    if kind == "q":
        return f"q {operation} x{damaged(rng, request(rng, operation)).hex()}"
    if kind == "c":
        session = struct.pack(">Q", rng.choice([0, 1, 7, 2**64 - 1]))
        return f"c {operation} x{damaged(rng, session + request(rng, operation)).hex()}"
    if kind == "r":
        operation = rng.choice([1, 3, 4, 5, 6, 5, 6, 3, 8])
        asked = request(rng, operation)
        stream = asked[:8] if operation in (5, 6) and rng.random() < 0.85 else stream_id(rng)
        sequence = asked[8:12] if operation in (5, 6) and rng.random() < 0.85 else struct.pack(">I", rng.randint(0, 3))
        return f"r {operation} x{asked.hex()} x{reply(rng, stream, sequence).hex()}"
    if kind == "e":
        return f"e x{damaged(rng, event_list(rng)).hex()}"
    if kind == "s":
        unit = rng.choice(TEXTS)
        reason = "a" * rng.randint(1000, 1026) + unit * rng.randint(0, 8) + "".join(rng.choice(TEXTS) for _ in range(rng.randint(0, 6)))
        return f"s x{reason.encode().hex()}"
    samples = b"".join(float_bits(rng)[::-1] for _ in range(rng.randint(0, 6)))
    return f"f x{damaged(rng, samples).hex()}"


def run(program, text):
    done = subprocess.run([str(program)], input=text, capture_output=True, text=True, check=True)
    return done.stdout.splitlines()


def main():
    parser = argparse.ArgumentParser(description="Compare the crate with the Swift source of the app")
    parser.add_argument("out", type=Path, help="directory for build products")
    parser.add_argument("--cases", type=int, default=200_000)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--record", type=Path, help="write cases with Swift's answers to this file")
    args = parser.parse_args()
    if args.cases <= 0:
        parser.error("--cases must be positive")
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    crate = Path(__file__).resolve().parent
    files = sources(crate.parents[1])
    files["main.swift"] = DRIVER
    for name, content in files.items():
        (out / name).write_text(content, encoding="utf-8")
    exe = ".exe" if os.name == "nt" else ""
    swift = out / ("compare-swift" + exe)
    subprocess.run(["swiftc", "-O", "-wmo", "-package-name", "Telegram", *[out / name for name in files], "-o", swift], check=True)
    subprocess.run(["cargo", "build", "--quiet", "--release", "--offline", "--manifest-path", crate / "Cargo.toml",
                    "--example", "compare", "--target-dir", out / "target"], check=True)
    rust = out / "target" / "release" / "examples" / ("compare" + exe)
    rng = random.Random(args.seed)
    cases = [case(rng) for _ in range(args.cases)]
    text_of = "".join(line + "\n" for line in cases)
    expected, actual = run(swift, text_of), run(rust, text_of)
    if len(expected) != len(cases) or len(actual) != len(cases):
        sys.exit(f"answers: {len(cases)} cases, Swift {len(expected)}, Rust {len(actual)}")
    different = [index for index, pair in enumerate(zip(expected, actual)) if pair[0] != pair[1]]
    for index in different[:3]:
        print(f"case {cases[index][:500]}\n  Swift {expected[index][:500]}\n  Rust  {actual[index][:500]}")
    taken = sum(answer not in ("none", "no request") for answer in expected)
    print(f"{len(cases)} cases, {taken} accepted, {len(different)} different")
    if args.record and not different:
        args.record.write_text("".join(f"{case}\t{answer}\n" for case, answer in zip(cases, expected)))
    sys.exit(1 if different else 0)


if __name__ == "__main__":
    main()
