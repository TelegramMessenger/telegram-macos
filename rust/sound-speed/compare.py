import argparse
import os
import statistics
import struct
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

CRATE = Path(__file__).resolve().parent
PROCESSOR = CRATE.parents[1] / "packages/PlatformServices/Sources/PlatformWindows/WindowsPCMProcessor.swift"
EXE = ".exe" if os.name == "nt" else ""
SWIFT = """import Foundation

struct PlatformPCMFormat {
    let sampleRate, channels: Int
    var bytesPerFrame: Int { channels * MemoryLayout<Int16>.size }
}

protocol PlatformPCMSource: AnyObject {
    func render(into bytes: inout [UInt8], count: Int) -> Int
}

final class Recording: PlatformPCMSource {
    let sound: [UInt8]
    var place = 0, wanted = 0

    init(_ sound: [UInt8]) { self.sound = sound }

    func render(into bytes: inout [UInt8], count: Int) -> Int {
        let filled = min(count, sound.count - place)
        bytes.withUnsafeMutableBytes { target in
            sound.withUnsafeBytes { target.copyMemory(from: UnsafeRawBufferPointer(rebasing: $0[place ..< place + filled])) }
            for index in filled ..< count { target[index] = 0 }
        }
        place += filled
        wanted += count
        return filled
    }
}

struct Reader {
    let bytes: [UInt8]
    var place = 0

    mutating func take(_ count: Int) -> [UInt8] {
        defer { place += count }
        return Array(bytes[place ..< place + count])
    }

    mutating func number(_ count: Int = 4) -> UInt64 {
        take(count).reversed().reduce(0) { $0 << 8 | UInt64($1) }
    }
}

func littleEndian(_ value: UInt32) -> [UInt8] { (0 ..< 4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }

func answers(_ path: String) throws -> [UInt8] {
    var cases = Reader(bytes: [UInt8](try Data(contentsOf: URL(fileURLWithPath: path)))), answers: [UInt8] = []
    while cases.place < cases.bytes.count {
        let format = PlatformPCMFormat(sampleRate: Int(cases.number()), channels: Int(cases.number()))
        let source = Recording(cases.take(Int(cases.number())))
        let processor = WindowsPCMProcessor(format: format)
        for _ in 0 ..< cases.number() {
            let count = UInt32(cases.number())
            let speed = Double(bitPattern: cases.number(8)), gain = Float(bitPattern: UInt32(cases.number()))
            guard count < .max else {
                processor.reset()
                continue
            }
            var output = [UInt8](repeating: 0xAA, count: Int(count))
            source.wanted = 0
            processor.render(into: &output, count: output.count, speed: speed, gain: gain, source: source)
            answers += output + littleEndian(UInt32(source.wanted))
        }
    }
    return answers
}

func fingerprint(_ bytes: [UInt8]) -> UInt64 {
    bytes.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }
}

func times(_ words: [String]) throws -> [UInt8] {
    let source = Recording([UInt8](try Data(contentsOf: URL(fileURLWithPath: words[0]))))
    let format = PlatformPCMFormat(sampleRate: Int(words[1])!, channels: Int(words[2])!)
    let processor = WindowsPCMProcessor(format: format), speed = Double(words[4])!, gain = Float(words[5])!
    var output = [UInt8](repeating: 0, count: Int(words[3])! * format.bytesPerFrame)
    var times: [UInt8] = [], hash: UInt64 = 0
    while source.place < source.sound.count {
        let start = DispatchTime.now().uptimeNanoseconds
        processor.render(into: &output, count: output.count, speed: speed, gain: gain, source: source)
        times += littleEndian(UInt32(DispatchTime.now().uptimeNanoseconds - start))
        let one = fingerprint(output), turn = UInt64(times.count / 4 % 64)
        hash ^= one << turn | one >> (64 - turn)
    }
    print(String(hash, radix: 16))
    return times
}

let words = Array(CommandLine.arguments.dropFirst())
let result = words[0] == "cases" ? try answers(words[1]) : try times(Array(words[1...]))
try Data(result).write(to: URL(fileURLWithPath: words.last!))
"""


