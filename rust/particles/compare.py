from itertools import zip_longest
from pathlib import Path
from statistics import median
from tempfile import TemporaryDirectory
import argparse
import os
import struct
import subprocess

HERE = Path(__file__).resolve().parent
PACKAGES = HERE.parents[1] / "packages"
EFFECTS = PACKAGES / "SceneEffects" / "Sources" / "SceneEffectsCore"
DIALOGS = PACKAGES / "LockdownMode" / "Sources" / "LockdownDialogs"
FILES = (EFFECTS / "BurstSimulation.swift", EFFECTS / "ReactionBurstPattern.swift",
         DIALOGS / "ConfirmationParticles.swift")
RECORDED = HERE / "tests" / "swift.txt"
LIVE, KEPT = ("1500", "1000"), ("60", "60")
EXE = ".exe" if os.name == "nt" else ""
DRIVER = """import Foundation

struct Reader {
    let words: [UInt64]
    var at = 0

    mutating func word() -> UInt64 {
        at += 1
        return words[at - 1]
    }

    mutating func number() -> Double { Double(bitPattern: word()) }
    mutating func flag() -> Bool { word() != 0 }
    mutating func size() -> CGSize { CGSize(width: number(), height: number()) }
}

struct Answer {
    var words: [UInt32] = []

    mutating func put(_ value: Float) { words.append((value.isNaN ? .nan : value).bitPattern) }

    mutating func put(_ value: Double) {
        let bits = (value.isNaN ? .nan : value).bitPattern
        words.append(UInt32(truncatingIfNeeded: bits))
        words.append(UInt32(truncatingIfNeeded: bits >> 32))
    }

    mutating func put(_ burst: BurstSimulation, finished: Bool) {
        let particles = burst.particles
        words += [finished ? 1 : 0, burst.hidden ? 1 : 0, UInt32(particles.count)]
        put(burst.firstStep ?? -1)
        for particle in particles {
            words.append(UInt32(particle.sprite))
            put(Double(particle.size.width))
            put(Double(particle.size.height))
            put(Double(particle.position.x))
            put(Double(particle.position.y))
            put(Double(particle.scale))
            put(particle.mass)
            put(particle.spin)
            put(particle.velocity.x)
            put(particle.velocity.y)
            put(particle.rotation)
            put(particle.opacity)
        }
    }

    mutating func put(_ frame: ConfirmationParticleFrame) {
        for value in frame.values { for index in 0 ..< 4 { put(value[index]) } }
        let count = words.count, sprites = frame.spriteBuffer
        words.append(0)
        for place in 0 ..< sprites.count / 8 where sprites[place * 8 + 3] > 0 {
            words.append(UInt32(place))
            for value in sprites[place * 8 ..< place * 8 + 5] { put(value) }
            words[count] += 1
        }
    }
}

func burst(_ reader: inout Reader) -> [UInt32] {
    var answer = Answer()
    let effect: BurstSimulation.Effect = reader.flag() ? .strike : .confetti
    let size = reader.size(), stars = reader.flag(), reduced = reader.flag()
    var burst = BurstSimulation(effect, size: size, stars: stars, reduceMotion: reduced, seed: reader.word())
    answer.put(burst, finished: false)
    for _ in 0 ..< reader.word() {
        let duration = reader.number()
        let finished = burst.advance(duration, reduceMotion: reader.flag())
        answer.put(burst, finished: finished)
    }
    return answer.words
}

func hold(_ reader: inout Reader) -> [UInt32] {
    var answer = Answer()
    let particles = ConfirmationParticles()
    for _ in 0 ..< reader.word() {
        let size = reader.size(), progress = reader.number(), delta = reader.number()
        let steps = Int(Int64(bitPattern: reader.word())), reduced = reader.flag(), emitting = reader.flag()
        answer.put(particles.advance(size: size, progress: progress, steps: steps, delta: delta,
                                     reduced: reduced, emitting: emitting))
    }
    return answer.words
}

func advance(_ bursts: inout [BurstSimulation]) -> Bool {
    var finished = true
    for index in bursts.indices { finished = bursts[index].advance(1.0 / 60, reduceMotion: false) && finished }
    return finished
}

func time(_ what: String, _ count: Int, _ rounds: Int) {
    var frames = 0, sum = 0.0
    let start = DispatchTime.now().uptimeNanoseconds
    for _ in 0 ..< rounds {
        if what == "hold" {
            let particles = ConfirmationParticles()
            for index in 0 ..< count {
                let frame = particles.advance(size: CGSize(width: 330, height: 46), progress: min(1, CGFloat(index) / 120),
                                              steps: 1, emitting: index < 120)
                sum += Double(frame.spriteBuffer[3])
                frames += 1
            }
        } else {
            let effect: BurstSimulation.Effect = what == "strike" ? .strike : .confetti
            let size = CGSize(width: 1280, height: 800)
            var bursts = (0 ..< count).map { BurstSimulation(effect, size: size, reduceMotion: false, seed: 42 + UInt64($0)) }
            repeat { frames += 1 } while !advance(&bursts)
            sum += Double(bursts[0].particles[0].position.x)
        }
    }
    let spent = Double(DispatchTime.now().uptimeNanoseconds - start)
    precondition(sum.isFinite)
    print(spent / Double(frames), spent / Double(rounds))
}

let arguments = CommandLine.arguments
if arguments[1] == "time" {
    time(arguments[2], Int(arguments[3])!, Int(arguments[4])!)
} else {
    let data = try Data(contentsOf: URL(fileURLWithPath: arguments[2]))
    var reader = Reader(words: data.withUnsafeBytes { Array($0.bindMemory(to: UInt64.self)) })
    while reader.at < reader.words.count {
        let held = reader.flag(), words = held ? hold(&reader) : burst(&reader)
        if arguments[1] == "hashes" {
            let hash = words.reduce(0xCBF2_9CE4_8422_2325 as UInt64) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }
            print(held ? "hold" : "burst", String(hash, radix: 16))
        } else {
            withUnsafeBytes(of: UInt32(words.count)) { FileHandle.standardOutput.write(Data($0)) }
            words.withUnsafeBytes { FileHandle.standardOutput.write(Data($0)) }
        }
    }
}
"""
STAND_INS = """import Foundation

private let turn = 2 * Double.pi

private func wave(_ turns: Double) -> Double {
    let turn = turns - floor(turns + 0.5)
    let arc = 8 * turn * (1 - 2 * abs(turn))
    return arc * (0.775 + 0.225 * abs(arc))
}

func sin(_ x: Float) -> Float { Float(wave(Double(x) / turn)) }
func cos(_ x: Float) -> Float { Float(wave(Double(x) / turn + 0.25)) }
func sin(_ x: CGFloat) -> CGFloat { CGFloat(wave(Double(x) / turn)) }
func cos(_ x: CGFloat) -> CGFloat { CGFloat(wave(Double(x) / turn + 0.25)) }
func exp(_ x: Float) -> Float { 1 / (1 - x + x * x / 2) }
func atan(_ x: Float) -> Float { 1.5 * x / (1 + x) }
func pow(_ x: Float, _ y: Float) -> Float { 1 + (x - 1) * y }
"""
ROWS = (("Reaction, 7 pieces", "strike", 1, 2000), ("Confetti, 150 pieces", "confetti", 1, 200),
        ("7 x confetti, 1,050 pieces", "confetti", 7, 30), ("67 x confetti, 10,050 pieces", "confetti", 67, 3),
        ("Held button, 11,520 places", "hold", 210, 1))


