from pathlib import Path
from tempfile import TemporaryDirectory
import argparse
import math
import os
import random
import struct
import subprocess

HERE = Path(__file__).resolve().parent
PACKAGES = HERE.parents[1] / "packages"
MOTION = PACKAGES / "AIAssistantUI" / "Sources" / "AssistantMotion"
GEOMETRY = PACKAGES / "PlatformServices" / "Sources" / "PlatformServices" / "PlatformGeometry.swift"
SOURCES = [MOTION / name for name in ("AIFloatingClickPolicy.swift", "AIDuckBubblePace.swift",
                                      "AIFloatingViewport.swift")] + [GEOMETRY]
EXE = ".exe" if os.name == "nt" else ""
DRIVER = """import Foundation

var pacer = AIDuckBubblePacer()

func code(_ pace: AIDuckBubblePace?) -> Double {
    switch pace {
    case .full?: return 0
    case .calm?: return 1
    case .paused?: return 2
    case nil: return -1
    }
}

func answer(_ c: [Double]) -> [Double] {
    var out: [Double] = []
    func point(_ i: Int) -> CGPoint { CGPoint(x: c[i], y: c[i + 1]) }
    func rect(_ i: Int) -> CGRect { NSMakeRect(c[i], c[i + 1], c[i + 2], c[i + 3]) }
    func put(_ r: CGRect) { out += [Double(r.origin.x), Double(r.origin.y), Double(r.size.width), Double(r.size.height)] }
    switch Int(c[0]) {
    case 0:
        let found = AIFloatingClickPolicy.screenPoint(quartz: point(1), primaryHeight: c[3])
        out = [Double(found.x), Double(found.y)]
    case 1:
        if let found = AIFloatingClickPolicy.movedLocation(stored: point(1), screen: point(3), frame: rect(5)) {
            out = [1, Double(found.x), Double(found.y)]
        }
    case 2:
        let flags = Int(c[23])
        let context = AIFloatingClickPolicy.Context(
            source: [.mainWindow, .otherApp, .overlay][Int(c[1])], point: point(2), panel: c[4] != 0 ? rect(5) : nil,
            shields: Array([rect(9), rect(13)].prefix(Int(c[17]))), popups: Array([rect(18)].prefix(Int(c[22]))),
            hitsPanel: flags & 1 != 0, opening: flags & 2 != 0, modal: flags & 4 != 0)
        switch AIFloatingClickPolicy.decide(context) {
        case .pass: out = [0]
        case .keep(let redispatch): out = [1, redispatch ? 1 : 0]
        case .dismissPopups: out = [2]
        case .close(let swallow): out = [3, swallow ? 1 : 0]
        }
    case 3:
        let rate = Int(c[1])
        out = [code(AIDuckBubblePace.select(calm: c[2] != 0, active: c[3] != 0)),
               Double(AIDuckBubblePace.displayRate(c[4] != 0 ? rate : nil))]
        for pace in [AIDuckBubblePace.full, .calm, .paused] { out.append(AIDuckBubblePace.interval(pace, displayRate: rate) ?? -1) }
    case 4:
        let changed = pacer.update(calm: c[1] != 0, active: c[2] != 0, now: c[3])
        out = [code(changed), code(pacer.pace)]
    case 5:
        let changed = pacer.wake()
        out = [changed ? 1 : 0, code(pacer.pace)]
    case 6:
        let state = AIFloatingViewport.State(space: rect(1), bubbleCenter: point(5), soap: c[7] != 0,
                                             panel: c[8] != 0 ? rect(9) : nil, animating: c[13] != 0)
        put(AIFloatingViewport.rect(state))
    default:
        put(AIFloatingViewport.screenFrame(rect(1), space: rect(5), flipped: c[9] != 0))
    }
    out += Array(repeating: 0, count: 8 - out.count)
    return out.map { $0.isNaN ? .nan : $0 }
}

let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
let numbers = data.withUnsafeBytes { Array($0.bindMemory(to: Double.self)) }
let words = stride(from: 0, to: numbers.count, by: 24).flatMap { answer(Array(numbers[$0 ..< $0 + 24])) }
words.withUnsafeBytes { FileHandle.standardOutput.write(Data($0)) }
"""


