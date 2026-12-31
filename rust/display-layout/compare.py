#!/usr/bin/env python3
"""Runs the Swift layout of loom beside the crate on the same monitors and compares every bit."""
import argparse
import random
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
REFERENCE = "77624f6cfd96e4339bb328ab43dcdcb565fb7b64:packages/PlatformServices/Sources/"

DRIVER = r'''
import Foundation

func frame(_ value: CGRect) -> String {
    [value.origin.x, value.origin.y, value.size.width, value.size.height].map { String(Double($0).bitPattern, radix: 16) }.joined(separator: " ")
}

while let line = readLine() {
    var words = line.split(separator: " ").map(String.init)[...]
    func word() -> String { words.removeFirst() }
    func number() -> Int { Int(word())! }
    func bits() -> Double { Double(bitPattern: UInt64(word(), radix: 16)!) }
    func rect() -> WindowsRect { let l = number(), t = number(), r = number(), b = number(); return WindowsRect(left: l, top: t, right: r, bottom: b) }
    var monitors: [WindowsMonitor] = []
    for _ in 0 ..< number() {
        let identifier = word(), bounds = rect()
        let work: WindowsRect? = word() == "1" ? rect() : nil
        let scale = CGFloat(bits()), rate = bits(), primary = word() == "1"
        monitors.append(WindowsMonitor(identifier: identifier, bounds: bounds, workArea: work, scale: scale, refreshRate: rate, isPrimary: primary, color: .unknown))
    }
    let layout = WindowsDisplayLayout(monitors)
    var out = ""
    for (index, screen) in layout.screens.enumerated() {
        out += "[\(layout.monitors[index].identifier) \(screen.displayID!) \(frame(screen.frame)) \(frame(screen.visibleFrame)) \(screen.maximumFramesPerSecond)]"
    }
    for _ in 0 ..< 4 {
        let window = rect(), x = number(), y = number()
        let index = PlatformWindowBounds.screenIndex(for: window.windowBounds, in: layout.monitors, bounds: \.windowBounds)
        let area = layout.frame(of: window).map(frame) ?? "-"
        let point = layout.location(x: x, y: y).map { "\(String(Double($0.x).bitPattern, radix: 16)) \(String(Double($0.y).bitPattern, radix: 16))" } ?? "-"
        out += " \(index ?? -1) \(area) \(point);"
    }
    print(out)
}
'''


def cut(text, start, end=None):
    first = text.index(start)
    return text[first:text.index(end, first) if end else len(text)]


def swift_program(work):
    def read(path):
        return subprocess.check_output(["git", "show", REFERENCE + path], cwd=HERE, encoding="utf-8")

    screens = read("PlatformServices/PlatformScreens.swift")
    info = read("PlatformServices/PlatformWindowInfo.swift")
    monitor = read("PlatformWindows/WindowsMonitor.swift")
    layout = read("PlatformWindows/WindowsDisplayLayout.swift")
    source = """import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
"""
    source += "public struct PlatformEdgeInsets: Equatable { public static let zero = PlatformEdgeInsets() }\n"
    source += "public struct PlatformColorSpace: Equatable {}\n"
    source += ("public struct DesktopDisplayColor: Equatable { public var headroom: CGFloat = 1; "
               "public var space: PlatformColorSpace? = nil; public static let unknown = DesktopDisplayColor() }\n")
    source += cut(screens, "public struct PlatformScreen: Equatable", "public protocol PlatformScreens: AnyObject")
    source += cut(info, "public struct PlatformWindowBounds", "public struct PlatformWindowInfo")
    source += cut(monitor, "public struct WindowsRect", "public extension DesktopDisplayColor")
    source += "public protocol DesktopDisplayLayout {}\n"
    source += cut(layout, "extension WindowsRect {")
    source = source.replace("package ", "").replace("public ", "").replace("NSEqualRects", "same").replace(".normalized", "")
    source = source.replace("private let monitors", "let monitors")
    source += "func same(_ a: CGRect, _ b: CGRect) -> Bool { a == b }\n"
    (work / "core.swift").write_text(source, encoding="utf-8")
    (work / "main.swift").write_text(DRIVER, encoding="utf-8")
    subprocess.run(["swiftc", "-O", "-wmo", "core.swift", "main.swift", "-o", "reference"], cwd=work, check=True)
    return work / "reference"


