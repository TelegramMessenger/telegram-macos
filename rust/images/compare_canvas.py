import argparse
import os
import random
import struct
import subprocess
import sys
from pathlib import Path

parser = argparse.ArgumentParser(description="Compose the same tiles with the Swift canvas and with the crate, byte for byte.")
parser.add_argument("out", type=Path, help="directory for build products and the inputs")
parser.add_argument("--count", type=int, default=20_000, help="number of random pictures")
parser.add_argument("--seed", type=int, default=1)
args = parser.parse_args()
if args.count <= 0:
    parser.error("--count must be positive")
out = args.out.resolve()
out.mkdir(parents=True, exist_ok=True)
crate = Path(__file__).resolve().parent
sources = crate.parents[1] / "packages/ImageDecodeXPC/Sources"
sys.path.insert(0, str(crate))
from compare_canvas_inputs import Item, Writer, auxiliary, grid, number, size_property

ROW = """
public protocol RowPicture {
    var width: Int { get }
    var height: Int { get }
    var orientation: Int { get }
    var hasAlpha: Bool { get }
    var bufferBytes: Int { get }
    var correctedSize: (width: Double, height: Double)? { get }
}
public extension RowPicture { var correctedSize: (width: Double, height: Double)? { nil } }
"""

DRIVER = r'''
import Foundation
import ImageDecodeTIFF
import ImageDecodeValidation

var output = Data()
func put(_ value: Int) { var number = UInt32(truncatingIfNeeded: value).littleEndian; withUnsafeBytes(of: &number) { output.append(contentsOf: $0) } }
func put(_ bytes: [UInt8]) { put(bytes.count); output.append(contentsOf: bytes) }

struct Random {
    var state: UInt64
    mutating func next(_ count: Int) -> Int {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Int(state >> 33) % count
    }
    mutating func bytes(_ count: Int) -> [UInt8] {
        let base = next(256), spread = [1, 4, 256][next(3)]
        return (0 ..< count).map { _ in UInt8(truncatingIfNeeded: next(40) == 0 ? [0, 255, 16, 128, 235][next(5)] : base + next(spread)) }
    }
}

let input = [UInt8](FileHandle.standardInput.readDataToEndOfFile())
var at = 0
func number() -> Int { defer { at += 4 }; return (0 ..< 4).reduce(0) { $0 | Int(input[at + $1]) << (8 * $1) } }
while at < input.count {
    let seed = number(), wantedWidth = number(), wantedHeight = number(), turned = number() != 0
    let length = number()
    let bytes = Array(input[at ..< at + length])
    at += length
    guard let picture = HEIFPicture(bytes) else { put(0); continue }
    put(1)
    for value in [picture.area.x, picture.area.y, picture.area.width, picture.area.height] { put(value) }
    func describe(_ layer: HEIFPicture.Layer) {
        for value in [layer.cell.width, layer.cell.height, layer.columns] { put(value) }
        put(layer.color.matrix.map { $0 + 1 } ?? 0)
        put(layer.color.isFullRange.map { $0 ? 2 : 1 } ?? 0)
    }
    describe(picture.colour)
    put(picture.alpha == nil ? 0 : 1)
    if let alpha = picture.alpha { describe(alpha) }
    put(picture.orientation)
    switch picture.colorSpace {
    case .sRGB: put(0)
    case .displayP3: put(1)
    case let .profile(data): put(2); put([UInt8](data))
    }
    let width = 1 + wantedWidth % picture.area.width, height = 1 + wantedHeight % picture.area.height
    let targetWidth = wantedWidth % 4 == 0 ? picture.area.width : width, targetHeight = wantedHeight % 4 == 0 ? picture.area.height : height
    put(targetWidth)
    put(targetHeight)
    put(turned ? 1 : 0)
    var random = Random(state: UInt64(seed)), tiles = Data(), count = 0
    let pixels = picture.premultipliedBGRA(width: targetWidth, height: targetHeight, isTurned: turned, isCancelled: { false }) { tile in
        let width = tile.width, height = tile.height, kind = random.next(5)
        var chromaWidth = kind == 2 || kind == 3 ? width : (width + 1) / 2
        let chromaHeight = kind == 0 || kind == 4 ? (height + 1) / 2 : height
        if random.next(200) == 0 { chromaWidth += 1 }
        let gray = kind == 4 && random.next(3) == 0
        let luma = random.bytes(width * height + (random.next(300) == 0 ? 1 : 0))
        let blue = gray ? [] : random.bytes(chromaWidth * chromaHeight)
        let red = gray ? [] : random.bytes(chromaWidth * chromaHeight)
        let matrix = random.next(12), full = random.next(2) == 0
        let saved = output
        output = tiles
        for value in [width, height, chromaWidth, chromaHeight, matrix, full ? 1 : 0] { put(value) }
        put(luma); put(blue); put(red)
        tiles = output
        output = saved
        count += 1
        return HEIFPlanes(width: width, height: height, chromaWidth: chromaWidth, chromaHeight: chromaHeight, luma: luma, blue: blue, red: red, matrix: matrix, isFullRange: full)
    }
    put(count)
    output.append(tiles)
    if let pixels { put(1); put(pixels) } else { put(0) }
}
FileHandle.standardOutput.write(output)
'''

