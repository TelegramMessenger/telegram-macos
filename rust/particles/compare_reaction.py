from pathlib import Path
from statistics import median
from tempfile import TemporaryDirectory
import argparse
import math
import os
import random
import struct
import subprocess

HERE = Path(__file__).resolve().parent
SOURCE = HERE.parents[1] / "packages" / "SceneEffects" / "Sources" / "SceneEffectsCore" / "ReactionBurstPattern.swift"
EXE = ".exe" if os.name == "nt" else ""
DRIVER = """import Foundation

func put(_ sample: ReactionBurstPattern.Sample, into words: inout [UInt64]) {
    for value in [sample.position.x, sample.position.y, sample.scale.width, sample.scale.height, sample.opacity] {
        words.append((value.isNaN ? Double.nan : Double(value)).bitPattern)
    }
}

let arguments = CommandLine.arguments
if arguments[1] == "time" {
    func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) }
    var sum = 0.0, start = now()
    sum += Double(ReactionBurstPattern.tracks[0][5].position.x)
    let first = (now() - start) / 1000
    start = now()
    for _ in 0 ..< 200 {
        let steps = Int(ceil(ReactionBurstPattern.duration * 120))
        let tracks = (0 ..< ReactionBurstPattern.copyCount).map { copy in
            (0 ... steps).map { ReactionBurstPattern.sample(copy: copy, frame: ReactionBurstPattern.frameCount * CGFloat($0) / CGFloat(steps)) }
        }
        sum += Double(tracks[0][5].position.x)
    }
    let whole = (now() - start) / 200_000
    start = now()
    for turn in 0 ..< 200_000 {
        sum += Double(ReactionBurstPattern.sample(copy: turn % 7, frame: CGFloat(turn % 910) / 10).position.x)
    }
    let one = (now() - start) / 200_000
    precondition(sum.isFinite)
    print(first, whole, one)
} else {
    let data = try Data(contentsOf: URL(fileURLWithPath: arguments[2]))
    let cases = data.withUnsafeBytes { Array($0.bindMemory(to: UInt64.self)) }
    var words: [UInt64] = []
    for index in stride(from: 0, to: cases.count, by: 2) {
        put(ReactionBurstPattern.sample(copy: Int(cases[index]), frame: CGFloat(Double(bitPattern: cases[index + 1]))), into: &words)
    }
    for track in ReactionBurstPattern.tracks { for sample in track { put(sample, into: &words) } }
    words.withUnsafeBytes { FileHandle.standardOutput.write(Data($0)) }
}
"""


def frames():
    values = [0.0, -0.0, math.nan, math.inf, -math.inf, 1e308, -1e308, 5e-324]
    times = [3, 4, 5, 7, 8, 13, 17, 19, 20, 21, 36, 41, 42, 43, 46, 47, 48.884765625, 49, 50, 52, 53, 55,
             55.8671875, 56, 57.842, 59, 60, 61, 62, 63, 65, 66, 67, 69, 70.109375, 72, 73.47265625, 74, 75, 76, 77, 79]
    for time in times:
        values += [float(time), math.nextafter(time, -math.inf), math.nextafter(time, math.inf)]
    source = random.Random(7)
    values += [source.uniform(-5, 95) for _ in range(30000)]
    values += [source.choice(times) + source.uniform(-1e-3, 1e-3) for _ in range(5000)]
    return values


def record(swift, directory):
    cases = [(copy, step * 3.7 - 4.0) for copy in range(7) for step in range(27)]
    path = directory / "kept"
    path.write_bytes(b"".join(struct.pack("<Qd", *case) for case in cases))
    words = subprocess.run([swift, "answers", path], capture_output=True, check=True).stdout
    lines = []
    for index, (copy, frame) in enumerate(cases):
        values = struct.unpack_from("<5d", words, index * 40)
        lines.append(" ".join([str(copy), repr(frame), *map(repr, values)]))
    (HERE / "tests" / "reaction_swift.txt").write_bytes(("\n".join(lines) + "\n").encode())


def main():
    parser = argparse.ArgumentParser(description="The reaction burst of the Swift file and of the crate")
    parser.add_argument("--time", action="store_true", help="nine runs in turns")
    parser.add_argument("--record", action="store_true", help="write tests/reaction_swift.txt anew")
    args = parser.parse_args()
    with TemporaryDirectory() as scratch:
        directory = Path(scratch).resolve()
        subprocess.run(["cargo", "build", "--release", "--locked", "--target-dir", directory / "target",
                        "-p", "telegram-particles", "--example", "reaction"], cwd=HERE, check=True)
        rust = directory / "target" / "release" / "examples" / ("reaction" + EXE)
        (directory / "main.swift").write_text(DRIVER, encoding="utf-8")
        swift = directory / ("reference" + EXE)
        subprocess.run(["swiftc", "-O", "-wmo", "main.swift", SOURCE, "-o", swift], cwd=directory, check=True)
        if args.record:
            record(swift, directory)
            return
        if args.time:
            results = {swift: [], rust: []}
            for turn in range(9):
                for program in (swift, rust) if turn % 2 else (rust, swift):
                    line = subprocess.run([program, "time"], capture_output=True, check=True, text=True).stdout
                    results[program].append([float(number) for number in line.split()])
            a, b = (list(map(median, zip(*results[program]))) for program in (swift, rust))
            rows = (("all tracks, first time", "us"), ("all tracks again", "us"), ("one sample", "ns"))
            for (name, unit), x, y in zip(rows, a, b):
                print(f"| {name} | {x:,.0f} {unit} | {y:,.0f} {unit} | {x / y:.1f} |")
            return
        cases = [(copy, frame) for copy in range(7) for frame in frames()]
        path = directory / "cases"
        path.write_bytes(b"".join(struct.pack("<Qd", *case) for case in cases))
        a, b = (subprocess.run([program, "answers", path], capture_output=True, check=True).stdout
                for program in (swift, rust))
        if a != b:
            place = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
            raise SystemExit(f"different at byte {place} of {len(a)} and {len(b)}, case {cases[min(place // 40, len(cases) - 1)]}")
        print(f"{len(cases):,} frames and all tracks: {len(a) // 8:,} values, all the same")


if __name__ == "__main__":
    main()