def bits(value):
    return "%x" % struct.unpack("<Q", struct.pack("<d", value))[0]


def monitor_case(rng):
    count = rng.choice([1, 2, 2, 2, 3, 3, 4, 5, 8, 16])
    sizes = [(1920, 1080), (2560, 1440), (3840, 2160), (1280, 1024), (1080, 1920), (800, 600), (1366, 768)]
    scales = [1, 1.25, 1.5, 1.75, 2, 2.25, 3, 1.0 / 3 + 1]
    rects = []
    style = rng.random()
    for index in range(count):
        width, height = rng.choice(sizes)
        if style < 0.7 and rects:
            a = rng.choice(rects)
            side = rng.randrange(4)
            along = rng.choice([0, 0, rng.randrange(-height, height)])
            if side == 0:
                left, top = a[2], a[1] + along
            elif side == 1:
                left, top = a[0] - width, a[1] + along
            elif side == 2:
                left, top = a[0] + along, a[3]
            else:
                left, top = a[0] + along, a[1] - height
        elif style < 0.9:
            left, top = rng.randrange(-4000, 6000), rng.randrange(-3000, 4000)
        else:
            left, top = rng.choice([0, 100, -100, 1920]), rng.choice([0, 100, -100, 1080])
        if rng.random() < 0.03:
            width = 0
        rects.append((left, top, left + width, top + height))
    if rng.random() < 0.2:
        rng.shuffle(rects)
    primary = rng.randrange(count)
    words = [str(count)]
    for index, r in enumerate(rects):
        name = rng.choice(["\\\\?\\DISPLAY#MON%d" % rng.randrange(40), "display%d" % index, "A", "a", "B%d" % index])
        words.append(name)
        words += map(str, r)
        if rng.random() < 0.8:
            words.append("1")
            words += map(str, (r[0] + rng.choice([0, 48]), r[1], r[2], r[3] - rng.choice([0, 40, 72, 5000])))
        else:
            words.append("0")
        scale = rng.choice(scales) if rng.random() < 0.95 else rng.uniform(0.25, 16)
        words.append(bits(scale))
        words.append(bits(rng.choice([60, 59.94, 143.98, 0, -1, 1, 1.5, 5000, float("nan"), float("inf")])))
        words.append("1" if index == primary and rng.random() < 0.9 else "0")
    for _ in range(4):
        base = rng.choice(rects)
        left, top = base[0] + rng.randrange(-2500, 2500), base[1] + rng.randrange(-1500, 1500)
        width, height = rng.choice([(0, 0), (800, 600), (3000, 2000), (-10, 5)])
        words += map(str, (left, top, left + width, top + height, rng.randrange(-5000, 8000), rng.randrange(-4000, 6000)))
    return " ".join(words)


def answers(program, lines, seconds):
    run = subprocess.run([program], input="".join(line + "\n" for line in lines), capture_output=True,
                         text=True, check=True, timeout=seconds)
    return run.stdout.splitlines()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--count", type=int, default=100_000)
    parser.add_argument("--seed", type=int, default=4493)
    parser.add_argument("--work", type=Path)
    args = parser.parse_args()
    work = args.work or Path(tempfile.mkdtemp())
    work.mkdir(parents=True, exist_ok=True)
    target = work / "target"
    subprocess.run(["cargo", "build", "--release", "--offline", "--manifest-path", HERE / "Cargo.toml",
                    "--target-dir", target, "--example", "compare"], check=True)
    swift = swift_program(work)
    rng = random.Random(args.seed)
    cases = [monitor_case(rng) for _ in range(args.count)]
    rust = answers(target / "release/examples/compare", cases, 600)
    kept = [(case, reply) for case, reply in zip(cases, rust) if reply != "refused"]
    expected = answers(swift, [case for case, _ in kept], 600)
    if len(expected) != len(kept) or len(rust) != len(cases):
        sys.exit("answer count differs")
    for (case, reply), wanted in zip(kept, expected):
        if reply != wanted:
            sys.exit(f"mismatch\ncase {case}\nrust  {reply}\nswift {wanted}")
    print(f"seed {args.seed}: {len(cases)} layouts, {len(cases) - len(kept)} refused, {len(kept)} compared, 0 differences")


if __name__ == "__main__":
    main()