rng = random.Random(args.seed)


def fixed(value):
    return struct.pack(">i", int(value * 65536))


def icc():
    gamma = rng.choice([1.0, 1.8, 2.2, 2.4])
    curve = rng.choice([
        b"curv" + bytes(4) + number(0, 4),
        b"curv" + bytes(4) + number(1, 4) + number(int(gamma * 256), 2),
        b"curv" + bytes(4) + number(9, 4) + b"".join(number(int(65535 * (i / 8) ** gamma), 2) for i in range(9)),
        b"para" + bytes(4) + number(0, 2) + bytes(2) + fixed(gamma),
    ])
    lights = [(0.436, 0.222, 0.014), (0.385, 0.717, 0.097), (0.143, 0.061, 0.714)]
    if rng.random() < 0.7:
        lights = [tuple(value * rng.uniform(0.5, 1.4) for value in light) for light in lights]
    tags = [(name, b"XYZ " + bytes(4) + b"".join(map(fixed, light))) for name, light in zip((b"rXYZ", b"gXYZ", b"bXYZ"), lights)]
    tags += [(name, curve) for name in (b"rTRC", b"gTRC", b"bTRC")]
    start = 132 + 12 * len(tags)
    table, body = b"", b""
    for name, data in tags:
        table += name + number(start + len(body), 4) + number(len(data), 4)
        body += data + bytes(-len(data) % 4)
    size = start + len(body)
    header = bytearray(128)
    header[0:4], header[16:20], header[20:24], header[36:40] = number(size, 4), b"RGB ", b"XYZ ", b"acsp"
    profile = bytearray(header + number(len(tags), 4) + table + body)
    if rng.random() < 0.1:
        profile[rng.randrange(len(profile))] = rng.randrange(256)
    return bytes(profile)


def colour_properties():
    found = []
    if rng.random() < 0.6:
        found.append(("colr", b"nclx" + number(rng.choice([1, 2, 9, 12, 12]), 2) + number(13, 2)
                      + number(rng.choice([0, 1, 2, 4, 6, 7, 9, 10, 11]), 2) + bytes([rng.choice([0, 0x80])])))
    if rng.random() < 0.25:
        found.append(("colr", b"prof" + icc()))
    return found


def attach(writer, items, properties):
    for prop in properties:
        writer.properties.append(prop)
        for index in items:
            writer.items[index].properties.append(len(writer.properties))


def layer(writer, hidden, side):
    columns, rows = rng.choice([1, 1, 2, 3, 5]), rng.choice([1, 1, 2, 3, 4])
    cell_width, cell_height = side()
    width = columns * cell_width - (rng.randrange(cell_width) if rng.random() < 0.6 else 0)
    height = rows * cell_height - (rng.randrange(cell_height) if rng.random() < 0.6 else 0)
    return columns, rows, cell_width, cell_height, width, height


