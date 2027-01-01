#!/usr/bin/env python3
import argparse
import json
import os
import shutil
import struct
import subprocess
import sys
import tarfile
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

CRATE = Path(__file__).resolve().parent
ROOT = CRATE.parents[1]
SWIFT_FOLDER = "packages/PlatformServices/Sources/PlatformServices"
BEFORE = "842d2a67d4cf6c9ef61451a1c90cbb9e8ba00c67"
SWIFT_FILES = [
    "PlatformColor", "PlatformGeometry", "PlatformPixelBuffer", "PlatformImage", "PlatformPictures", "PictureAdjustments",
    "PictureFilters", "PictureReduction", "PixelAverage", "HeadlessPictures",
]
SCENES = 3000

SWIFT = r'''
import Foundation

final class RawImage: PlatformImageStorage {
    let content: PlatformPixels
    init(_ content: PlatformPixels) { self.content = content }
    func pixels() -> PlatformPixels? { content }
}

extension AffineTransform {
    func invertedAsOnTheMac() -> AffineTransform? { abs(m11 * m22 - m12 * m21) > 2.22045e-16 ? inverted() : nil }
}

struct Dice {
    var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x9e37_79b9_7f4a_7c15 | 1 }
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
    mutating func below(_ count: UInt64) -> UInt64 { (next() >> 20) % count }
}

func pixels(_ count: Int, _ width: Int, _ style: Int, _ seed: UInt64) -> [UInt8] {
    var dice = Dice(seed), bytes = [UInt8]()
    bytes.reserveCapacity(count + 4)
    let flat = dice.next()
    while bytes.count < count {
        let at = bytes.count / 4, x = at % max(1, width), y = at / max(1, width), random = dice.next() >> 16
        let r = UInt8(truncatingIfNeeded: random), g = UInt8(truncatingIfNeeded: random >> 8)
        let b = UInt8(truncatingIfNeeded: random >> 16), a = UInt8(truncatingIfNeeded: random >> 24)
        switch style {
        case 0: bytes += [UInt8(truncatingIfNeeded: flat), UInt8(truncatingIfNeeded: flat >> 8), UInt8(truncatingIfNeeded: flat >> 16), 255]
        case 1: bytes += [UInt8(truncatingIfNeeded: x * 5 + y), UInt8(truncatingIfNeeded: y * 7), UInt8(truncatingIfNeeded: x ^ y), 255]
        case 2: bytes += [min(r, a), min(g, a), min(b, a), a]
        case 3: bytes += [r, g, b, a]
        case 4: bytes += [r, g, b, UInt8(truncatingIfNeeded: random >> 32) < 8 ? a : 255]
        case 5 where (x / 3 + y / 3) % 2 == 0: bytes += [r, 0, b, 0]
        default: bytes += [r, g, b, 255]
        }
    }
    return Array(bytes.prefix(count))
}

'''