def cases(count, seed):
    source = random.Random(seed)
    odd = (-0.0, 0.5, -0.5, 1.0000000001, 1e-9, 1e9, 1e308, math.inf, -math.inf, math.nan)

    def number():
        kind = source.randrange(20)
        if kind == 0:
            return source.choice(odd)
        if kind < 12:
            return float(source.randint(-5, 5))
        if kind < 16:
            return source.randint(-500, 500) / 4
        return source.uniform(-2000, 2000)

    def side():
        return abs(number()) * 40 if source.randrange(4) else number()

    def rect():
        return [number() * 10, number() * 10, side(), side()]

    def flag():
        return float(source.randrange(2))

    now = 0.0
    for index in range(count):
        operation = source.choice((0, 1, 2, 2, 3, 4, 4, 4, 5, 6, 6, 7))
        values = [float(operation)]
        if operation in (0, 1):
            values += [number() for _ in range(4)] + rect()
        elif operation == 2:
            panel = rect()
            edge = source.choice((-3.0, -2.0, -1.0, 0.0, 1.0, 2.0, 3.0))
            near = [panel[0] + source.choice((0.0, panel[2])) + edge, panel[1] + source.choice((0.0, panel[3])) + edge]
            point = near if source.randrange(2) else [number() * 10, number() * 10]
            values += [float(source.randrange(3)), *point, flag(), *panel, *rect(), *rect(), float(source.randrange(3)),
                       *rect(), float(source.randrange(2)), float(source.randrange(8))]
        elif operation == 3:
            values += [float(source.choice((source.randint(-10, 400), 40, 41, 80, 81, 119, 120, 121, 10**15))),
                       flag(), flag(), flag()]
        elif operation == 4:
            now += source.choice((0.0, 0.1, 0.29999999999999999, 0.3, 0.31, 1.0))
            values += [float(source.randrange(4) > 0), flag(), now if source.randrange(50) else math.nan]
        elif operation == 6:
            space = rect()
            center = [space[0] + number() * 30, space[1] + number() * 30]
            values += [*space, *center, flag(), flag(), *rect(), float(source.randrange(5) == 0)]
        elif operation == 7:
            values += rect() + rect() + [flag()]
        if operation == 6:
            values = [value if abs(value) < 1e12 else 1e9 for value in values]
        yield values + [0.0] * (24 - len(values))


def main():
    parser = argparse.ArgumentParser(description="The floating assistant's rules of the Swift files and of the crate")
    parser.add_argument("--count", type=int, default=1_000_000)
    parser.add_argument("--seed", type=int, default=7)
    args = parser.parse_args()
    if args.count <= 0:
        parser.error("--count must be positive")
    with TemporaryDirectory() as scratch:
        directory = Path(scratch).resolve()
        subprocess.run(["cargo", "build", "--release", "--locked", "--target-dir", directory / "target",
                        "-p", "telegram-assistant-motion", "--example", "policy"], cwd=HERE, check=True)
        rust = directory / "target" / "release" / "examples" / ("policy" + EXE)
        files = []
        for source in SOURCES:
            copy = directory / source.name
            copy.write_text(source.read_text(encoding="utf-8").replace("import PlatformServices\n", ""), encoding="utf-8")
            files.append(copy)
        (directory / "main.swift").write_text(DRIVER, encoding="utf-8")
        swift = directory / ("reference" + EXE)
        subprocess.run(["swiftc", "-O", "-wmo", "-package-name", "reference", "main.swift", *files, "-o", swift],
                       cwd=directory, check=True)
        path = directory / "cases"
        path.write_bytes(b"".join(struct.pack("<24d", *row) for row in cases(args.count, args.seed)))
        a, b = (subprocess.run([program, path], capture_output=True, check=True).stdout for program in (swift, rust))
        size = path.stat().st_size // 3  # 24 doubles in, 8 doubles out for every case
        if len(a) != size or len(b) != size:
            raise SystemExit(f"expected {size} bytes of replies each, got Swift {len(a)} and Rust {len(b)}")
        if a != b:
            place = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
            index = place // 64
            row = next(row for i, row in enumerate(cases(args.count, args.seed)) if i == index)
            raise SystemExit(f"different at case {index}, value {place % 64 // 8}: {row}")
        print(f"seed {args.seed}: {args.count:,} cases, {len(a) // 8:,} values, all the same")


if __name__ == "__main__":
    main()
