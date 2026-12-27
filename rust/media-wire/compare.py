#!/usr/bin/env python3
"""Runs the Swift source of the app beside the crate on the same requests.

compare.py [--cases 200000] [--seeds 1 2 3] [--bench] [--record FILE]
The Swift sources are cut out of the files of the app at run time; only the two types of the platform
package that they name are declared here, with their two functions taken from its sources too.
"""

import argparse
import random
import statistics
import struct
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

CRATE = Path(__file__).resolve().parent
PACKAGES = CRATE.parents[1] / "packages"
XPC = PACKAGES / "MediaDecodeXPC/Sources/MediaDecodeXPC"
PLATFORM = PACKAGES / "PlatformServices/Sources/PlatformServices"


def part(path, first, end):
    text = path.read_text()
    start = text.index(first)
    return text[start:text.index(end, start)]


def swift_source():
    imports = "import Foundation\n"
    stubs = """public struct IsolatedOperationID: RawRepresentable { public let rawValue: UInt32; public init(rawValue: UInt32) { self.rawValue = rawValue } }
public enum IsolatedFailureCode: Error { case malformedInput }
"""
    video = PLATFORM / "PlatformVideoFrame.swift"
    edge = next(line for line in video.read_text().splitlines() if "maximumEdge" in line and "static" in line)
    frame = "public enum PlatformVideoFrame {\n" + edge + "\n" + part(video, "    public static func bytes(width", "    public init?(") + "}\n"
    encoder = "public enum PlatformH264EncoderConfiguration {\n" + part(
        PLATFORM / "PlatformH264Encoder.swift", "    public static func size(nearest", "\n}\n") + "\n}\n"
    payload = (PLATFORM / "IsolatedPayload.swift").read_text().replace(imports, "")
    limits = (PACKAGES / "MediaDecodeXPC/Sources/MediaDecodeValidation/MediaDecodeLimits.swift").read_text().replace(imports, "")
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
    case let .open(stream, size, audio, hardware, ignore): return "open \(stream) \(size) \(audio) \(hardware) \(ignore)"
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
        2: lambda: stream() + size() + flag(rng) + flag(rng) + flag(rng),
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


def packed(cases):
    return b"".join(struct.pack(">II", kind, len(data)) + data for kind, data in cases)


def run(program, data, *arguments):
    return subprocess.run([program, *arguments], input=data, capture_output=True, check=True).stdout.decode().splitlines()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--cases", type=int, default=200000)
    parser.add_argument("--seeds", type=int, nargs="+", default=[1, 2, 3])
    parser.add_argument("--bench", action="store_true")
    parser.add_argument("--record", type=Path)
    options = parser.parse_args()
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
            expected, actual = run(swift, data), run(rust, data)
            different = [i for i, (a, b) in enumerate(zip(expected, actual)) if a != b]
            accepted = sum(line != "-" for line in expected)
            kinds = len({line.split()[0] for line in expected} - {"-"})
            print(f"seed {seed}: {len(cases)} requests, Swift accepts {accepted} of {kinds} forms, "
                  f"{len(different)} differences, answers {len(expected)} and {len(actual)}")
            for i in different[:5]:
                print("  kind", cases[i][0], cases[i][1][:80].hex(), "Swift:", expected[i], "Rust:", actual[i])
            failed += bool(different) or not len(expected) == len(actual) == len(cases)
        if options.record:
            chosen, seen = [], {}
            for kind, data in requests(7, 20000):
                chosen.append((kind, data))
            answers = run(swift, packed(chosen))
            lines = []
            for (kind, data), answer in zip(chosen, answers):
                key = (kind, answer.split()[0])
                if seen.get(key, 0) < 3 and len(data) < 200:
                    seen[key] = seen.get(key, 0) + 1
                    lines.append(f"{kind}|{data.hex()}|{answer}")
            options.record.write_text("\n".join(lines) + "\n")
            print(f"recorded {len(lines)} Swift answers")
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
                medians = [statistics.median(float(run(program, packed([case]), "bench", str(turns))[0]) for _ in range(15))
                           for program in (swift, rust)]
                print(f"| {label} | {medians[0]:.1f} ns | {medians[1]:.1f} ns |")
        raise SystemExit(1 if failed else 0)


if __name__ == "__main__":
    main()
