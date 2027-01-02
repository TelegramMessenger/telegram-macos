#!/usr/bin/env python3
"""Runs the last standalone Swift reader beside the crate on the same requests and on the same values to write.

compare.py [--cases 200000] [--seeds 1 2 3] [--bench] [--record FILE]
The Swift sources come from the Git revision before the move to Rust. The two platform types are declared
here. Their two functions come from that revision too.
"""

import argparse
import random
import statistics
import struct
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

CRATE = Path(__file__).resolve().parent
PACKAGES = CRATE.parents[1] / "packages"
XPC = PACKAGES / "MediaDecodeXPC/Sources/MediaDecodeXPC"
PLATFORM = PACKAGES / "PlatformServices/Sources/PlatformServices"


def reference(path):
    revision = "70fe544eb1802f8406f4c9dba95cddb0ab271e61"
    name = path.relative_to(CRATE.parents[1]).as_posix()
    return subprocess.check_output(["git", "show", f"{revision}:{name}"], cwd=CRATE).decode()


def part(path, first, end):
    text = reference(path)
    start = text.index(first)
    return text[start:text.index(end, start)]


def swift_source():
    imports = "import Foundation\n"
    stubs = """public struct IsolatedOperationID: RawRepresentable { public let rawValue: UInt32; public init(rawValue: UInt32) { self.rawValue = rawValue } }
public enum IsolatedFailureCode: Error { case malformedInput }
"""
    video = PLATFORM / "PlatformVideoFrame.swift"
    edge = next(line for line in reference(video).splitlines() if "maximumEdge" in line and "static" in line)
    frame = "public enum PlatformVideoFrame {\n" + edge + "\n" + part(video, "    public static func bytes(width", "    public init?(") + "}\n"
    encoder = "public enum PlatformH264EncoderConfiguration {\n" + part(
        PLATFORM / "PlatformH264Encoder.swift", "    public static func size(nearest", "\n}\n") + "\n}\n"
    payload = reference(PLATFORM / "IsolatedPayload.swift").replace(imports, "")
    limits = part(PACKAGES / "MediaDecodeXPC/Sources/MediaDecodeValidation/MediaDecodeLimits.swift",
                  "public enum MediaDecodeLimits {", "    public static let maximumStreams") + "}\n"
    command = part(XPC / "MediaDecodeMessages.swift", "public struct MediaDecodeNeed", "public struct MediaDecodeReply")
    formats = part(XPC / "MediaEncodeMessages.swift", "public enum MediaEncodeFormat", "public struct MediaEncodePacket")
    return imports + stubs + frame + encoder + payload + limits + command + formats + DRIVER


