import argparse
import math
import random
import struct
import subprocess
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
SOURCE = HERE.parents[1] / "packages/ImageCanvasUI/Sources/CanvasMetrics/CanvasGeometry.swift"
ODD = [0.0, -0.0, 1.0, -1.0, 0.001, 0.0009999, 90.0, 180.0, 1e-300, 1e300, math.inf, -math.inf, math.nan]

DRIVER = r'''import Foundation

@inline(never) func keep<T>(_ value: T) { _fixLifetime(value) }

func line(_ count: Int) -> [(x: Double, y: Double)] {
    (0 ..< count).map { i in
        let t = Double(i)
        return (x: 20.0 + 4.0 * t, y: 300.0 + 16.0 * sin(t * 0.7))
    }
}

func time(_ name: String, _ run: () -> Void) {
    var times: [Double] = []
    for _ in 0 ..< 15 {
        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0 ..< 200 { run() }
        times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 200.0 / 1000.0)
    }
    times.sort()
    print("\(name)\t\(String(format: "%.3f", times[7]))")
}

let arguments = CommandLine.arguments
if arguments[1] == "bench" {
    let angle = Double(arguments.count) * 15.0
    for count in [8, 100, 4096] {
        let points = line(count)
        time("dense \(count)") { keep(CanvasVectorGeometry.densePoints(points)) }
        time("transform \(count)") {
            let t = CanvasTransform(width: 4032, height: 3024, angle: angle, flipped: true)
            for p in points { keep(t.apply(x: p.x, y: p.y)) }
        }
    }
    time("mid") { keep(CanvasVectorGeometry.midPoint(start: (10, angle - 10), end: (400, 90), mid: (0.5, 0.25))) }
} else {
    var out = ""
    for line in try String(contentsOfFile: arguments[1], encoding: .utf8).split(separator: "\n") {
        var words = line.split(separator: " ")
        let op = words.removeFirst()
        let n = words.map { Double(bitPattern: UInt64($0, radix: 16)!) }
        func point(_ i: Int) -> (x: Double, y: Double) { (n[i], n[i + 1]) }
        let result: [Double]
        switch op {
        case "transform":
            let t = CanvasTransform(width: n[0], height: n[1], angle: n[2], flipped: n[3] != 0)
            let p = t.apply(x: n[4], y: n[5])
            result = [t.width, t.height, t.radians, p.x, p.y]
        case "mid":
            let p = CanvasVectorGeometry.midPoint(start: point(0), end: point(2), mid: point(4))
            result = [p.x, p.y]
        case "normalized":
            let p = CanvasVectorGeometry.normalizedMid(start: point(0), end: point(2), midPoint: point(4))
            result = [p.x, p.y]
        default:
            let points = stride(from: 0, to: n.count, by: 2).map { point($0) }
            result = CanvasVectorGeometry.densePoints(points).flatMap { [$0.x, $0.y] }
        }
        out += result.map { $0.isNaN ? "nan" : String($0.bitPattern, radix: 16) }.joined(separator: " ") + "\n"
    }
    print(out, terminator: "")
}
'''


def word(value):
    return format(struct.unpack("<Q", struct.pack("<d", value))[0], "x")


def number(pen, odd):
    kind = pen.randrange(8)
    if kind == 0 and odd:
        return pen.choice(ODD)
    if kind <= 1:
        return float(pen.randrange(-4, 5))
    if kind == 2:
        return pen.uniform(-1e9, 1e9)
    return pen.uniform(-4000, 4000)


def cases(count, seed):
    pen = random.Random(seed)
    for index in range(count):
        op = ("transform", "mid", "normalized", "dense")[index % 4]
        if op == "dense":
            size = pen.choice([0, 1, 2, 3, 4, 8, pen.randrange(3, 60)])
            scale = pen.choice([0.01, 1.0, 100.0, 1e6])
            values = [number(pen, False) * scale for _ in range(size * 2)]
        else:
            values = [number(pen, True) for _ in range(6)]
            if op == "transform":
                values[3] = float(pen.randrange(2))
            if op == "normalized" and pen.randrange(10) == 0:
                values[2:4] = values[0:2]
        yield " ".join([op] + [word(value) for value in values])


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--rust", type=Path, required=True)
    parser.add_argument("--count", type=int, default=200_000)
    parser.add_argument("--seed", type=int, default=4493)
    parser.add_argument("--bench", action="store_true")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as temp:
        swift = Path(temp) / "swift"
        main_file = Path(temp) / "main.swift"
        main_file.write_text(DRIVER)
        source = SOURCE.read_text(encoding="utf-8")
        start = source.index("public struct CanvasTransform")
        dense = source.index("public static func densePoints(", start)
        end = source.index("\n    }\n", dense) + len("\n    }\n")
        geometry = Path(temp) / SOURCE.name
        geometry.write_text("import Foundation\n" + source[start:end] + "}\n", encoding="utf-8")
        subprocess.run(["swiftc", "-O", str(geometry), str(main_file), "-o", str(swift)], check=True)
        if args.bench:
            for name, program in (("Swift", swift), ("Rust", args.rust)):
                print(name, "microseconds")
                print(subprocess.check_output([program, "bench"], text=True), end="")
        inputs = Path(temp) / "inputs"
        inputs.write_text("".join(line + "\n" for line in cases(args.count, args.seed)))
        expected = subprocess.check_output([swift, inputs], text=True).splitlines()
        actual = subprocess.check_output([args.rust, inputs], text=True).splitlines()
        differ = sum(a != b for a, b in zip(expected, actual)) + abs(len(expected) - len(actual))
        print(f"seed {args.seed}: {len(expected)} cases, {differ} differ")
        if differ or len(expected) != args.count:
            raise SystemExit(1)


if __name__ == "__main__":
    main()