def run(*command, cwd):
    return subprocess.run([str(word) for word in command], cwd=cwd, check=True, stdout=subprocess.PIPE).stdout


def build(folder):
    source = PROCESSOR.read_text(encoding="utf-8").replace("import PlatformServices\n", "")
    (folder / "processor.swift").write_text(source, encoding="utf-8")
    (folder / "main.swift").write_text(SWIFT, encoding="utf-8")
    swift = folder / ("swift-reference" + EXE)
    run("swiftc", "-O", "-wmo", "-num-threads", "3", "main.swift", "processor.swift", "-o", swift, cwd=folder)
    target = folder / "target"
    run("cargo", "build", "--release", "--locked", "-j", "3", "--example", "compare", "--target-dir", target, cwd=CRATE)
    return swift, target / "release/examples" / ("compare" + EXE)


def scripts(data):
    offset = 0
    while offset < len(data):
        _, channels, length = struct.unpack_from("<III", data, offset)
        steps_at = offset + 12 + length
        steps, = struct.unpack_from("<I", data, steps_at)
        end = steps_at + 4 + 16 * steps
        calls = [
            (call, count, speed, gain)
            for call, (count, speed, gain) in enumerate(struct.iter_unpack("<Idf", data[steps_at + 4:end]))
            if count != 0xFFFFFFFF
        ]
        yield data[offset:end], channels, calls
        offset = end


def fingerprint(data):
    result = 0xCBF29CE484222325
    for byte in data:
        result = ((result ^ byte) * 0x100000001B3) & 0xFFFFFFFFFFFFFFFF
    return f"{result:016x}"


def compare(folder, swift, rust, seed, count, record):
    run(rust, "cases", seed, count, "cases.bin", "rust.bin", cwd=folder)
    run(swift, "cases", "cases.bin", "swift.bin", cwd=folder)
    expected_size = (folder / "swift.bin").stat().st_size
    rows = [f"{seed} {count}"]
    data = memoryview((folder / "cases.bin").read_bytes())
    with (folder / "swift.bin").open("rb") as swift_file, (folder / "rust.bin").open("rb") as rust_file:
        for index, (case, channels, calls) in enumerate(scripts(data)):
            size = sum(length + 4 for _, length, _, _ in calls)
            expected, actual = swift_file.read(size), rust_file.read(size)
            if len(expected) != size or len(actual) != size:
                sys.exit(f"case {index}: truncated Swift or Rust output")
            if expected != actual:
                offset = 0
                for call, length, speed, gain in calls:
                    end = offset + length + 4
                    left, right = expected[offset:end], actual[offset:end]
                    if left != right:
                        byte = next(i for i, (a, b) in enumerate(zip(left, right)) if a != b)
                        if byte >= length:
                            what = f"input request {int.from_bytes(left[length:], 'little')} vs {int.from_bytes(right[length:], 'little')} bytes"
                        elif byte < length // (2 * channels) * (2 * channels):
                            sample = byte // 2
                            values = [struct.unpack_from("<h", chunk, 2 * sample)[0] for chunk in (left, right)]
                            what = f"frame {sample // channels}, channel {sample % channels}, sample {values[0]} vs {values[1]}"
                        else:
                            what = f"padding byte {byte}, {left[byte]} vs {right[byte]}"
                        sys.exit(f"case {index}, call {call}, speed {speed}, gain {gain}: Swift vs Rust {what}")
                    offset = end
            if record:
                full = f" {expected.hex()}" if index < 4 else ""
                rows.append(f"{index} {fingerprint(case)} {fingerprint(expected)}{full}")
        if swift_file.read(1) or rust_file.read(1):
            sys.exit("trailing Swift or Rust output")
    if record:
        record.write_text("\n".join(rows) + "\n", encoding="utf-8", newline="\n")
    print(f"{count} scripts, {expected_size} bytes of answers, no difference")


