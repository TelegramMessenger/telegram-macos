import argparse
import os
import random
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser(description="Give the Swift code of the app and the Rust crate the same drags and compare every bit of the answers.")
parser.add_argument("out", type=Path, help="directory for build products")
parser.add_argument("--seed", type=int, default=1)
parser.add_argument("--count", type=int, default=100_000)
parser.add_argument("--time", action="store_true", help="medians of 15 for 6, 20 and 100 rows instead of the comparison")
parser.add_argument("--record", type=Path, help="write some cases and the Swift answers for the test")
args = parser.parse_args()
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
sources = crate.parents[1] / "packages" / "ChatListUI" / "Sources" / "ChatListUI"
feedback = (sources / "ChatListFolderDropFeedback.swift").read_text()
surface = (sources / "ChatListFolderDropSurface.swift").read_text()
functions = feedback[feedback.index("func chatListFolderDropMagnification"):feedback.index("public typealias")]
body = surface[surface.index("        let contentFrames = parts.map"):surface.index("        updateFeedback(sourceFrames: parts)")].replace("presentationHost.bounds", "bounds").replace("        let hoveredIndex = targets.firstIndex { $0.1 === hovered }\n", "")
backdrop = surface[surface.index("            let backdrop = chatListFolderDropBackdropFrame"):surface.index("            return (scales[index], offsets[index], backdrop)")]

driver = """import Foundation
%s
func landing(frames: [NSRect], parts: [[NSRect]], bounds: NSRect, point: NSPoint, horizontal: Bool, hoveredIndex: Int?) -> ([CGFloat], [CGFloat], [NSRect]) {
%s
    let backdrops = frames.indices.map { index in
%s
        return backdrop
    }
    return (scales, offsets, backdrops)
}
while let line = readLine() {
    var words = line.split(separator: " ").map { Double($0)! }.makeIterator()
    func next() -> Double { words.next()! }
    func rect() -> NSRect { NSRect(x: next(), y: next(), width: next(), height: next()) }
    let horizontal = next() == 1
    let hovered = Int(next())
    let point = NSPoint(x: next(), y: next())
    let bounds = rect()
    let count = Int(next())
    var frames: [NSRect] = [], parts: [[NSRect]] = []
    for _ in 0..<count {
        frames.append(rect())
        parts.append((0..<Int(next())).map { _ in rect() })
    }
    let index: Int? = hovered >= 0 && hovered < count ? hovered : nil
    if CommandLine.arguments.contains("time") {
        var times: [Double] = []
        var sink = 0.0
        for _ in 0..<15 {
            let start = Date()
            for _ in 0..<1000 { sink += landing(frames: frames, parts: parts, bounds: bounds, point: point, horizontal: horizontal, hoveredIndex: index).1.first ?? 0 }
            times.append(-start.timeIntervalSinceNow * 1000)
        }
        print("\\(count) rows: \\(String(format: "%%.3f", times.sorted()[7])) us", sink > 1e300 ? "!" : "")
        continue
    }
    let result = landing(frames: frames, parts: parts, bounds: bounds, point: point, horizontal: horizontal, hoveredIndex: index)
    let values = result.0 + result.1 + result.2.flatMap { [$0.origin.x, $0.origin.y, $0.size.width, $0.size.height] }
    print(values.map { String(Double($0).bitPattern, radix: 16) + " " }.joined())
}
""" % (functions, body, backdrop)
(out / "main.swift").write_text(driver)
subprocess.run([os.environ.get("SWIFTC", "swiftc"), "-O", "-Xfrontend", "-solver-expression-time-threshold=600", out / "main.swift", "-o", out / "swift-landing"], check=True)
subprocess.run(["cargo", "build", "--release", "--example", "landing"], check=True, cwd=crate)
rust = Path(os.environ.get("CARGO_TARGET_DIR", crate.parent / "target")) / "release" / "examples" / "landing"
rng = random.Random(args.seed)


def number(value):
    r = rng.random()
    if r < 0.55:
        return float(round(value))
    if r < 0.8:
        return round(value * 2) / 2
    if r < 0.97:
        return value + rng.random() * 3 - 1.5
    return rng.choice([0.0, 0.1, 1.0, 3.9, 4.0, 1e-9, 1e4, 1e5])


def rect(x, y, width, height):
    return [number(x), number(y), abs(number(width)), abs(number(height))]


def case(count=None, horizontal=None):
    horizontal = rng.randrange(2) if horizontal is None else horizontal
    count = rng.choice([0, 1, 2, 3, 5, 8, 12, 24]) if count is None else count
    step = rng.choice([36, 52, 60, 80])
    frames, parts = [], []
    for i in range(count):
        at = i * step if rng.random() < 0.95 else rng.randrange(-100, 600)
        frame = rect(at, 0, step, 44) if horizontal else rect(0, at, 72, step)
        x, y = frame[0], frame[1]
        inner = [rect(x + 18, y + 6, 36, 28), rect(x + 8, y + 36, 56, 14), rect(x + 40, y + 2, 18, 18), rect(x - 20, y - 10, 120, 90)]
        frames.append(frame)
        parts.append(inner[:rng.choice([0, 1, 2, 2, 2, 3])] if rng.random() < 0.97 else [inner[3], rect(x, y, 0, 0)])
    total = count * step + rng.choice([0, -step, 40])
    bounds = rect(0, 0, max(total, 4), 48) if horizontal else rect(0, 0, 72, max(total, 4))
    bounds[2], bounds[3] = max(bounds[2], 4.0), max(bounds[3], 4.0)
    along = rng.random() * (total + 100) - 50
    across = rng.random() * 72
    point = [number(along), number(across)] if horizontal else [number(across), number(along)]
    hovered = rng.randrange(-1, count) if count else -1
    values = [horizontal, hovered] + point + bounds + [count]
    for frame, inner in zip(frames, parts):
        values += frame + [len(inner)] + [v for part in inner for v in part]
    return " ".join(repr(float(v)) for v in values)


def run(program, lines, *extra):
    return subprocess.run([program, *extra], input="".join(l + "\n" for l in lines), capture_output=True, text=True, check=True).stdout.splitlines()


if args.time:
    for count in [6, 20, 100]:
        rng.seed(args.seed)
        step = 60
        values = [0, count // 2, 36, count * step // 2, 0, 0, 72, count * step, count]
        for i in range(count):
            y = i * step
            values += [0, y, 72, step, 2, 18, y + 6, 36, 32, 8, y + 40, 56, 14]
        line = " ".join(repr(float(v)) for v in values)
        print("Swift", run(out / "swift-landing", [line], "time")[0])
        print("Rust ", run(rust, [line], "time")[0])
    raise SystemExit
lines = [case() for _ in range(args.count)]
swift, ours = run(out / "swift-landing", lines), run(rust, lines)
differences = [i for i in range(len(lines)) if swift[i] != ours[i]]
print(f"{len(lines)} drags, {len(differences)} differences")
for i in differences[:5]:
    print(lines[i], swift[i], ours[i], sep="\n")
if args.record:
    chosen = [i for i in range(len(lines)) if len(lines[i]) < 700][:60]
    args.record.write_text("".join(f"{lines[i]}|{swift[i]}\n" for i in chosen))
raise SystemExit(bool(differences) or len(swift) != len(lines) or len(ours) != len(lines))