COLOR_MAIN = r'''
let spaces: [PlatformColorSpace] = [.sRGB, .displayP3, .deviceRGB, .profile(Data([0, 1, 2]))]
var cases = 0
func compare(_ data: Data, _ from: Int, _ to: Int) {
    let source = PlatformPixels(premultipliedRGBA: data, colorSpace: spaces[from])
    let target = spaces[to]
    let before = source.swiftConverted(to: target), after = source.converted(to: target)
    let expected = source.swiftAverageColor(in: target), actual = source.averageColor(in: target)
    guard before == after, expected?.space == actual?.space,
          expected?.components.map({ Double($0).bitPattern }) == actual?.components.map({ Double($0).bitPattern }) else {
        fatalError("Case \(cases), \(data.count) bytes, \(from) to \(to)")
    }
    cases += 1
}

var dice = Dice(4493)
for seed in 1 ... 12000 {
    let count = Int(dice.below(512)) * 4 + (seed % 9 == 0 ? seed % 4 : 0)
    let from = Int(dice.below(seed % 5 == 0 ? 4 : 2))
    let to = seed % 3 == 0 ? Int(dice.below(4)) : 1 - from % 2
    let raw = Data(pixels(count + 4, 32, seed % 7, UInt64(seed)))
    compare(raw.dropFirst(4), from, to)
}
for count in [0, 1, 2, 3, 4, 60, 64, 68, 65532, 65536, 65540, 1048572, 1048576, 1048580] {
    let data = Data(pixels(count, 128, 3, UInt64(count)))
    for from in spaces.indices {
        for to in spaces.indices { compare(data, from, to) }
    }
}
for delta in [-4, 0, 1, 4] {
    compare(Data(repeating: 127, count: PlatformPixels.byteLimit + delta), 1, 0)
}
print("\(cases) buffers, exact RGBA, color component bits and refusals")

@inline(never)
func sample(_ source: PlatformPixels, _ target: PlatformColorSpace, _ average: Bool, _ swift: Bool) -> Int {
    if average {
        let value = swift ? source.swiftAverageColor(in: target) : source.averageColor(in: target)
        return value.map { Int($0.components[0] * 255) } ?? -1
    }
    let value = swift ? source.swiftConverted(to: target) : source.converted(to: target)
    return value.map { Int($0.premultipliedRGBA.first ?? 0) } ?? -1
}

func summary(_ times: [Double]) -> String {
    let t = times.sorted()
    return [t[t.count / 2], t.first!, t.last!].map { String(format: "%.3f", $0) }.joined(separator: " ")
}

for (side, height, style, n) in [(0,0,6,100000), (1,1,6,50000), (32,32,2,200), (160,160,6,20),
                                (1920,1080,0,2), (3840,2160,6,1), (3840,2160,2,1)] {
    let data = Data(pixels(side * height * 4, side, style, 4493))
    let from = style == 2 ? 1 : 0
    let source = PlatformPixels(premultipliedRGBA: data, colorSpace: spaces[from])
    compare(data, from, 1 - from)
    for (name, average, target) in [("convert", false, spaces[1-from]), ("average", true, spaces[1-from]), ("same", true, spaces[from])] {
        var values = [[Double](), [Double]()], check = [0, 0]
        for pair in 0 ... 9 {
            for index in [pair % 2, 1 - pair % 2] {
                let start = DispatchTime.now().uptimeNanoseconds
                for _ in 0 ..< n { check[index] &+= sample(source, target, average, index == 0) }
                let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / Double(n) / 1000
                if pair != 0 { values[index].append(elapsed) }
            }
        }
        precondition(check[0] == check[1])
        print("\(side)x\(height) style \(style) \(name) us median min max | Swift \(summary(values[0])) | bridge \(summary(values[1]))")
    }
}
'''

