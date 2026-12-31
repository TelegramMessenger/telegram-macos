#!/usr/bin/env python3
"""Runs the Swift of the app beside the crate on the same made-up cases and compares the answers bit for bit.

compare.py [CASES] [--record N]
"""
import random
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

CRATE = Path(__file__).resolve().parent
SOURCE = CRATE.parent.parent / "packages/PlatformServices/Sources/PlatformServices/DesktopMapCamera.swift"

DRIVER = r'''
public struct PlatformCoordinate: Equatable {
    public let latitude, longitude: Double
    public init?(latitude: Double, longitude: Double) {
        guard (-90.0 ... 90.0).contains(latitude), (-180.0 ... 180.0).contains(longitude) else { return nil }
        (self.latitude, self.longitude) = (latitude, longitude)
    }
}
public struct DesktopMapTile: Hashable { public let zoom, x, y: Int }
var words: [Substring] = []
var at = 0
func float() -> Double { defer { at += 1 }; return Double(bitPattern: UInt64(words[at], radix: 16)!) }
func bits(_ values: [Double]) -> String { values.map { $0.isNaN ? "nan" : String($0.bitPattern, radix: 16) }.joined(separator: ",") }
func camera(_ c: DesktopMapCamera) -> String { bits([c.x, c.y, c.zoom]) }
func place(_ c: PlatformCoordinate?) -> String { c.map { bits([$0.latitude, $0.longitude]) } ?? "-" }
func answer() -> String {
    let x = float(), y = float(), zoom = float(), width = float(), height = float()
    let start = DesktopMapCamera(x: x, y: y, zoom: zoom), size = CGSize(width: width, height: height)
    let px = float(), py = float(), change = float(), progress = float(), tx = float(), ty = float(), tz = float()
    let point = CGPoint(x: px, y: py)
    let latitude = float(), longitude = float(), span = float()
    var out = [place(start.center), place(start.coordinate(at: point, in: size))]
    if let coordinate = PlatformCoordinate(latitude: latitude, longitude: longitude) {
        let shown = start.point(of: coordinate, in: size)
        out.append(bits([Double(shown.x), Double(shown.y)]))
        out.append(camera(DesktopMapCamera(coordinate, span: span, in: size)))
    }
    out.append(camera(start.moved(by: point, in: size)))
    out.append(camera(start.zoomed(by: change, around: point, in: size)))
    let kept = start.kept(in: size)
    out.append(camera(kept))
    out.append(camera(start.between(DesktopMapCamera(x: tx, y: ty, zoom: tz), progress)))
    if width > 0 && height > 0 && kept.x.isFinite {
        for found in kept.tiles(in: size) {
            let frame = bits([Double(found.frame.origin.x), Double(found.frame.origin.y), Double(found.frame.size.width), Double(found.frame.size.height)])
            out.append("\(found.tile.zoom),\(found.tile.x),\(found.tile.y),\(frame)")
        }
    }
    return out.joined(separator: " ")
}
while let line = readLine() {
    words = line.split(separator: " ")
    at = 0
    print(answer())
}
'''


def raw(value):
    return format(struct.unpack("<Q", struct.pack("<d", value))[0], "x")


def number(r, usual, odd=0.02):
    if r.random() < odd:
        return raw(r.choice([0.0, -0.0, 1.0, -1.0, float("inf"), float("-inf"), float("nan"), 1e-300, 1e300]))
    return raw(usual)


def case(r):
    place = lambda: r.choice([r.random(), r.uniform(-2, 3), 0.0, 1.0, 0.5])
    zoom = lambda: r.choice([r.uniform(-2, 22), float(r.randrange(0, 20)), r.randrange(0, 40) / 2])
    # The view's size is one a window can have: positive and finite, or nothing.
    side = lambda: raw(r.choice([0.0, 1.0, 256.0, 390.0, 800.0, 1920.0, r.uniform(1, 2600), r.uniform(1, 900)]))
    words = [number(r, place()), number(r, place()), number(r, zoom()), side(), side()]
    words += [number(r, r.uniform(-500, 2500)), number(r, r.uniform(-500, 2500)), number(r, r.uniform(-4, 4)), number(r, r.random())]
    words += [number(r, place()), number(r, place()), number(r, zoom())]
    words += [number(r, r.choice([r.uniform(-90, 90), r.uniform(-86, 86), 85.05112878, 0.0, r.uniform(-1e-9, 1e-9)])),
              number(r, r.uniform(-180, 180)), number(r, r.choice([0.0, 0.01, 1.0, r.uniform(0, 400), r.uniform(0, 1e-6)]))]
    return " ".join(words)


def swift_program(folder):
    main = Path(folder) / "main.swift"
    main.write_text("import Foundation\n" + DRIVER)
    program = Path(folder) / "swift-map"
    subprocess.run(["swiftc", "-O", "-package-name", "p", str(SOURCE), str(main), "-o", str(program)], check=True)
    return program


def answers(program, cases):
    result = subprocess.run([str(program)], input="\n".join(cases) + "\n", capture_output=True, text=True, check=True)
    return result.stdout.split("\n")[:-1]


def main():
    arguments = sys.argv[1:]
    record = 0
    if "--record" in arguments:
        place = arguments.index("--record")
        record = int(arguments[place + 1])
        del arguments[place : place + 2]
    count = int(arguments[0]) if arguments else 60000
    if count <= 0:
        print("the count of cases must be positive")
        return 1
    subprocess.run(["cargo", "build", "-q", "--release", "-p", "telegram-map-camera", "--example", "compare"], cwd=CRATE.parent, check=True)
    metadata = subprocess.run(["cargo", "metadata", "--no-deps", "--format-version", "1"], cwd=CRATE.parent, capture_output=True, text=True, check=True)
    import json
    rust = Path(json.loads(metadata.stdout)["target_directory"]) / "release/examples/compare"
    r = random.Random(4493)
    cases = [case(r) for _ in range(count)]
    with tempfile.TemporaryDirectory() as folder:
        theirs = answers(swift_program(folder), cases)
    ours = answers(rust, cases)
    if len(theirs) != count or len(ours) != count:
        print(f"answers missing: Swift {len(theirs)}, Rust {len(ours)}, cases {count}")
        return 1
    different = [i for i in range(count) if theirs[i] != ours[i]]
    for i in different[:3]:
        print(f"case {cases[i]}\n swift {theirs[i]}\n rust  {ours[i]}")
    print(f"compared {count} cases, {len(different)} differences")
    if record and not different:
        lines = [f"{c} => {a}" for c, a in zip(cases, ours) if a and len(c) + len(a) < 1500][:record]
        (CRATE / "tests/swift.txt").write_text("\n".join(lines) + "\n")
    return 1 if different else 0


if __name__ == "__main__":
    raise SystemExit(main())
