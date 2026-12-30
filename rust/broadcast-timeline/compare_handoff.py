from pathlib import Path
from tempfile import TemporaryDirectory
import argparse
import os
import random
import subprocess

HERE = Path(__file__).resolve().parent
REFERENCE = "8e3719254821eb2414e453115af31a293d7729eb"
NAMES = ("BroadcastHandoffCoordinator.swift", "BroadcastLevels.swift", "BroadcastTypes.swift")
EXE = ".exe" if os.name == "nt" else ""
STAND_INS = """public protocol BroadcastCancellable: AnyObject { func cancel() }
public struct HLSLevel { init(key: Int, width: Int, height: Int, bandwidth: Int) {} }
public enum HLSLevels { static func sorted(_ levels: [HLSLevel]) -> [HLSLevel] { levels } }
"""
DRIVER = """import Foundation

final class Timer: BroadcastCancellable {
    var cancelled = false
    func cancel() { cancelled = true }
}

var tick: (() -> Void)?
var changes = ""

func state(_ state: BroadcastHandoffCoordinator.NetworkState) -> String {
    let mode: Int
    switch state.mode {
    case .none: mode = 0
    case .rtc: mode = 1
    case .broadcast: mode = 2
    }
    return "s\\(state.isConnected ? 1 : 0)\\(state.isTransitioningFromBroadcastToRtc ? 1 : 0)\\(mode)"
}

func make() -> BroadcastHandoffCoordinator {
    tick = nil
    let made = BroadcastHandoffCoordinator(schedule: { _, block in
        tick = block
        return Timer()
    })
    made.broadcastPlayingUpdated = { changes += "p\\($0 ? 1 : 0)" }
    made.networkStateUpdated = { changes += state($0) }
    return made
}

var handoff = make()
var levels = BroadcastLevelBitrates()
let qualities = BroadcastQuality.allCases
let text = try String(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]), encoding: .utf8)
var output = ""
for line in text.split(separator: "\\n") {
    let words = line.split(separator: " ")
    let a = Int(words[1])!, b = Int64(words[2])!
    changes = ""
    switch words[0] {
    case "new": (handoff, levels) = (make(), BroadcastLevelBitrates())
    case "mode": handoff.setMode([.none, .rtc, .broadcast][a], keepBroadcastIfWasEnabled: b != 0)
    case "rtc": handoff.setRtcConnected(a != 0)
    case "tick":
        let block = tick
        block?()
    case "stop": handoff.stop()
    default:
        let key: BroadcastBitrateKey = a == 0 ? .audio : a <= 3 ? .video(qualities[a - 1]) : .unified(qualities[a - 4])
        levels.observe(key, bytes: b)
        let all = [levels.bitsPerSecond(key)] + levels.bitsPerSecond(video: true) + levels.bitsPerSecond(video: false)
        for bits in all { changes += String(bits.bitPattern, radix: 16) + " " }
    }
    output += "\\(changes) \\(handoff.isBroadcastPlaying ? 1 : 0) \\(state(handoff.networkState))\\n"
}
print(output, terminator: "")
"""


def cases(count, seed):
    source = random.Random(seed)
    yield "new 0 0"
    for _ in range(count - 1):
        operation = source.choices(("new", "mode", "rtc", "tick", "stop", "observe"), (2, 30, 20, 20, 1, 27))[0]
        a, b = 0, 0
        if operation == "mode":
            a, b = source.randrange(3), source.randrange(2)
        elif operation == "rtc":
            a = source.randrange(2)
        elif operation == "observe":
            a = source.randrange(7)
            b = source.choice((0, 1, source.randrange(100), source.randrange(2_000_000), source.randrange(10**12)))
        yield f"{operation} {a} {b}"


def main():
    parser = argparse.ArgumentParser(description="The handoff and the bitrates of the old Swift files and of the crate")
    parser.add_argument("--count", type=int, default=1_000_000)
    parser.add_argument("--seed", type=int, default=7)
    args = parser.parse_args()
    with TemporaryDirectory() as scratch:
        directory = Path(scratch).resolve()
        subprocess.run(["cargo", "build", "--release", "--locked", "--target-dir", directory / "target",
                        "-p", "telegram-broadcast-timeline", "--example", "handoff"], cwd=HERE, check=True)
        rust = directory / "target" / "release" / "examples" / ("handoff" + EXE)
        files = [directory / name for name in NAMES]
        for name, copy in zip(NAMES, files):
            path = f"{REFERENCE}:packages/BroadcastPlayback/Sources/{name}"
            text = subprocess.run(["git", "show", path], cwd=HERE, capture_output=True, check=True).stdout.decode()
            copy.write_text(text.replace("import HLSPlayback\n", ""), encoding="utf-8")
        (directory / "StandIns.swift").write_text(STAND_INS, encoding="utf-8")
        (directory / "main.swift").write_text(DRIVER, encoding="utf-8")
        swift = directory / ("reference" + EXE)
        subprocess.run(["swiftc", "-O", "-wmo", "main.swift", "StandIns.swift", *files, "-o", swift],
                       cwd=directory, check=True)
        path = directory / "cases"
        path.write_text("\n".join(cases(args.count, args.seed)) + "\n", encoding="utf-8")
        a, b = (subprocess.run([program, path], capture_output=True, check=True, text=True).stdout.splitlines()
                for program in (swift, rust))
        if a != b:
            index = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
            raise SystemExit(f"different at step {index} of {len(a)} and {len(b)}: {a[index:index + 1]} {b[index:index + 1]}")
        changed = sum(1 for line in a if line.startswith(("p", "s")))
        print(f"seed {args.seed}: {len(a):,} steps, {changed:,} with a callback, all the same")


if __name__ == "__main__":
    main()