def picture():
    side = lambda: (rng.choice([1, 2, 3, 7, 8, 15, 16, 17, 33]), rng.choice([1, 2, 3, 7, 8, 16, 31, 64, 65]))
    writer = Writer()
    columns, rows, cell_width, cell_height, width, height = layer(writer, True, side)
    cell = len(writer.properties) + 1
    writer.properties = [size_property(cell_width, cell_height), ("hvcC", bytes([1] * 23)), size_property(width, height)]
    writer.items = [Item(properties=[1, 2], hidden=True) for _ in range(columns * rows)]
    writer.items.append(Item(kind="grid", data=grid(columns, rows, width, height), properties=[3], in_data=True))
    writer.primary = len(writer.items)
    writer.references = [("dimg", writer.primary, list(range(1, columns * rows + 1)))]
    colours = colour_properties()
    attach(writer, range(len(writer.items)), colours)
    primary = writer.primary - 1
    transforms = []
    if rng.random() < 0.3:
        crop_width, crop_height = rng.randrange(1, width + 1), rng.randrange(1, height + 1)
        across, down = width - crop_width, height - crop_height
        offset_x, offset_y = rng.randrange(-across, across + 1), rng.randrange(-down, down + 1)
        transforms.append(("clap", b"".join(number(value & 0xFFFFFFFF, 4) for value in
                                            (crop_width, 1, crop_height, 1, offset_x, 2, offset_y, 2))))
    if rng.random() < 0.5:
        transforms.append(("irot", bytes([rng.randrange(4)])))
    if rng.random() < 0.4:
        transforms.append(("imir", bytes([rng.randrange(2)])))
    attach(writer, [primary], transforms)
    if rng.random() < 0.35:
        inner_width, inner_height = rng.choice([1, 2, 5, 8, 16, 40]), rng.choice([1, 3, 8, 17, 64])
        inner_columns, inner_rows = -(-width // inner_width), -(-height // inner_height)
        if inner_columns * inner_rows <= 40:
            writer.properties.append(size_property(inner_width, inner_height))
            small = len(writer.properties)
            first = len(writer.items)
            writer.items += [Item(properties=[small, 2], hidden=True) for _ in range(inner_columns * inner_rows)]
            writer.properties.append(auxiliary("urn:mpeg:hevc:2015:auxid:1"))
            mark = len(writer.properties)
            writer.items.append(Item(kind="grid", data=grid(inner_columns, inner_rows, width, height), properties=[3, mark],
                                     in_data=True, hidden=True))
            alpha = len(writer.items)
            writer.references.append(("dimg", alpha, list(range(first + 1, alpha))))
            writer.references.append(("auxl", alpha, [writer.primary]))
            if rng.random() < 0.3:
                attach(writer, range(first, alpha), [("colr", b"nclx" + number(1, 2) * 2 + number(6, 2) + bytes([rng.choice([0, 0x80])]))])
    return writer.written()


def large():
    for columns, rows, side, size in [(8, 6, 512, (4032, 3024)), (3, 3, 512, (1500, 1111)), (1, 1, 2048, (2047, 2047))]:
        for quarters in range(4):
            writer = Writer.tiles(columns, rows, *size, side=side)
            attach(writer, [len(writer.items) - 1], [("irot", bytes([quarters])), ("imir", bytes([quarters % 2]))])
            attach(writer, range(len(writer.items)), [("colr", b"nclx" + number(12, 2) + number(13, 2) + number(6, 2) + b"\x80")])
            yield writer.written()


def case(data):
    words = (rng.randrange(1 << 31), rng.randrange(1 << 31), rng.randrange(1 << 31), rng.randrange(2), len(data))
    return struct.pack("<5I", *words) + data


compiler = os.environ.get("SWIFTC", "swiftc")
library = [compiler, "-O", "-wmo", "-parse-as-library", "-emit-library", "-static", "-emit-module",
           "-module-cache-path", out / "modules"]
(out / "row.swift").write_text(ROW)
(out / "main.swift").write_text(DRIVER)
tiff = sources / "ImageDecodeTIFF"
subprocess.run([*library, "-module-name", "ImageDecodeValidation", *sorted((sources / "ImageDecodeValidation").glob("*.swift"))],
               check=True, cwd=out)
subprocess.run([*library, "-module-name", "ImageDecodeTIFF", "-I", out, out / "row.swift",
                *[tiff / f"TIFF{name}.swift" for name in ("Scaler", "Profile", "ColorTable", "Lab", "CMYK")]], check=True, cwd=out)
swift = out / "swift-canvas"
subprocess.run([compiler, "-O", "-wmo", "-module-cache-path", out / "modules", "-I", out, out / "main.swift",
                *sorted((sources / "ImageDecodeHEIF").glob("*.swift")), "-L", out, "-lImageDecodeTIFF", "-lImageDecodeValidation",
                "-o", swift], check=True, cwd=out)
env = dict(os.environ, CARGO_TARGET_DIR=str(out / "target"), RUSTFLAGS="-C overflow-checks=on")
subprocess.run(["cargo", "build", "--release", "--offline", "--manifest-path", crate / "Cargo.toml", "--example", "canvas"],
               env=env, check=True)
rust = out / "target/release/examples/canvas"

total = failures = skipped = compared = 0
batches = [[case(data) for data in large()]]
batches += [[case(picture()) for _ in range(min(1000, args.count - start))] for start in range(0, args.count, 1000)]
for batch in batches:
    data = b"".join(batch)
    answers = subprocess.run([swift], input=data, stdout=subprocess.PIPE, check=True).stdout
    report = subprocess.run([rust], input=answers, stdout=subprocess.PIPE, check=True).stdout.decode().split()
    checked, refused, unread, size, different = map(int, report)
    assert checked + unread == len(batch), (checked, unread, len(batch))
    if checked == 0:
        raise SystemExit(f"Swift read none of the {len(batch)} pictures of a batch, nothing was compared")
    total, failures, skipped, compared = total + checked, failures + refused, skipped + unread, compared + size
    if different:
        (out / "difference.bin").write_bytes(data)
        raise SystemExit(f"{different} of {len(batch)} pictures differ, inputs in {out / 'difference.bin'}")
print(f"{total} pictures ({failures} refused by both, {skipped} not read), {compared} bytes of pixels, 0 differences")