def run(*args, cwd=None, stdout=None):
    return subprocess.run(args, cwd=cwd, stdout=stdout, check=True, encoding="utf-8").stdout


def build(directory):
    target = directory / "target"
    run("cargo", "build", "--release", "--locked", "--target-dir", target,
        "-p", "telegram-particles", "--example", "compare", cwd=HERE)
    (directory / "main.swift").write_text(DRIVER, encoding="utf-8")
    (directory / "StandIns.swift").write_text(STAND_INS, encoding="utf-8")
    exports = "@_exported import Foundation\n#if canImport(CoreGraphics)\n@_exported import CoreGraphics\n#endif\n"
    (directory / "LoomGeometry.swift").write_text(exports, encoding="utf-8")
    run("swiftc", "-parse-as-library", "-emit-module", "-module-name", "LoomGeometry", "LoomGeometry.swift", cwd=directory)
    return target / "release" / "examples" / ("compare" + EXE)


def build_swift(directory, name, *more):
    program = directory / (name + EXE)
    run("swiftc", "-O", "-wmo", "-I", directory, "main.swift", *more, *FILES, "-o", program, cwd=directory)
    return program


def answers(*args):
    with subprocess.Popen(args, stdout=subprocess.PIPE) as process:
        while head := process.stdout.read(4):
            size = 4 * int.from_bytes(head, "little")
            data = process.stdout.read(size)
            if len(data) != size:
                raise SystemExit("a program stopped early")
            yield data
    if process.returncode:
        raise SystemExit("a program failed")