DRIVER = r"""
func hash(_ bytes: Data) -> String { String(bytes.reduce(0xcbf29ce484222325 as UInt64) { ($0 ^ UInt64($1)) &* 0x100000001b3 }, radix: 16) }
func borrowed(_ bytes: Data, _ data: Data) -> String { "\(bytes.startIndex - data.startIndex)+\(bytes.count) \(hash(bytes))" }

func line(_ kind: UInt32, _ data: Data) -> String {
    guard let kind = MediaDecodeCommand.Kind(rawValue: kind), let command = MediaDecodeCommand(kind, data) else { return "-" }
    switch command {
    case .warmUp: return "warmUp"
    case let .open(stream, size, audio, hardware, ignore, pixels): return "open \(stream) \(size) \(audio) \(hardware) \(ignore) \(pixels)"
    case let .read(stream, released): return "read \(stream) \(released)"
    case let .supply(stream, offset, bytes): return "supply \(stream) \(offset) \(bytes.map { borrowed($0, data) } ?? "nil")"
    case let .seek(stream, value, timescale, released): return "seek \(stream) \(value) \(timescale) \(released)"
    case let .release(stream, frames): return "release \(stream) \(frames)"
    case let .close(stream): return "close \(stream)"
    case let .firstFrame(stream, size, width, height): return "firstFrame \(stream) \(size) \(width) \(height)"
    case let .timing(fragment): return "timing \(fragment)"
    case let .metadata(name):
        let bytes = Data(name.utf8)
        return "metadata 4+\(bytes.count) \(hash(bytes))"
    case .artwork: return "artwork"
    case let .encode(stream, .pictures(p)):
        return "pictures \(stream) \(p.width) \(p.height) \(p.thousandthsOfFrameRate) \(p.keyFrameInterval) \(p.timescale) \(p.bitRate) \(p.isBT601) \(p.isFullRange)"
    case let .encode(stream, .sounds(s)): return "sounds \(stream) \(s.inputRate) \(s.inputChannels) \(s.rate) \(s.channels) \(s.bitRate)"
    case let .write(stream, time, bytes): return "write \(stream) \(time) \(borrowed(bytes, data))"
    case let .finish(stream): return "finish \(stream)"
    }
}

func written(_ kind: UInt32, _ n: [Int64], _ bytes: Data?) -> Data {
    func int(_ i: Int) -> Int32 { Int32(truncatingIfNeeded: n[i]) }
    let command: MediaDecodeCommand
    switch kind {
    case 1: command = .warmUp
    case 2: command = .open(stream: n[0], size: n[1], audio: n[2] != 0, hardware: n[3] != 0, ignoreEditList: n[4] != 0, editPixels: Int32(n[5]))
    case 3: command = .read(stream: n[0], released: Array(n.dropFirst()))
    case 4: command = .supply(stream: n[0], offset: n[1], bytes: bytes)
    case 5: command = .seek(stream: n[0], value: n[1], timescale: int(2), released: Array(n.dropFirst(3)))
    case 6: command = .release(stream: n[0], frames: Array(n.dropFirst()))
    case 7: command = .close(stream: n[0])
    case 8: command = .firstFrame(stream: n[0], size: n[1], width: int(2), height: int(3))
    case 9: command = .timing(fragment: n[0] != 0)
    case 10: command = .metadata(fileExtension: String(decoding: bytes!, as: UTF8.self))
    case 11: command = .artwork
    case 12 where n[1] != 0:
        command = .encode(stream: n[0], .pictures(.init(width: int(2), height: int(3), thousandthsOfFrameRate: int(4), keyFrameInterval: int(5),
                                                        timescale: int(6), bitRate: int(7), isBT601: n[8] != 0, isFullRange: n[9] != 0)))
    case 12: command = .encode(stream: n[0], .sounds(.init(inputRate: int(2), inputChannels: int(3), rate: int(4), channels: int(5), bitRate: int(6))))
    case 13: command = .write(stream: n[0], time: n[1], bytes: bytes!)
    default: command = .finish(stream: n[0])
    }
    return command.data
}

if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "write" {
    while let text = readLine() {
        let fields = text.split(separator: " ", omittingEmptySubsequences: false)
        var bytes: Data?
        if fields[2] != "-" {
            var digits = fields[2].dropFirst().utf8.makeIterator()
            func digit(_ c: UInt8) -> UInt8 { c < 58 ? c - 48 : c - 87 }
            var out = [UInt8]()
            while let high = digits.next() { out.append(digit(high) << 4 | digit(digits.next()!)) }
            bytes = Data(out)
        }
        let data = written(UInt32(fields[0])!, fields[1].split(separator: ",").map { Int64($0)! }, bytes)
        print("\(data.count) \(hash(data))")
    }
    exit(0)
}

let input = Data(FileHandle.standardInput.readDataToEndOfFile())
let turns = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2])! : 0
var position = 0
var out = ""
@inline(never) func keep<T>(_ value: T) { withExtendedLifetime(value) {} }
func word() -> UInt32 {
    let value = input[position ..< position + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    position += 4
    return value
}
while position < input.count {
    let kind = word()
    let count = Int(word())
    let data = input.subdata(in: position ..< position + count)
    position += count
    if turns == 0 {
        out += line(kind, data) + "\n"
    } else if CommandLine.arguments[1] == "rewrite", let kind = MediaDecodeCommand.Kind(rawValue: kind), let command = MediaDecodeCommand(kind, data) {
        let clock = ContinuousClock(), start = clock.now
        for _ in 0 ..< turns { keep(command.data) }
        let spent = (clock.now - start).components
        out += "\((Double(spent.seconds) * 1e9 + Double(spent.attoseconds) / 1e9) / Double(turns))\n"
    } else if let kind = MediaDecodeCommand.Kind(rawValue: kind) {
        let clock = ContinuousClock(), start = clock.now
        for _ in 0 ..< turns { keep(MediaDecodeCommand(kind, data)) }
        let spent = (clock.now - start).components
        out += "\((Double(spent.seconds) * 1e9 + Double(spent.attoseconds) / 1e9) / Double(turns))\n"
    }
}
print(out, terminator: "")
"""


