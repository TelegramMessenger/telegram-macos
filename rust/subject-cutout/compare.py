import os
import re
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

CRATE = Path(__file__).resolve().parent
ROOT = CRATE.parents[1]
SOURCES = ROOT / "packages/DocumentXPC/Sources/DocumentImportCore/Subject"
RECORDED = CRATE / "tests/swift.txt"
USAGE = "compare.py [--system] [--record] [first picture] [last picture] [scale]"

STUBS = r'''import Foundation

public protocol DocumentSubjectReader {
    typealias Mask = (instances: IndexSet, width: Int, height: Int, label: (Int, Int) -> Int)
    typealias Pixels = (width: Int, height: Int, bytesPerRow: Int, copy: () -> Data?)
    func cancel()
    func read() throws -> Mask?
    func pixels(of instances: IndexSet) throws -> Pixels?
}

enum DocumentLimits {
    static func validPixels(width: Int, height: Int, bytesPerRow: Int) -> Bool {
        width > 0 && height > 0 && width <= 8192 && height <= 8192 && bytesPerRow >= width * 4 && bytesPerRow <= 256 * 1024 * 1024 / height
    }
}
'''

NUMBERS = r'''import Foundation

private let powers: [UInt64] = POWERS
private let pieces: [[Double]] = PIECES

func exp(_ value: Float) -> Float {
    if value < -103.972_08 { return 0 }
    let even = 6_755_399_441_055_744.0, steps = Double(value) * (1.4426950408889634 * 32), shifted = steps + even
    let whole = shifted.bitPattern, part = steps - (shifted - even)
    let power = Double(bitPattern: powers[Int(whole % 32)] &+ (whole << 47))
    let high = 1.6938359250920212e-06 * part + 0.00023459809789509004
    let low = 0.021660849396613134 * part + 1
    return Float((high * (part * part) + low) * power)
}

func log(_ value: Float) -> Float {
    let place = value.bitPattern &- 0x3f33_0000, piece = pieces[Int(place >> 19 & 15)]
    let part = Double(Float(bitPattern: value.bitPattern &- (place & 0xff80_0000))) * piece[0] - 1
    let start = piece[1] + Double(Int32(bitPattern: place) >> 23) * 0.6931471805599453
    let square = part * part, middle = 0.333456765744066 * part - 0.4999997485802103
    let high = -0.25089342214237154 * square + middle
    return Float(high * square + (start + part))
}

func cbrt(_ value: Float) -> Float {
    let root = 1.2599210498948732, square = 1.5874010519681994
    let factors = [1 / square, 1 / root, 1, root, square]
    let bits = value.bitPattern, power = Int(bits >> 23) - 126
    let part = Double(Float(bitPattern: (bits & 0x7f_ffff) | (126 << 23)))
    let slope = 0.6975704602079228 - 0.19150216167871907 * part
    let guess = Float(0.49265962052896955 + slope * part)
    let cube = Double(guess * guess * guess), top = Double(guess) * (cube + 2 * part)
    let found = Float(top / (2 * cube + part) * factors[2 + power % 3])
    return found * Float(bitPattern: UInt32(127 + power / 3) << 23)
}
'''