def difference(index, *data):
    swift, rust = (struct.unpack(f"<{len(part) // 4}I", part) for part in data)
    place = next((i for i, (a, b) in enumerate(zip(swift, rust)) if a != b), min(len(swift), len(rust)))
    a, b = (f"{words[place]:08x}" if place < len(words) else "nothing" for words in (swift, rust))
    return f"case {index}, value {place} of {len(swift)} and {len(rust)}: Swift {a}, Rust {b}"


def compare(rust, directory):
    print(run(rust, "cases", directory / "cases", *LIVE, stdout=subprocess.PIPE).strip(), flush=True)
    swift, values = build_swift(directory, "reference"), 0
    pairs = zip_longest(answers(swift, "answers", directory / "cases"), answers(rust, "answers", *LIVE), fillvalue=b"")
    for index, (a, b) in enumerate(pairs):
        if a != b:
            raise SystemExit(difference(index, a, b))
        values += len(a) // 4
    print(f"{values:,} values of 32 bits, all the same")


def record(rust, directory):
    run(rust, "cases", directory / "kept", *KEPT, stdout=subprocess.PIPE)
    recorder = build_swift(directory, "recorder", "StandIns.swift")
    return run(recorder, "hashes", directory / "kept", stdout=subprocess.PIPE)


def measure(swift, rust):
    print("| What | Swift, a frame | Rust, a frame | Times faster | Swift, whole | Rust, whole |")
    print("|---|---:|---:|---:|---:|---:|")
    for name, *work in ROWS:
        results = {swift: [], rust: []}
        for turn in range(9):
            for program in (swift, rust) if turn % 2 else (rust, swift):
                line = run(program, "time", *map(str, work), stdout=subprocess.PIPE)
                results[program].append([float(number) / 1000 for number in line.split()])
        (a, whole_a), (b, whole_b) = (map(median, zip(*results[program])) for program in (swift, rust))
        print(f"| {name} | {a:,.2f} us | {b:,.2f} us | {a / b:.1f} | {whole_a / 1000:,.3f} ms | {whole_b / 1000:,.3f} ms |",
              flush=True)


def main():
    parser = argparse.ArgumentParser(description="The particles of the Swift files in this repository and of the crate")
    parser.add_argument("--time", action="store_true", help="the time of a frame, nine runs in turns")
    parser.add_argument("--record", action="store_true", help="write tests/swift.txt anew")
    args = parser.parse_args()
    with TemporaryDirectory() as scratch:
        directory = Path(scratch).resolve()
        rust = build(directory)
        if args.time:
            measure(build_swift(directory, "reference"), rust)
        elif args.record:
            RECORDED.write_bytes(record(rust, directory).encode())
        else:
            compare(rust, directory)


if __name__ == "__main__":
    main()
