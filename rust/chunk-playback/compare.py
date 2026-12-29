import argparse
import os
import random
import statistics
import struct
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

CRATE = Path(__file__).resolve().parent
ROOT = CRATE.parents[1]
PLAYER = ROOT / "packages/TelegramMedia/Sources/ChunkMediaPlayer"

STUB = r"""public final class EngineTempBoxFile {
    public let path: String
    public init(path: String) { self.path = path }
}
"""

SWIFT_DRIVER = r"""import Foundation

func number(_ word: Substring) -> Double { Double(bitPattern: UInt64(word, radix: 16)!) }
func option(_ word: Substring) -> Double? { word == "-" ? nil : number(word) }

func bits(_ value: Double) -> String {
    let text = String(value.isNaN ? 0x7ff8_0000_0000_0000 : value.bitPattern, radix: 16)
    return String(repeating: "0", count: 16 - text.count) + text
}

func written(_ value: Rules.PlaybackSelection, _ indices: [String: Int]) -> String {
    var out = " \(value.isPlaying ? 1 : 0) \(bits(value.validFrom)) \(bits(value.validUntil)) \(value.parts.count)"
    out += " \(value.parts.last.map { bits($0.endTime) } ?? "-")"
    for part in value.parts {
        out += " \(indices[part.content.file.path]!),\(part.clippedStartTime.map(bits) ?? "-")"
    }
    return out
}

func part(_ name: String, _ start: Double, _ clipped: Double?, _ end: Double) -> ChunkMediaPlayerPart {
    ChunkMediaPlayerPart(startTime: start, clippedStartTime: clipped, endTime: end,
                         content: .init(file: EngineTempBoxFile(path: name)), codecName: nil, offsetTime: 0)
}

func answer(_ line: String) -> String {
    let words = line.split(separator: " ")
    let playing = words[0] == "1"
    let first = number(words[1]), second = number(words[2]), target = number(words[3]), duration = number(words[4])
    let minimum = number(words[5]), started = words[6] == "1", notBefore = option(words[7]), now = number(words[8])
    var indices: [String: Int] = [:]
    var at = 9
    func list(_ name: String) -> [ChunkMediaPlayerPart] {
        let count = Int(words[at])!
        let found = words[(at + 1) ..< (at + 1 + count)].enumerated().map { index, word -> ChunkMediaPlayerPart in
            let fields = word.split(separator: ",")
            let value = part("\(name)\(index)", number(fields[0]), option(fields[1]), number(fields[2]))
            indices[value.content.file.path] = index
            return value
        }
        at += 1 + count
        return found
    }
    let parts = list("a")
    let later = list("b")
    var out = "refused"
    if !parts.contains(where: { $0.startTime.isNaN }) {
        let state = ChunkMediaPlayerPartsState(duration: nil, content: .parts(parts))
        guard case let .parts(sorted) = Rules.orderedPartsState(state).content else { fatalError() }
        out = "\(sorted.count)" + sorted.map { " \(indices[$0.content.file.path]!)" }.joined()
    }
    let one = Rules.playbackParts(parts, at: first, isPlaying: playing)
    out += written(one, indices)
    let two = Rules.playbackParts(later, at: second, isPlaying: playing, previous: one)
    out += written(two, indices)
    out += written(two.forSeek(to: target, duration: duration), indices)
    let buffer = Rules.playableBuffer(later, at: second)
    let wait = Rules.shouldBufferParts(playableDuration: buffer.duration, minimumPlayableDuration: minimum,
                                       hasStartedSinceSeek: started, startNotBefore: notBefore, now: now)
    return out + " \(bits(buffer.duration)) \(buffer.end.map(bits) ?? "-") \(wait ? 1 : 0)"
}

func bench(_ count: Int, _ rounds: Int) {
    let parts = (0 ..< count).map { part(String($0), Double($0), nil, Double($0) + 1) }
    let start = DispatchTime.now().uptimeNanoseconds
    var total = 0.0
    for round in 0 ..< rounds {
        let timestamp = Double(round % count) + 0.25
        total += Double(Rules.playbackParts(parts, at: timestamp, isPlaying: true).parts.count)
        total += Rules.playableBuffer(parts, at: timestamp).duration
    }
    let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    print(String(format: "%.3f %.2f", ms, total))
}

let args = Array(CommandLine.arguments.dropFirst())
if args.count == 2 {
    bench(Int(args[0])!, Int(args[1])!)
} else {
    while let line = readLine() { print(answer(line)) }
}
"""


def rules():
    source = (PLAYER / "ChunkMediaPlayerV2.swift").read_text(encoding="utf-8")
    begin = source.index("    static func orderedPartsState(")
    end = source.index("    private func setHasSound(")
    return "import Foundation\n\nenum Rules {\n" + source[begin:end] + "}\n"