BENCHMARKS = {"0.5": (0.5, 1.0), "1.5": (1.5, 1.0), "2": (2.0, 1.0), "1.5-half": (1.5, 0.5)}


def benchmark(folder, swift, rust, rate, seconds, repeats, selected):
    frames, channels = rate // 50, 2
    run(rust, "speech", rate, channels, seconds, "speech.pcm", cwd=folder)
    print("| Speed | Gain | Swift ms | Rust ms | Speedup | Swift s/ms | Rust s/ms | Median call Swift / Rust (µs) | Max observed Swift / Rust (µs) |")
    print("| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |", flush=True)
    for row in selected:
        speed, gain = BENCHMARKS[row]
        timings = {swift: [], rust: []}
        expected_hash = None
        for attempt in range(repeats):
            for executable in [(swift, rust), (rust, swift)][attempt % 2]:
                digest = run(executable, "time", "speech.pcm", rate, channels, frames, speed, gain, "calls.bin", cwd=folder)
                if expected_hash is None:
                    expected_hash = digest
                if digest != expected_hash:
                    sys.exit(f"{row}, run {attempt + 1}: the Swift and Rust audio hashes differ")
                calls = [ns for ns, in struct.iter_unpack("<I", (folder / "calls.bin").read_bytes())]
                timings[executable].append((sum(calls) / 1e6, statistics.median(calls) / 1e3, max(calls) / 1e3))
        stats = [
            (statistics.median(total), statistics.median(middle), max(worst))
            for total, middle, worst in (zip(*timings[executable]) for executable in (swift, rust))
        ]
        (swift_ms, swift_call, swift_max), (rust_ms, rust_call, rust_max) = stats
        print(
            f"| {speed:g} | {gain:g} | {swift_ms:.2f} | {rust_ms:.2f} | {swift_ms / rust_ms:.2f}× "
            f"| {seconds / swift_ms:.3f} | {seconds / rust_ms:.3f} "
            f"| {swift_call:.2f} / {rust_call:.2f} | {swift_max:.2f} / {rust_max:.2f} |",
            flush=True,
        )
        for executable in (swift, rust):
            numbers = ", ".join(f"{total:.2f}" for total, _, _ in timings[executable])
            print(f"{row} {executable.name} runs in ms: {numbers}", file=sys.stderr, flush=True)
        print(f"{row} audio fingerprint: {expected_hash.decode('ascii').strip()}", file=sys.stderr, flush=True)


def main():
    parser = argparse.ArgumentParser(description="Compare the repository's Swift processor with Rust")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--record", type=Path, help="write fingerprints and four full answers from Swift")
    mode.add_argument("--time", action="store_true", help="run the Release benchmark")
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--count", type=int, default=4_000, help="number of scripts including the four small fixtures")
    parser.add_argument("--folder", type=Path, help="keep the programs and the files")
    parser.add_argument("--sample-rate", type=int, choices=[44_100, 48_000], default=44_100)
    parser.add_argument("--seconds", type=int, default=600)
    parser.add_argument("--repeats", type=int, default=9)
    parser.add_argument("--speed", action="append", choices=BENCHMARKS, help="benchmark rows to run")
    args = parser.parse_args()
    if args.count < 1 or args.seconds < 1 or args.repeats < 1 or not 0 <= args.seed < 2**64:
        parser.error("count, seconds and repeats must be positive, and seed must fit in a u64")
    with TemporaryDirectory() as scratch:
        folder = (args.folder or Path(scratch)).resolve()
        folder.mkdir(parents=True, exist_ok=True)
        swift, rust = build(folder)
        if args.time:
            benchmark(folder, swift, rust, args.sample_rate, args.seconds, args.repeats, args.speed or BENCHMARKS)
        else:
            compare(folder, swift, rust, args.seed, args.count, args.record)


if __name__ == "__main__":
    main()