def long(rng, low, high):
    value = rng.choice([low - 1, low, low + 1, high - 1, high, high + 1, 0, 1, -1, -(1 << 63), (1 << 63) - 1,
                        rng.randint(low, min(high, low + 100000)), rng.randint(low, high), rng.getrandbits(64)])
    if rng.random() < 0.7:
        value = rng.choice([low, high, rng.randint(low, high), rng.randint(low, min(high, low + 100000))])
    return struct.pack(">Q", value & ((1 << 64) - 1))


def int32(rng, low, high):
    return long(rng, low, high)[4:] if low >= 0 and high < (1 << 31) - 1 else struct.pack(
        ">I", (rng.choice([rng.randint(low, high), low, high, 0, -1, -(1 << 31)]) & 0xFFFFFFFF))


def flag(rng):
    return bytes([rng.choice([0, 1] * 30 + [2, 255])])


def blob(rng, maximum):
    count = rng.choice([0, 1, 2, 7, 16, 17, rng.randint(0, 64)])
    data = rng.randbytes(count)
    claimed = count if rng.random() < 0.9 else rng.choice([maximum, maximum + 1, count + 1, max(count - 1, 0), 0xFFFFFFFF])
    return struct.pack(">I", claimed) + data


def frames(rng):
    count = rng.choice([0, 1, 2, 3, 15, 16, 17])
    claimed = count if rng.random() < 0.9 else rng.choice([count + 1, 16, 17, 0xFFFFFFFF])
    return struct.pack(">I", claimed) + b"".join(long(rng, 1, (1 << 63) - 1) if rng.random() < 0.1
                                                 else struct.pack(">q", rng.randint(1, 1 << 40)) for _ in range(count))


def name(rng):
    pieces = [b"m", b"p", b"4", b".", b"\xef\xbb\xbf", b"\x00", "é".encode(), "😀".encode(), b"\xff", b"\xc0\xaf",
              b"\xed\xa0\x80", b"\xf4\x90\x80\x80", b"\xef\xbf\xbf", b"\xef\xbf\xbe", b"\xc3"]
    data = b"".join(rng.choice(pieces) for _ in range(rng.choice([0, 1, 2, 3, 4, 6, 9])))
    return struct.pack(">I", len(data)) + data


def side(rng):
    return rng.choice([1, 2, 15, 16, 17, 18, 640, 720, 1080, 1279, 1280, 1920, 2048, 2160, 2162, 3838, 3840, 3842,
                       rng.randint(1, 4000), rng.randint(8, 2000) * 2, (1 << 31) - 1, 0])


def picture_format(rng):
    if rng.random() < 0.6:
        rate = lambda: int32(rng, 8000, 192000)
        return b"\x00" + rate() + int32(rng, 1, 2) + rate() + int32(rng, 1, 2) + int32(rng, 1, 10 ** 6)
    return b"\x01" + struct.pack(">II", side(rng), side(rng)) + int32(rng, 1000, 240000) + b"".join(
        int32(rng, 1, 10 ** 6) for _ in range(3)) + flag(rng) + flag(rng)


def body(rng, kind):
    top = (1 << 63) - 1
    stream = lambda: long(rng, 1, top)
    size = lambda: long(rng, 1, 68_719_476_736)
    return {
        1: lambda: b"", 11: lambda: b"",
        2: lambda: stream() + size() + flag(rng) + flag(rng) + (
            flag(rng) if rng.getrandbits(1) else bytes([rng.choice([2, 3])]) + int32(rng, 1, (1 << 31) - 1)),
        3: lambda: stream() + frames(rng), 6: lambda: stream() + frames(rng),
        4: lambda: stream() + long(rng, 0, 68_719_476_736) + rng.choice([b"\x00", b"\x01" + blob(rng, 524288), flag(rng)]),
        5: lambda: stream() + long(rng, 0, top) + int32(rng, 1, (1 << 31) - 1) + frames(rng),
        7: stream, 14: stream,
        8: lambda: stream() + size() + int32(rng, 1, 2048) + int32(rng, 1, 2048),
        9: lambda: flag(rng),
        10: lambda: name(rng),
        12: lambda: stream() + picture_format(rng),
        13: lambda: stream() + long(rng, 0, top) + blob(rng, 12441600),
    }[kind]()


