import argparse
import os
import random
import statistics
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

CRATE = Path(__file__).resolve().parent
ROOT = CRATE.parents[1]
SOURCE = ROOT / "packages/AIAssistantUI/Sources/AssistantMotion/AIDuckModel.swift"

SWIFT_DRIVER = r"""import Foundation

extension UserDefaults {
    static var settings: UserDefaults { .standard }
}

let styles: [AIDuckStyle] = [.blue, .clear, .yellow]
let scenes = ["chat", "laptop", "detective"]
let poses: [AIDuckPose] = [.rest, .chat, .laptop, .detective]
let clips = styles.flatMap { style in scenes.map { "\(style.rawValue)-\($0)" } }

func hex(_ value: Double) -> String {
    let text = String(value.bitPattern, radix: 16)
    return String(repeating: "0", count: 16 - text.count) + text
}

func written(_ runs: [AIDuckRun]) -> String {
    var out = " \(runs.count)"
    for run in runs {
        out += " \(clips.firstIndex(of: run.clip)!),\(run.range.lowerBound),\(run.range.upperBound),\(hex(run.rate))"
    }
    return out
}

func answer(_ line: String) -> String {
    let words = line.split(separator: " ").map(String.init)
    let clip = clips[Int(words[2])!]
    let index = Int(words[3])!
    let rate = Double(bitPattern: UInt64(words[4], radix: 16)!)
    let style = styles[Int(words[5])!]
    let pose = poses[Int(words[6])!]
    let position = AIDuckPosition(clip: clip, index: index)
    switch words[0] {
    case "sample":
        let layout = AIDuckClipLayout.of(clip)
        return "\(layout.count) \(layout.sample(index))"
    case "loop":
        return written(AIDuckPlanner.loop(clip))
    case "exit":
        return written(AIDuckPlanner.exit(position, rate: rate))
    default:
        let value = AIDuckPlanner.program(from: words[1] == "1" ? position : nil, style: style, pose: pose)
        return written(value.runs) + written(value.loop)
    }
}

func bench(_ kind: String, _ rounds: Int) {
    var total = 0
    let start = DispatchTime.now().uptimeNanoseconds
    for round in 0 ..< rounds {
        let position = AIDuckPosition(clip: clips[(round % 3) * 4], index: round % 620)
        if kind == "sample" {
            total += AIDuckClipLayout.of(position.clip).sample(position.index)
        } else {
            let value = AIDuckPlanner.program(from: position, style: styles[round / 7 % 3], pose: poses[round % 4])
            for run in value.runs { total += run.range.count }
            for run in value.loop { total += run.range.count }
        }
    }
    let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    print(String(format: "%.3f", ms) + " \(total)")
}

let args = Array(CommandLine.arguments.dropFirst())
if args.count == 2 {
    bench(args[0], Int(args[1])!)
} else {
    while let line = readLine() { print(answer(line)) }
}
"""


def build(folder, overflow_checks):
    model = folder / "AIDuckModel.swift"
    model.write_text(SOURCE.read_text(encoding="utf-8").replace("import PlatformServices\n", ""), encoding="utf-8")
    main = folder / "main.swift"
    main.write_text(SWIFT_DRIVER, encoding="utf-8")
    swift = folder / "planner_swift"
    subprocess.run(["swiftc", "-O", "-wmo", "-package-name", "AssistantMotion", main, model, "-o", swift], check=True, cwd=folder)
    target = folder / ("target_checked" if overflow_checks else "target_release")
    env = os.environ.copy()
    if overflow_checks:
        env["RUSTFLAGS"] = (env.get("RUSTFLAGS", "") + " -C overflow-checks=on").strip()
    subprocess.run(
        ["cargo", "build", "--release", "--locked", "--example", "planner", "--manifest-path", ROOT / "rust/Cargo.toml",
         "-p", "telegram-assistant-motion", "--target-dir", target],
        check=True, cwd=folder, env=env,
    )
    return swift, target / "release/examples/planner"


def case(kind, has=1, clip=0, index=0, rate=0x3FF8_0000_0000_0000, style=0, pose=0):
    return f"{kind} {has} {clip} {index} {rate:016x} {style} {pose}"


def every_case():
    for clip in range(9):
        yield case("loop", clip=clip)
        for index in range(-3, 640):
            yield case("sample", clip=clip, index=index)
            yield case("exit", clip=clip, index=index)
            for style in range(3):
                for pose in range(4):
                    yield case("program", clip=clip, index=index, style=style, pose=pose)
    for style in range(3):
        for pose in range(4):
            yield case("program", has=0, style=style, pose=pose)


def random_cases(seed, count):
    rng = random.Random(seed)
    edges = [-(1 << 63), -1, 0, 1, 60, 61, 180, 181, 240, 241, 298, 299, 1 << 31, (1 << 63) - 1]
    for _ in range(count):
        index = rng.choice(edges) if rng.random() < 0.1 else rng.randint(-20, 660)
        yield case(rng.choice(["sample", "exit", "program", "program"]), has=rng.randrange(2), clip=rng.randrange(9),
                   index=index, rate=rng.getrandbits(64) & 0xFFEF_FFFF_FFFF_FFFF, style=rng.randrange(3), pose=rng.randrange(4))


def answers(binary, cases):
    text = "".join(line + "\n" for line in cases)
    return subprocess.run([binary], input=text, capture_output=True, text=True, check=True).stdout.splitlines()


def compare(folder, seeds, count, record):
    swift, rust = build(folder, True)
    groups = [("every clip, index -3 to 639, style and pose", list(every_case()))]
    groups += [(f"seed {seed}", list(random_cases(seed, count))) for seed in seeds]
    for name, cases in groups:
        left, right = answers(swift, cases), answers(rust, cases)
        differences = sum(a != b for a, b in zip(left, right)) + abs(len(left) - len(right))
        print(f"{name}: {len(cases)} cases, {len(left)} Swift answers, {differences} differences")
        if differences or len(left) != len(cases):
            raise SystemExit(1)
    if record:
        ties = [case("exit", clip=1, index=index) for index in (155, 325)]
        cases = ties + list(every_case())[::271] + list(random_cases(seeds[0], 60))
        rows = [f"{line}|{answer}" for line, answer in zip(cases, answers(swift, cases))]
        record.write_text("".join(row + "\n" for row in rows), encoding="utf-8")
        print(f"recorded {len(rows)} Swift answers")


def bench(folder, repeats):
    swift, rust = build(folder, False)
    for kind in ["program", "sample"]:
        for rounds in [1_000, 100_000, 1_000_000]:
            times = {swift: [], rust: []}
            sums = set()
            for turn in range(repeats):
                for binary in [swift, rust] if turn % 2 == 0 else [rust, swift]:
                    ms, total = subprocess.run([binary, kind, str(rounds)], capture_output=True, text=True, check=True).stdout.split()
                    times[binary].append(float(ms))
                    sums.add(total)
            if len(sums) != 1:
                raise SystemExit(f"{kind} {rounds}: sums differ {sums}")
            print(f"{kind} {rounds} calls: Swift {statistics.median(times[swift]):.3f} ms, Rust {statistics.median(times[rust]):.3f} ms (median of {repeats})")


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