SCENE_MAIN = r'''
func cube(_ dimension: Int, _ seed: UInt64, _ damage: Int) -> Data {
    var dice = Dice(seed), bytes = Data()
    func add(_ value: Float) { withUnsafeBytes(of: value.bitPattern.littleEndian) { bytes.append(contentsOf: $0) } }
    for _ in 0 ..< dimension * dimension * dimension {
        let alpha: Float = damage == 1 ? 1 : Float(dice.below(65)) / 64
        for _ in 0 ..< 3 { add(Float(dice.below(65)) / 64 * alpha) }
        add(alpha)
    }
    if damage == 2 { bytes.removeLast() }
    if damage == 3 { withUnsafeBytes(of: Float.nan.bitPattern.littleEndian) { bytes.replaceSubrange(0 ..< 4, with: $0) } }
    return bytes
}

func hash(_ bytes: Data) -> UInt64 {
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in bytes { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
    return hash
}

func hex(_ value: UInt64) -> String { String(value, radix: 16) }
func bits(_ value: CGFloat) -> UInt64 { value.isNaN ? 1 : Double(value + 0).bitPattern }

func space(_ number: Int) -> PlatformColorSpace {
    number == 0 ? .sRGB : number == 1 ? .displayP3 : .named("\(number)")
}

struct Words {
    var rest: ArraySlice<Substring>
    mutating func word() -> Substring? { rest.popFirst() }
    mutating func number() -> Int { Int(rest.removeFirst())! }
    mutating func real() -> Double { Double(bitPattern: UInt64(rest.removeFirst(), radix: 16)!) }
    mutating func reals(_ count: Int) -> [Double] { (0 ..< count).map { _ in real() } }
    mutating func rect() -> CGRect { let v = reals(4); return NSMakeRect(CGFloat(v[0]), CGFloat(v[1]), CGFloat(v[2]), CGFloat(v[3])) }
    mutating func color() -> PlatformColor { let s = space(number()); return PlatformColor(space: s, components: reals(4).map { CGFloat($0) }) }
}

let pictures = HeadlessPictures()

func answer(_ line: String, rounds: Int = 0) -> (String, Data?) {
    var words = Words(rest: line.split(separator: " ")[...]), stack: [PlatformPicture] = [], known = ""
    while let word = words.word() {
        switch word {
        case "image":
            let v = (0 ..< 6).map { _ in words.number() }
            var bytes = pixels(v[5], v[0], v[3], UInt64(v[4]))
            if limitColors {
                for a in stride(from: 3, to: bytes.count, by: 4) {
                    for c in (a - 3) ..< a { bytes[c] = min(bytes[c], bytes[a]) }
                }
            }
            let content = PlatformPixels(premultipliedRGBA: Data(bytes), colorSpace: space(v[2]))
            stack.append(pictures.picture(PlatformImage(width: v[0], height: v[1], storage: RawImage(content))))
        case "color": stack.append(pictures.color(words.color()))
        case "linear":
            let a = words.color(), b = words.color(), v = words.reals(4).map { CGFloat($0) }
            stack.append(pictures.linearGradient((a, b), from: CGPoint(x: v[0], y: v[1]), to: CGPoint(x: v[2], y: v[3])))
        case "radial":
            let a = words.color(), b = words.color(), v = words.reals(4).map { CGFloat($0) }
            stack.append(pictures.radialGradient((a, b), center: CGPoint(x: v[0], y: v[1]), radii: (v[2], v[3])))
        case "rounded":
            let area = words.rect(), radius = words.real()
            stack.append(pictures.roundedRect(area, radius: CGFloat(radius), color: words.color()))
        case "copy": stack.append(stack.last!)
        case "move":
            let v = words.reals(6).map { CGFloat($0) }
            stack.append(stack.removeLast().transformed(by: AffineTransform(m11: v[0], m12: v[1], m21: v[2], m22: v[3], tX: v[4], tY: v[5])))
        case "resize":
            let v = words.reals(2)
            stack.append(stack.removeLast().resized(to: CGSize(width: v[0], height: v[1])))
        case "crop": stack.append(stack.removeLast().cropped(to: words.rect()))
        case "over":
            let base = stack.removeLast()
            stack.append(stack.removeLast().composited(over: base))
        case "blur": stack.append(stack.removeLast().applying(.blur(sigma: CGFloat(words.real()))))
        case "encode": stack.append(stack.removeLast().applying(.encodeSRGB))
        case "decode": stack.append(stack.removeLast().applying(.decodeSRGB))
        case "grain":
            let v = words.reals(2)
            stack.append(stack.removeLast().applying(.vignetteAndGrain(vignette: v[0], grain: v[1])))
        case "warmth":
            let v = words.reals(2)
            stack.append(stack.removeLast().applying(.temperature(neutral: v[0], target: v[1])))
        case "shade":
            let v = words.reals(2)
            stack.append(stack.removeLast().applying(.highlightShadow(highlights: v[0], shadows: v[1])))
        case "tones":
            let count = words.number()
            stack.append(stack.removeLast().applying(.toneCurve(words.reals(count))))
        case "polynomial":
            let v = words.reals(4).map { CGFloat($0) }
            stack.append(stack.removeLast().applying(.polynomial(v[0], v[1], v[2], v[3])))
        case "controls":
            let v = words.reals(3)
            stack.append(stack.removeLast().applying(.colorControls(brightness: v[0], contrast: v[1], saturation: v[2])))
        case "cube":
            let dimension = words.number(), seed = words.number(), damage = words.number()
            stack.append(stack.removeLast().applying(.colorCube(cube(dimension, UInt64(seed), damage), dimension: dimension)))
        case "adjust":
            let v = words.reals(10), dark = words.reals(3), light = words.reals(3)
            var values = PlatformPictureAdjustments()
            (values.shadows, values.highlights, values.contrast, values.fade, values.saturation) = (v[0], v[1], v[2], v[3], v[4])
            (values.exposure, values.warmth, values.vignette, values.shadowsTint, values.highlightsTint) = (v[5], v[6], v[7], v[8], v[9])
            (values.shadowsColor, values.highlightsColor) = (SIMD3(dark[0], dark[1], dark[2]), SIMD3(light[0], light[1], light[2]))
            stack.append(stack.removeLast().applying(.adjustments(values)))
        case "dissolve":
            let target = stack.removeLast()
            stack.append(stack.removeLast().applying(.dissolve(target, amount: CGFloat(words.real()))))
        case "maximum":
            let other = stack.removeLast()
            stack.append(stack.removeLast().applying(.maximum(other)))
        case "mask":
            let background = stack.removeLast(), mask = stack.removeLast()
            stack.append(stack.removeLast().applying(.masked(mask, over: background, byAlpha: words.number() == 1)))
        case "enhance":
            let picture = stack.removeLast()
            if let enhancer = picture.enhancer() {
                stack.append(enhancer.enhance(picture))
            } else {
                known += "plain "
                stack.append(picture)
            }
        case "render":
            let output = space(words.number()), linear = words.number() == 1
            let picture = stack.removeLast(), extent = picture.extent
            for value in [extent.origin.x, extent.origin.y, extent.size.width, extent.size.height] { known += hex(bits(value)) + " " }
            let area = words.number() == 1 ? extent : words.rect()
            let model = PlatformImage(width: 1, height: 1, pixels: PlatformPixels(premultipliedRGBA: Data(count: 4), colorSpace: output))!
            if rounds > 0 {
                let renderer = pictures.renderer(matching: model, blendsInLinearLight: linear), clock = ContinuousClock()
                let times = (0 ..< rounds).map { _ in clock.measure { _ = renderer.image(picture, in: area)! } / .milliseconds(1) }.sorted()
                return ([times[0], times[(rounds - 1) / 2], times[rounds - 1]].map { String(format: "%.1f", $0) }.joined(separator: " / "), nil)
            }
            guard let image = pictures.renderer(matching: model, blendsInLinearLight: linear).image(picture, in: area), let result = image.pixels else {
                return (known + "none", nil)
            }
            return (known + "\(image.width) \(image.height) \(hex(hash(result.premultipliedRGBA)))", result.premultipliedRGBA)
        case "convert":
            let count = words.number(), style = words.number(), seed = words.number(), from = space(words.number()), to = space(words.number())
            let source = PlatformPixels(premultipliedRGBA: Data(pixels(count, 100, style, UInt64(seed))), colorSpace: from)
            let done = source.swiftConverted(to: to), average = source.swiftAverageColor(in: to)
            let color = average.map { "Some([" + $0.components.map { hex(Double($0).bitPattern) }.joined(separator: ", ") + "])" } ?? "None"
            return ("\(done != nil) \(done.map { hex(hash($0.premultipliedRGBA)) } ?? "0") \(color)", nil)
        case "srgb":
            let color = words.color().convertedToSRGB()
            return (color.map { "Some([" + $0.components.map { hex(Double($0).bitPattern) }.joined(separator: ", ") + "])" } ?? "None", nil)
        default: fatalError("unknown word \(word)")
        }
    }
    fatalError("the line has no result")
}

let rounds = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2])! : 0
let recordsPixels = CommandLine.arguments[1] == "record"
let limitColors = recordsPixels || CommandLine.arguments[1] == "limited"
while let line = readLine() {
    let (text, pixels) = answer(line, rounds: rounds)
    print(recordsPixels ? text + " " + (pixels ?? Data()).map { String(format: "%02x", $0) }.joined() : text)
}
'''