def requests(seed, count):
    rng = random.Random(seed)
    for _ in range(count):
        kind = rng.randint(1, 14)
        data = body(rng, kind)
        change = rng.random()
        if change < 0.05:
            data = data[:rng.randint(0, len(data))]
        elif change < 0.09:
            data += rng.randbytes(rng.randint(1, 9))
        elif change < 0.15 and data:
            at = rng.randrange(len(data))
            data = data[:at] + bytes([data[at] ^ 1 << rng.randrange(8)]) + data[at + 1:]
        elif change < 0.18:
            data = rng.randbytes(rng.randint(0, 60))
        if rng.random() < 0.02:
            kind = rng.choice([0, 15, 16, 255, 0xFFFFFFFF, rng.randint(1, 14)])
        yield kind, data


def large():
    """Requests at and over the two large limits."""
    head = struct.pack(">qq", 1, 0)
    for count in (524288, 524289):
        yield 4, head + b"\x01" + struct.pack(">I", count) + bytes(count)
    for count in (12441600, 12441601):
        yield 13, head + struct.pack(">I", count) + bytes(count)


def values(seed, count):
    """Lines of kind, numbers and bytes of a command to write, also values the reader would refuse."""
    rng = random.Random(seed)
    top, low = (1 << 63) - 1, -(1 << 63)
    long_ = lambda: rng.choice([0, 1, -1, top, low, rng.randint(low, top), rng.randint(0, 1 << 40)])
    int_ = lambda: rng.choice([0, 1, -1, (1 << 31) - 1, -(1 << 31), rng.randint(-(1 << 31), (1 << 31) - 1), 48000])
    bit = lambda: rng.randint(0, 1)
    many = lambda: [long_() for _ in range(rng.choice([0, 1, 2, 16, 17, 40]))]
    raw = lambda: "x" + rng.randbytes(rng.choice([0, 1, 7, 64, 300])).hex()
    text = lambda: "x" + "".join(rng.choice(["m", "p4", ".", "\ufeff", "é", "😀", "\0"])
                                 for _ in range(rng.choice([0, 1, 3, 6, 20]))).encode().hex()
    for _ in range(count):
        kind, data = rng.randint(1, 14), "-"
        if kind in (1, 11):
            numbers = [0]
        elif kind == 2:
            numbers = [long_(), long_(), bit(), bit(), bit(), int_()]
        elif kind in (3, 6):
            numbers = [long_()] + many()
        elif kind == 4:
            numbers, data = [long_(), long_()], rng.choice(["-", raw()])
        elif kind == 5:
            numbers = [long_(), long_(), int_()] + many()
        elif kind == 8:
            numbers = [long_(), long_(), int_(), int_()]
        elif kind == 9:
            numbers = [bit()]
        elif kind == 10:
            numbers, data = [0], text()
        elif kind == 12:
            numbers = [long_(), bit()]
            numbers += [int_() for _ in range(6)] + [bit(), bit()] if numbers[1] else [int_() for _ in range(5)]
        elif kind == 13:
            numbers, data = [long_(), long_()], raw()
        else:
            numbers = [long_()]
        yield f"{kind} {','.join(map(str, numbers))} {data}"


def packed(cases):
    return b"".join(struct.pack(">II", kind, len(data)) + data for kind, data in cases)