SCENE = r'''import Foundation

struct Random {
    var state: UInt64
    init(_ seed: UInt64) { state = (seed &* 0x9E37_79B9_7F4A_7C15) | 1 }

    mutating func next(_ limit: Int) -> Int {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Int((state &* 0x2545_F491_4F6C_DD1D) >> 33) % limit
    }

    mutating func of(_ values: [Int]) -> Int { values[next(values.count)] }
}

struct Look { var noise, slope, levels, spots, fade: Int }

struct Scene {
    var pixels: [UInt8], width: Int, height: Int, rowBytes: Int, isBGRA = false, point: CGPoint?

    init(seed: UInt64, larger: Int) {
        var random = Random(seed)
        func side(_ limits: [Int]) -> Int { let limit = random.of(limits) * larger; return 8 + random.next(limit) }
        let width = side([40, 90, 160, 160]), height = side([40, 90, 160, 160])
        let look = Look(noise: random.of([0, 1, 4, 12, 40]), slope: random.of([0, 30, 90, 200]), levels: random.of([1, 1, 1, 48]), spots: random.next(6), fade: random.of([0, 0, 0, 6]))
        let padding = random.of([0, 0, 4, 20])
        self.init(width, height, padding, look, &random)
        isBGRA = random.next(2) == 1
        if random.next(3) == 0 { let x = random.next(1001), y = random.next(1001); point = CGPoint(x: Double(x) / 1000, y: Double(y) / 1000) }
    }

    init(_ width: Int, _ height: Int, _ padding: Int, _ look: Look, _ random: inout Random) {
        let long = max(width, height)
        let ground = [random.next(256), random.next(256), random.next(256)]
        let across = [random.next(256) - 128, random.next(256) - 128, random.next(256) - 128]
        let down = [random.next(256) - 128, random.next(256) - 128, random.next(256) - 128]
        var spots: [[Int]] = []
        for _ in 0 ..< look.spots {
            let place = [width / 8 + random.next(width * 3 / 4 + 1), height / 8 + random.next(height * 3 / 4 + 1)]
            let size = [1 + long / 24 + random.next(long / 5 + 1), 1 + long / 24 + random.next(long / 5 + 1)]
            spots.append(place + size + [random.next(256), random.next(256), random.next(256)])
        }
        rowBytes = width * 4 + padding
        (self.width, self.height) = (width, height)
        pixels = [UInt8](repeating: 77, count: rowBytes * height)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let spot = spots.last { spot in
                    let dx = (x - spot[0]) * spot[3], dy = (y - spot[1]) * spot[2]
                    return dx * dx + dy * dy <= spot[2] * spot[2] * spot[3] * spot[3]
                }
                let dx = 2 * x - width, dy = 2 * y - height
                let opacity = look.fade == 0 ? 255 : max(0, 255 - (dx * dx + dy * dy) * look.fade * 32 / (long * long)), target = y * rowBytes + x * 4
                for channel in 0 ..< 3 {
                    let slope = (across[channel] * x / width + down[channel] * y / height) * look.slope / 100
                    let color = spot.map { $0[4 + channel] - (y - $0[1]) * 40 / long } ?? ground[channel] + slope
                    let noise = random.next(look.noise * 2 + 1) - look.noise
                    pixels[target + channel] = UInt8(min(255, max(0, color + noise)) / look.levels * look.levels * opacity / 255)
                }
                pixels[target + 3] = UInt8(opacity)
            }
        }
    }
}

func hash<Bytes: Sequence>(_ bytes: Bytes) -> UInt64 where Bytes.Element == UInt8 { bytes.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 } }

func labels(_ mask: PortableSubjectReader.Mask) -> UInt64 {
    hash((0 ..< mask.height).flatMap { y in (0 ..< mask.width).map { UInt8(mask.label($0, y)) } })
}

func answer(_ seed: UInt64, _ larger: Int) throws -> String {
    let scene = Scene(seed: seed, larger: larger), data = Data(scene.pixels)
    func reader(_ point: CGPoint?) -> PortableSubjectReader? {
        PortableSubjectReader(data, width: scene.width, height: scene.height, bytesPerRow: scene.rowBytes, isBGRA: scene.isBGRA, point: point)
    }
    let clicks = try (1 ... 3).map { (click: UInt64) in
        let place = CGPoint(x: Double((seed * 389 + click * 331) % 1001) / 1000, y: Double((seed * 617 + click * 577) % 1001) / 1000)
        return try reader(place)?.read().map { String(labels($0), radix: 16) } ?? "-"
    }
    let start = "\(seed) \(String(hash(scene.pixels), radix: 16)) \(clicks.joined(separator: " "))"
    guard let reader = reader(scene.point) else { return start + " refused" }
    guard let mask = try reader.read(), let last = mask.instances.last else { return start + " nil" }
    let whole = try reader.pixels(of: mask.instances)!.copy()!, part = try reader.pixels(of: IndexSet(integer: last))!.copy()!
    return ([start, "\(mask.width)x\(mask.height)", "\(last)"] + [labels(mask), hash(whole), hash(part)].map { String($0, radix: 16) }).joined(separator: " ")
}
'''

MAIN = r'''import Foundation

let arguments = CommandLine.arguments
for seed in UInt64(arguments[1])! ... UInt64(arguments[2])! { print(try answer(seed, Int(arguments[3])!)) }
'''


def table(name, text):
    found = re.search(rf"const {name}: [^=]+= (\[.*?\n\]);", text, re.S)
    return found.group(1)


def answers(program, first, last, scale):
    parts = max(1, min(os.cpu_count() or 1, last - first + 1))
    edges = [first + (last - first + 1) * part // parts for part in range(parts + 1)]

    def run(part):
        command = [program, str(edges[part]), str(edges[part + 1] - 1), str(scale)]
        return subprocess.run(command, check=True, capture_output=True, text=True).stdout

    with ThreadPoolExecutor(parts) as pool:
        return f"{scale}\n" + "".join(pool.map(run, range(parts)))


def main():
    options = {word for word in sys.argv[1:] if word.startswith("--")}
    numbers = [int(word) for word in sys.argv[1:] if not word.startswith("--")]
    if options - {"--system", "--record"} or len(numbers) > 3:
        sys.exit(USAGE)
    first, last, scale = numbers + [1, 300, 1][len(numbers):]
    with tempfile.TemporaryDirectory() as folder:
        folder = Path(folder)
        parts = {"Stubs": STUBS, "Scene": SCENE, "main": MAIN}
        for source in SOURCES.glob("*.swift"):
            parts[source.stem] = source.read_text(encoding="utf-8").replace("import DocumentRecords\n", "")
        if "--system" not in options:
            rust = (CRATE / "src/number.rs").read_text(encoding="utf-8")
            parts["Numbers"] = NUMBERS.replace("POWERS", table("POWERS", rust)).replace("PIECES", table("PIECES", rust))
        for name, text in parts.items():
            (folder / f"{name}.swift").write_text(text, encoding="utf-8")
        program = folder / ("answers.exe" if os.name == "nt" else "answers")
        files = sorted(str(file) for file in folder.glob("*.swift"))
        subprocess.run(["swiftc", "-O", "-whole-module-optimization", *files, "-o", str(program)], check=True)
        recorded = folder / "answers.txt"
        recorded.write_text(answers(str(program), first, last, scale), encoding="utf-8", newline="\n")
        if "--record" in options:
            shutil.copy(recorded, RECORDED)
        test = ["cargo", "test", "--release", "--locked", "--test", "swift"]
        sys.exit(subprocess.run(test, cwd=CRATE, env={**os.environ, "SWIFT_ANSWERS": str(recorded)}).returncode)


if __name__ == "__main__":
    main()