def build(folder, overflow_checks):
    part = (PLAYER / "ChunkMediaPlayerPart.swift").read_text(encoding="utf-8").replace("import TelegramCore\n", "")
    files = {"main.swift": SWIFT_DRIVER, "Rules.swift": rules(), "Part.swift": part, "EngineTempBoxFile.swift": STUB}
    for name, text in files.items():
        (folder / name).write_text(text, encoding="utf-8")
    swift = folder / "playback_swift"
    subprocess.run(["swiftc", "-O", "-wmo", *(folder / name for name in files), "-o", swift], check=True, cwd=folder)
    target = folder / ("target_checked" if overflow_checks else "target_release")
    env = os.environ.copy()
    if overflow_checks:
        env["RUSTFLAGS"] = (env.get("RUSTFLAGS", "") + " -C overflow-checks=on").strip()
    subprocess.run(
        ["cargo", "build", "--release", "--locked", "--example", "playback", "--manifest-path", ROOT / "rust/Cargo.toml",
         "-p", "telegram-chunk-playback", "--target-dir", target],
        check=True, cwd=folder, env=env,
    )
    return swift, target / "release/examples/playback"


def bits(value):
    return f"{struct.unpack('<Q', struct.pack('<d', value))[0]:016x}"


def case(rng):
    odd = rng.random() < 0.1

    def value(near):
        if odd and rng.random() < 0.15:
            return rng.choice([0.0, -0.0, float("inf"), float("-inf"), float("nan"), 1e300, -5.0])
        return rng.choice([near, near + 0.5, near - 0.5, near + rng.uniform(-2.0, 2.0), near // 1.0])

    def list_of_parts():
        parts = []
        clock = rng.choice([0.0, 0.0, 3.0, -2.0])
        for _ in range(rng.choice([0, 1, 2, 3, 5, 8, 20])):
            start = value(clock)
            end = value(start + rng.choice([0.0, 0.3, 1.0, 1.0, 4.0]))
            clipped = "-" if rng.random() < 0.8 else bits(value(start + 0.2))
            parts.append(f"{bits(start)},{clipped},{bits(end)}")
            clock = end + rng.choice([0.0, 0.0, 0.5, 0.6, -0.7, 2.0])
        if rng.random() < 0.2:
            rng.shuffle(parts)
        return parts, clock

    parts, clock = list_of_parts()
    later = parts if rng.random() < 0.5 else list_of_parts()[0]
    moment = value(rng.uniform(-2.0, clock + 3.0 if clock == clock and abs(clock) < 1e6 else 10.0))
    words = [str(rng.randrange(2)), bits(moment), bits(value(moment + rng.choice([0.0, 0.1, 1.0, -3.0]))),
             bits(value(moment + 2.0)), bits(value(clock)), bits(rng.choice([0.0, 1.0, 2.5])), str(rng.randrange(2)),
             "-" if rng.random() < 0.5 else bits(value(10.0)), bits(value(10.0))]
    return " ".join(words + [str(len(parts)), *parts, str(len(later)), *later])


def answers(binary, cases):
    text = "".join(line + "\n" for line in cases)
    return subprocess.run([binary], input=text, capture_output=True, text=True, check=True).stdout.splitlines()


def compare(folder, seeds, count, record):
    swift, rust = build(folder, True)
    for seed in seeds:
        rng = random.Random(seed)
        cases = [case(rng) for _ in range(count)]
        left, right = answers(swift, cases), answers(rust, cases)
        differences = sum(a != b for a, b in zip(left, right)) + abs(len(left) - len(right))
        refused = sum(line.startswith("refused") for line in left)
        print(f"seed {seed}: {len(cases)} cases, {len(left)} Swift answers, {refused} with a start that is not a number, "
              f"{differences} differences")
        if differences or len(left) != len(cases):
            raise SystemExit(1)
    if record:
        rng = random.Random(seeds[0])
        cases = [case(rng) for _ in range(200)]
        record.write_text("".join(f"{line}|{answer}\n" for line, answer in zip(cases, answers(swift, cases))), encoding="utf-8")
        print(f"recorded {len(cases)} Swift answers")


def bench(folder, repeats):
    swift, rust = build(folder, False)
    for count, rounds in [(3, 100_000), (30, 100_000), (3000, 1_000)]:
        times = {swift: [], rust: []}
        sums = set()
        for turn in range(repeats):
            for binary in [swift, rust] if turn % 2 == 0 else [rust, swift]:
                out = subprocess.run([binary, str(count), str(rounds)], capture_output=True, text=True, check=True).stdout
                ms, total = out.split()
                times[binary].append(float(ms))
                sums.add(total)
        if len(sums) != 1:
            raise SystemExit(f"{count} parts: sums differ {sums}")
        print(f"{count} parts, {rounds} calls: Swift {statistics.median(times[swift]):.3f} ms, "
              f"Rust {statistics.median(times[rust]):.3f} ms (median of {repeats})")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--seed", type=int, nargs="+", default=[1, 2, 3])
    parser.add_argument("--count", type=int, default=100_000)
    parser.add_argument("--record", type=Path)
    parser.add_argument("--bench", action="store_true")
    parser.add_argument("--repeats", type=int, default=9)
    args = parser.parse_args()
    with TemporaryDirectory() as scratch:
        if args.bench:
            bench(Path(scratch), args.repeats)
        else:
            compare(Path(scratch), args.seed, args.count, args.record and args.record.resolve())


if __name__ == "__main__":
    main()
