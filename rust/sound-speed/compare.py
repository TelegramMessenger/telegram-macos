import argparse
import os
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
    swift = folder / ("swift" + EXE)
    run("swiftc", "-O", "-wmo", "main.swift", "processor.swift", "-o", swift, cwd=folder)
    target = folder / "target"
    run("cargo", "build", "--release", "--locked", "--example", "compare", "--target-dir", target, cwd=CRATE)
    return swift, target / "release/examples" / ("compare" + EXE)


def main():
    parser = argparse.ArgumentParser(description="The Swift processor of this repository and the crate make the same sound")
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--count", type=int, default=4_000, help="number of random scripts")
    parser.add_argument("--folder", type=Path, help="keeps the programs and the files")
    arguments = parser.parse_args()
    with TemporaryDirectory() as scratch:
        folder = (arguments.folder or Path(scratch)).resolve()
        folder.mkdir(parents=True, exist_ok=True)
        swift, rust = build(folder)
        run(rust, "cases", arguments.seed, arguments.count, "cases.bin", "rust.bin", cwd=folder)
        run(swift, "cases", "cases.bin", "swift.bin", cwd=folder)
        a, b = (folder / "swift.bin").read_bytes(), (folder / "rust.bin").read_bytes()
        if a != b:
            place = next((place for place, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
            sys.exit(f"{arguments.count} scripts: byte {place} of the answers differs")
        print(f"{arguments.count} scripts, {len(a)} bytes of answers, no difference")


if __name__ == "__main__":
    main()