def bits(*values):
    return " ".join("%x" % struct.unpack("<Q", struct.pack("<d", float(value)))[0] for value in values)


def image(width, height, style=2, seed=5):
    return f"image {width} {height} 0 {style} {seed} {width * height * 4} "


def move(*values):
    return f"move {bits(*values)} "


def resize(width, height):
    return f"resize {bits(width, height)} "


def blur(sigma):
    return f"blur {bits(sigma)} "


def limits():
    plain, linear, corner = "render 0 0 1", "render 0 1 1", f"render 0 0 0 {bits(0, 0, 300, 200)}"
    shift = move(1, 0, 0, 1, 1, 0)
    for side in (16384, 16385):
        yield image(side, 1) + linear
        yield image(1, side) + plain
    for size in ((4096, 4096), (4096, 4097), (4097, 4096)):
        yield image(*size, 1) + plain
    for count in (126, 127, 128, 129):
        yield image(9, 7) + shift * count + linear
        yield image(9, 7) + "encode " * count + plain
        yield image(9, 7) + "copy decode over " * (count // 2 - 62) + linear
    for count in (15, 16):
        yield image(4000, 4000, 1) + shift * count + plain
    three = image(4096, 4096, 1, 1) + image(4096, 4096, 2, 2) + "over " + image(4096, 4096, 4, 3) + "over "
    yield three + corner
    yield three + image(1, 1) + "over " + corner
    for count in (15, 16, 17):
        yield image(20, 20) + "cube 64 3 1 " * count + plain
    for size in ((2048, 2048), (2049, 2048), (1500, 1000)):
        for sigma in (3, 30, 90):
            yield image(*size) + blur(sigma) + linear
    for sigma, count in ((20, 2), (20, 3), (12, 5)):
        yield image(1200, 900) + blur(sigma) * count + linear
    yield image(1200, 900) + (resize(700, 500) + blur(20)) * 4 + plain
    for width, height in ((7000, 64), (9600, 64), (16384, 64), (16384, 900)):
        yield image(width, height) + resize(width * 0.88, height * 0.88) + linear
        yield image(width, height) + move(0.8, 0.01, -0.01, 0.8, 3, 3) + linear
    turned = move(0.3, 0.3, -0.3, 0.3, 0, 0)
    yield image(4096, 4096) + move(0.01, 0, 0, 0.01, 0, 0) + linear
    yield image(16384, 1000) + move(0.001, 0, 0, 0.001, 0, 0) + linear
    yield image(8000, 3) + move(0.002, 0, 0, 5, 0, 0) + linear
    yield image(3000, 3000) + turned + linear
    yield image(3000, 2000) + "encode " * 20 + turned + linear
    yield image(3000, 2000) + "encode " * 50 + move(0.5, 0, 0, 0.5, 0, 0) + linear
    yield image(4000, 3000) + "encode " * 60 + move(0.5, 0, 0, 0.5, 0, 0) + plain


def run(program, words, lines):
    text = "".join(line.rstrip() + "\n" for line in lines)
    result = subprocess.run([program, *words], input=text, capture_output=True, text=True)
    if result.returncode:
        sys.exit(f"{program} stopped: {result.stderr[-500:]}")
    return result.stdout.splitlines()


def original_swift(name):
    revision = "91ba02f2f9419be6f2b71d2e011474dc732868b1"
    return subprocess.check_output(["git", "show", f"{revision}:{SWIFT_FOLDER}/{name}"], cwd=ROOT, text=True, encoding="utf-8")


def tree_before(folder):
    tree, packed, loom = folder / "before", folder / "before.tar", "packages/Loom/rust"
    parts = ["rust", "core-xprojects/keep-c-functions.sh", "packages/TelegramRust", SWIFT_FOLDER,
             "packages/ChatExportUI/Sources/ChatExport/Templates"]
    subprocess.run(["git", "archive", "--output", packed, BEFORE, *parts], cwd=ROOT, check=True)
    with tarfile.open(packed) as archive:
        archive.extractall(tree, filter="data")
    for part in (loom, "packages/Loom/Sources/LoomUI/Shaders"):
        shutil.copytree(ROOT / part, tree / part, ignore=shutil.ignore_patterns("target"))
    return tree


def build_bridge(tree):
    app, target = tree / "rust/app", tree / "rust/target"
    env = dict(os.environ, CARGO_TARGET_DIR=str(target))
    if sys.platform != "win32":
        subprocess.run(["bash", app / "build.sh"], env=env, check=True)
        return
    subprocess.run(["cargo", "rustc", "-p", "telegram-rust", "--release", "--locked", "--offline", "--lib",
                    "--crate-type", "staticlib"], cwd=app, env=env, check=True)
    library = target / "release/telegram_rust.lib"
    (app / "build").mkdir(exist_ok=True)
    shutil.copyfile(library, app / "build/loom_bridge.lib")


def swift_program(folder, main, takes_new_colors=False):
    tree = tree_before(folder)
    if takes_new_colors:
        shutil.rmtree(tree / "rust/headless-pictures")
        shutil.copytree(CRATE, tree / "rust/headless-pictures", ignore=shutil.ignore_patterns("target"))
    build_bridge(tree)
    sources = folder / "Sources/reference"
    sources.mkdir(parents=True)
    for name in SWIFT_FILES:
        shutil.copyfile(tree / SWIFT_FOLDER / f"{name}.swift", sources / f"{name}.swift")
    picture = sources / "HeadlessPictures.swift"
    text = picture.read_text(encoding="utf-8")
    picture.write_text(text.replace("transform.inverted()", "transform.invertedAsOnTheMac()"), encoding="utf-8")
    original = original_swift(picture.name)
    reference = original[original.index("extension PlatformPixels {"):original.index("public extension PlatformColor {")]
    image = original_swift("PlatformImage.swift")
    batches = image[image.index("    func forEachRGBABatch"):image.index("public protocol PlatformImageStorage")]
    reference = reference.rstrip()[:-1] + batches
    with picture.open("a", encoding="utf-8") as file:
        conversion = original[original.index("    func conversion(from"):original.index("    static func decode(")]
        file.write("\nprivate extension PictureSpace {\n" + conversion + "}\n")
        file.write(reference.replace("forEachRGBABatch", "swiftRGBA").replace("func converted", "func swiftConverted")
                   .replace("forEachBatch", "swiftBatches")
                   .replace("func averageColor", "func swiftAverageColor"))
    (sources / "main.swift").write_text(SWIFT + main, encoding="utf-8")
    rust = json.dumps((tree / "packages/TelegramRust").as_posix(), ensure_ascii=False)
    (folder / "Package.swift").write_text(f"""// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "Pictures", platforms: [.macOS(.v13)], dependencies: [
    .package(name: "TelegramRust", path: {rust})
], targets: [
    .executableTarget(name: "reference", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")])
])
""", encoding="utf-8")
    command = ["swift", "build", "-c", "release", "--jobs", "4"]
    if sys.platform == "darwin":
        command += ["-Xlinker", "-rpath", "-Xlinker", str(tree / "rust/app/build")]
    subprocess.run(command, cwd=folder, check=True)
    directory = subprocess.check_output(command + ["--show-bin-path"], cwd=folder, text=True).strip()
    return Path(directory) / ("reference.exe" if sys.platform == "win32" else "reference")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--seeds", type=int, default=40)
    parser.add_argument("--first", type=int, default=1)
    parser.add_argument("--record", action="store_true")
    parser.add_argument("--colors", action="store_true")
    options = parser.parse_args()
    with tempfile.TemporaryDirectory() as folder:
        if options.colors:
            subprocess.run([swift_program(Path(folder), COLOR_MAIN, takes_new_colors=True)], check=True)
        else:
            compare_pictures(options, swift_program(Path(folder), SCENE_MAIN))


def compare_pictures(options, swift):
    build = ["cargo", "build", "--release", "--offline", "--example", "pictures"]
    subprocess.run(build, cwd=CRATE, check=True)
    target = Path(os.environ.get("CARGO_TARGET_DIR", CRATE.parent / "target"))
    rust = target / "release/examples/pictures"

    if options.record:
        scenes = [scene for scene in run(rust, ["scenes", "1", "4000"], []) if " render " in scene]
        answers = run(swift, ["record"], scenes)
        small = [(s, a) for s, a in zip(scenes, answers, strict=True) if len(a.split()[-1]) <= 700 and len(s) < 700]
        drawn = [pair for pair in small if " none" not in pair[1]][:90]
        if not drawn:
            sys.exit("Swift drew none of the scenes, the recorded answers are kept")
        text = "".join(f"{scene.strip()}\n{answer.strip()}\n" for scene, answer in drawn)
        return (CRATE / "tests/swift.txt").write_text(text)

    def compare(lines):
        same, differences = 0, []
        with ThreadPoolExecutor() as pool:
            answers = list(pool.map(lambda program: run(program, ["draw"], lines), (rust, swift)))
        for line, got, wanted in zip(lines, *answers, strict=True):
            if got == wanted:
                same += "none" not in wanted
            else:
                differences.append((line, got, wanted))
        if not differences:
            return len(lines), same, 0
        limited = run(swift, ["limited"], (line for line, _, _ in differences))
        for (line, got, wanted), normalized in zip(differences, limited, strict=True):
            if got != normalized:
                sys.exit(f"{line}\nRust:  {got}\nSwift: {wanted}\nWith colours limited to alpha: {normalized}")
        return len(lines), same, len(differences)

    def report(name, counts):
        total, same, bright = (sum(count) for count in zip(*counts))
        print(f"{total} {name}, {same} drawn with the same bytes, {bright} match after limiting input colors to alpha",
              flush=True)

    def seed(number):
        return compare(run(rust, ["scenes", str(number), str(SCENES)], []))

    with ThreadPoolExecutor(os.cpu_count()) as pool:
        counts = list(pool.map(seed, range(options.first, options.first + options.seeds)))
    report("random pictures", counts)
    report("pictures at the limits", [compare(list(limits()))])


if __name__ == "__main__":
    main()