def run(program, data, count, *arguments):
    output = subprocess.run([program, *arguments], input=data, capture_output=True, check=True).stdout.decode()
    if not output.endswith("\n"):
        raise SystemExit(f"{program}: missing final newline in replies")
    replies = output.replace("\r\n", "\n")[:-1].split("\n")
    if any(not line.strip() or "\r" in line for line in replies):
        raise SystemExit(f"{program}: malformed reply")
    if len(replies) != count:
        raise SystemExit(f"{program}: expected {count} replies, got {len(replies)}")
    return replies


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--cases", type=int, default=200000)
    parser.add_argument("--seeds", type=int, nargs="+", default=[1, 2, 3])
    parser.add_argument("--bench", action="store_true")
    parser.add_argument("--record", type=Path)
    options = parser.parse_args()
    if options.cases <= 0:
        parser.error("--cases must be positive")
    sys.stdout.reconfigure(line_buffering=True)
    with TemporaryDirectory() as folder:
        source, swift = Path(folder, "main.swift"), str(Path(folder, "swift"))
        source.write_text(swift_source())
        subprocess.run(["swiftc", "-O", "-swift-version", "5", str(source), "-o", swift], check=True)
        subprocess.run(["cargo", "build", "--release", "--quiet", "--example", "compare"], cwd=CRATE, check=True)
        target = Path(__import__("os").environ.get("CARGO_TARGET_DIR", CRATE.parent / "target"))
        rust = str(target / "release/examples/compare")
        failed = 0
        for seed in options.seeds:
            cases = list(requests(seed, options.cases)) + list(large())
            data = packed(cases)
            expected, actual = run(swift, data, len(cases)), run(rust, data, len(cases))
            different = [i for i, (a, b) in enumerate(zip(expected, actual)) if a != b]
            accepted = sum(line != "-" for line in expected)
            kinds = len({line.split()[0] for line in expected} - {"-"})
            print(f"seed {seed}: {len(cases)} requests, Swift accepts {accepted} of {kinds} forms, "
                  f"{len(different)} differences, answers {len(expected)} and {len(actual)}")
            for i in different[:5]:
                print("  kind", cases[i][0], cases[i][1][:80].hex(), "Swift:", expected[i], "Rust:", actual[i])
            failed += bool(different) or not len(expected) == len(actual) == len(cases)
        for seed in options.seeds:
            lines = list(values(seed, options.cases))
            data = ("\n".join(lines) + "\n").encode()
            expected, actual = run(swift, data, len(lines), "write"), run(rust, data, len(lines), "write")
            different = [i for i, (a, b) in enumerate(zip(expected, actual)) if a != b]
            print(f"seed {seed}: {len(lines)} commands written, {len(different)} differences in the bytes, "
                  f"answers {len(expected)} and {len(actual)}")
            for i in different[:5]:
                print("  ", lines[i][:200], "Swift:", expected[i], "Rust:", actual[i])
            failed += bool(different) or not len(expected) == len(actual) == len(lines)
        if options.record:
            chosen, seen = [], {}
            for kind, data in requests(7, 20000):
                chosen.append((kind, data))
            answers = run(swift, packed(chosen), len(chosen))
            lines = []
            for (kind, data), answer in zip(chosen, answers):
                key = (kind, answer.split()[0])
                if seen.get(key, 0) < 3 and len(data) < 200:
                    seen[key] = seen.get(key, 0) + 1
                    lines.append(f"{kind}|{data.hex()}|{answer}")
            recording = lines
        if options.bench:
            top = struct.pack(">qq", 1, 0)
            table = [
                ("close", (7, struct.pack(">q", 1)), 200000),
                ("open", (2, struct.pack(">qq", 1, 1000) + b"\x01\x00\x01"), 200000),
                ("read, 16 frames", (3, struct.pack(">qI", 1, 16) + struct.pack(">q", 5) * 16), 100000),
                ("pictures of an encoding", (12, struct.pack(">q", 1) + b"\x01" + struct.pack(">6I", 1920, 1080, 30000, 60, 30000, 10 ** 6) + b"\x00\x00"), 200000),
                ("write, 1.4 MB picture", (13, top + struct.pack(">I", 1382400) + bytes(1382400)), 100000),
                ("write, 12.4 MB picture", (13, top + struct.pack(">I", 12441600) + bytes(12441600)), 100000),
                ("read, claims 4 billion frames", (3, struct.pack(">qI", 1, 0xFFFFFFFF)), 200000),
            ]
            for label, case, turns in table:
                medians = [statistics.median(float(run(program, packed([case]), 1, "bench", str(turns))[0]) for _ in range(15))
                           for program in (swift, rust)]
                print(f"| {label} | {medians[0]:.1f} ns | {medians[1]:.1f} ns |")
            for label, case, turns in table[:-1]:
                if len(case[1]) > 1 << 20:
                    turns = 200
                medians = [statistics.median(float(run(program, packed([case]), 1, "rewrite", str(turns))[0]) for _ in range(15))
                           for program in (swift, rust)]
                print(f"| written: {label} | {medians[0]:.1f} ns | {medians[1]:.1f} ns |")
        if options.record:
            options.record.write_bytes(("\n".join(recording) + "\n").encode())
            print(f"recorded {len(recording)} Swift answers")
        raise SystemExit(1 if failed else 0)


if __name__ == "__main__":
    main()
