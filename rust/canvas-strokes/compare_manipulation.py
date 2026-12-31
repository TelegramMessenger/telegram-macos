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
SOURCES = HERE.parents[1] / "packages" / "ImageCanvasUI" / "Sources" / "CanvasMetrics"
EXE = ".exe" if os.name == "nt" else ""
OPERATIONS = ("apply", "edge handles", "resize handles", "tail handle", "outline", "minimum side", "moved",
              "turned", "resized", "magnified", "tail")
DRIVER = """import Foundation

func answer(_ c: [Double]) -> [Double] {
    let placement = CanvasPlacement(origin: CGPoint(x: c[1], y: c[2]), viewScale: c[3], position: CGPoint(x: c[4], y: c[5]), rotation: c[6], scale: c[7])
    let size = CGSize(width: c[8], height: c[9])
    var out: [Double] = []
    func put(_ point: CGPoint) { out += [Double(point.x), Double(point.y)] }
    func put(_ size: CGSize) { out += [Double(size.width), Double(size.height)] }
    switch Int(c[0]) {
    case 0: put(placement.apply(CGPoint(x: c[8], y: c[9])))
    case 1: placement.edgeHandles(size, inset: c[10]).forEach { put($0) }
    case 2: placement.resizeHandles(size).forEach { put($0.point) }
    case 3: put(placement.tailHandle(size, tail: CGPoint(x: c[10], y: c[11]), mirrored: c[12] != 0))
    case 4: put(placement.outline(size, inset: c[10]))
    case 5: out.append(Double(CanvasManipulation.minimumSide(CGSize(width: c[1], height: c[2]))))
    case 6:
        let viewport = CanvasViewport(size: CGSize(width: c[7], height: 0), imageSize: CGSize(width: c[5], height: c[6]), scale: c[8])
        let found = CanvasManipulation.moved(CGPoint(x: c[1], y: c[2]), by: CGPoint(x: c[3], y: c[4]), in: viewport)
        put(found.position)
        out += [found.snapsX ? 1 : 0, found.snapsY ? 1 : 0]
    case 7:
        let found = CanvasManipulation.turned(scale: c[1], rotation: c[2], around: CGPoint(x: c[3], y: c[4]), from: CGPoint(x: c[5], y: c[6]), to: CGPoint(x: c[7], y: c[8]))
        out += [Double(found.scale), Double(found.rotation), found.snaps ? 1 : 0]
    case 8:
        let found = CanvasManipulation.resized(CGSize(width: c[1], height: c[2]), dx: Int(c[3]), dy: Int(c[4]), by: CGPoint(x: c[5], y: c[6]), scale: c[7], rotation: c[8], minimum: c[9], keepsAspect: c[10] != 0)
        put(found.size)
        put(found.shift)
    case 9: put(CanvasManipulation.magnified(CGSize(width: c[1], height: c[2]), by: c[3], minimum: c[4]))
    default: put(CanvasManipulation.tail(at: CGPoint(x: c[1], y: c[2]), of: CGSize(width: c[3], height: c[4])))
    }
    out += Array(repeating: 0, count: 17 - out.count)
    return out.map { $0.isNaN ? .nan : $0 }
}

let arguments = CommandLine.arguments
let data = try Data(contentsOf: URL(fileURLWithPath: arguments[2]))
let numbers = data.withUnsafeBytes { Array($0.bindMemory(to: Double.self)) }
let cases = stride(from: 0, to: numbers.count, by: 13).map { Array(numbers[$0 ..< $0 + 13]) }
if arguments[1] == "time" {
    var sum = 0.0
    let start = DispatchTime.now().uptimeNanoseconds
    for _ in 0 ..< 200 { for value in cases { sum += answer(value)[0] } }
    let spent = Double(DispatchTime.now().uptimeNanoseconds - start)
    precondition(sum != 0.5)
    print(spent / Double(200 * cases.count))
} else {
    let words = cases.flatMap(answer)
    words.withUnsafeBytes { FileHandle.standardOutput.write(Data($0)) }
}
"""
VIEWPORT = """import Foundation

public struct CanvasViewport {
    public var size: CGSize
    public let imageSize: CGSize
    public var scale: CGFloat
}
"""


def cases(count):
    source = random.Random(7)
    odd = (0.0, -0.0, 1.0, -1.0, 0.5, 0.001, 0.05, 1e-9, 1e9, math.pi / 4, -math.pi / 8, math.inf, -math.inf, math.nan)

    def number():
        kind = source.randrange(10)
        if kind == 0:
            return source.choice(odd)
        if kind < 4:
            return float(source.randint(-4, 4))
        if kind < 7:
            return source.uniform(-7, 7)
        return source.uniform(-4000, 4000)

    for index in range(count):
        operation = index % len(OPERATIONS)
        values = [float(operation)] + [number() for _ in range(12)]
        if operation == 8:
            values[3], values[4] = float(source.randint(-1, 1)), float(source.randint(-1, 1))
        yield values


def pack(rows):
    return b"".join(struct.pack("<13d", *row) for row in rows)


def output(program, path):
    return subprocess.run([program, "answers", path], capture_output=True, check=True).stdout


def main():
    parser = argparse.ArgumentParser(description="The canvas manipulation of the Swift files and of the crate")
    parser.add_argument("--time", action="store_true", help="nine runs in turns")
    args = parser.parse_args()
    with TemporaryDirectory() as scratch:
        directory = Path(scratch).resolve()
        subprocess.run(["cargo", "build", "--release", "--locked", "--target-dir", directory / "target",
                        "-p", "telegram-canvas-strokes", "--example", "manipulation"], cwd=HERE, check=True)
        rust = directory / "target" / "release" / "examples" / ("manipulation" + EXE)
        (directory / "main.swift").write_text(DRIVER, encoding="utf-8")
        (directory / "Viewport.swift").write_text(VIEWPORT, encoding="utf-8")
        swift = directory / ("reference" + EXE)
        subprocess.run(["swiftc", "-O", "-wmo", "main.swift", "Viewport.swift", SOURCES / "CanvasManipulation.swift",
                        "-o", swift], cwd=directory, check=True)
        if args.time:
            print("| Operation | Swift | Rust |")
            print("|---|---:|---:|")
            for operation, name in enumerate(OPERATIONS):
                path = directory / "timed"
                path.write_bytes(pack(row for row in cases(11000) if row[0] == operation))
                results = {swift: [], rust: []}
                for turn in range(9):
                    for program in (swift, rust) if turn % 2 else (rust, swift):
                        line = subprocess.run([program, "time", path], capture_output=True, check=True, text=True)
                        results[program].append(float(line.stdout))
                print(f"| {name} | {median(results[swift]):,.0f} ns | {median(results[rust]):,.0f} ns |")
            return
        rows = list(cases(1_100_000))
        path = directory / "cases"
        path.write_bytes(pack(rows))
        a, b = output(swift, path), output(rust, path)
        size = len(rows) * 136
        if not rows or len(a) != size or len(b) != size:
            raise SystemExit(f"expected {size} bytes of replies each, got Swift {len(a)} and Rust {len(b)}")
        if a != b:
            place = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
            raise SystemExit(f"different at byte {place} of {len(a)} and {len(b)}: {rows[min(place // 136, len(rows) - 1)]}")
        print(f"{len(rows):,} cases, {len(a) // 8:,} values, all the same")


if __name__ == "__main__":
    main()
