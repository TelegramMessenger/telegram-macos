import argparse
import os
import random
import struct
import subprocess
import zlib
from pathlib import Path
from tempfile import TemporaryDirectory

CRATE = Path(__file__).resolve().parent
ICONS = "packages/DocumentXPC/Sources/DocumentIcons"
EXE = ".exe" if os.name == "nt" else ""
CHANNELS = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}
DEPTHS = {0: (1, 2, 4, 8, 16), 2: (8, 16), 3: (1, 2, 4, 8), 4: (8, 16), 6: (8, 16)}
ADAM7 = [(0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4), (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2)]

STUBS = r"""import Foundation

enum LoomInflater {
    static let table: [UInt32] = (0..<256).map { n in (0..<8).reduce(UInt32(n)) { c, _ in c & 1 == 1 ? 0xedb8_8320 ^ (c >> 1) : c >> 1 } }
    static func crc32(_ bytes: [UInt8], _ range: Range<Int>) -> UInt32 {
        ~range.reduce(~UInt32(0)) { table[Int(($0 ^ UInt32(bytes[$1])) & 255)] ^ ($0 >> 8) }
    }
    static func zlib(_ data: [UInt8], expected: Int) -> [UInt8]? {
        guard data.count >= 7, data[0] == 0x78, data[1] == 1, data[2] == 1 else { return nil }
        let size = Int(data[3]) | Int(data[4]) << 8
        guard size == expected, data[5] == ~data[3], data[6] == ~data[4], data.count - 7 >= expected else { return nil }
        return Array(data[7 ..< 7 + expected])
    }
}

enum DocumentLimits {
    static func validDimensions(width: Int, height: Int) -> Bool { width > 0 && height > 0 && width <= 8192 && height <= 8192 }
}

struct DocumentImagePreview {
    let data: Data
    let width, height: Int
    let size: CGSize
}
"""

MAIN = r"""
let arguments = CommandLine.arguments
let cases = [UInt8](try Data(contentsOf: URL(fileURLWithPath: arguments[1])))
var output = Data()
var position = 0
func word(_ at: Int) -> Int { (0..<4).reduce(0) { $0 | Int(cases[at + $1]) << (8 * $1) } }
while position + 8 <= cases.count {
    let length = word(position), limit = word(position + 4)
    let file = Array(cases[position + 8 ..< position + 8 + length])
    position += 8 + length
    if let picture = IconPNG(file, pixelLimit: limit)?.preview(nil) {
        output.append(1)
        for value in [picture.width, picture.height] { withUnsafeBytes(of: UInt32(value).littleEndian) { output.append(contentsOf: $0) } }
        output.append(picture.data)
    } else {
        output.append(0)
    }
}
try output.write(to: URL(fileURLWithPath: arguments[2]))
"""


def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))


def case(rng):
    color = rng.choice([0, 2, 3, 4, 6])
    depth = rng.choice(DEPTHS[color])
    interlaced = rng.random() < 0.3
    width = rng.choice([rng.randint(1, 9), rng.randint(1, 70)])
    height = rng.choice([rng.randint(1, 9), rng.randint(1, 40)])
    raw = bytearray()
    for x, y, dx, dy in ADAM7 if interlaced else [(0, 0, 1, 1)]:
        if x >= width or y >= height:
            continue
        columns, rows = (width - x + dx - 1) // dx, (height - y + dy - 1) // dy
        length = (columns * CHANNELS[color] * depth + 7) // 8
        style = rng.random()
        for _ in range(rows):
            raw.append(5 if rng.random() < 0.002 else rng.randrange(5))
            if style < 0.4:
                raw.extend(rng.choice(b"\x00\x01\x02\xfe\xff\x80") for _ in range(length))
            else:
                raw.extend(rng.randbytes(length))
    stored = b"\x78\x01\x01" + struct.pack("<HH", len(raw), len(raw) ^ 0xffff) + bytes(raw) + struct.pack(">I", zlib.adler32(bytes(raw)))
    chunks = [chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, depth, color, 0, 0, int(interlaced)))]
    if color == 3 or color in (2, 6) and rng.random() < 0.1:
        entries = min(256, 1 << depth)
        if rng.random() < 0.3:
            entries = rng.randint(1, entries)
        chunks.append(chunk(b"PLTE", rng.randbytes(entries * 3)))
    if color in (0, 2, 3) and rng.random() < 0.35:
        if color == 3:
            chunks.append(chunk(b"tRNS", rng.randbytes(rng.randint(1, min(256, 1 << depth)))))
        else:
            chunks.append(chunk(b"tRNS", b"".join(struct.pack(">H", rng.randrange(min(3, 1 << depth))) for _ in range(CHANNELS[color]))))
    cut = rng.randint(0, len(stored)) if rng.random() < 0.2 else len(stored)
    chunks += [chunk(b"IDAT", stored[:cut])] + ([chunk(b"IDAT", stored[cut:])] if cut < len(stored) else [])
    chunks.append(chunk(b"IEND", b""))
    damage = rng.random()
    if 0.08 <= damage < 0.12:
        chunks.insert(rng.randrange(1, len(chunks)), chunks[rng.randrange(len(chunks))])
    file = bytearray(b"\x89PNG\r\n\x1a\n" + b"".join(chunks))
    if damage < 0.04:
        file = file[: rng.randrange(8, len(file))]
    elif damage < 0.08:
        file[rng.randrange(8, len(file))] ^= 1 << rng.randrange(8)
    limit = width * height - 1 if rng.random() < 0.02 else 1 << 24
    return struct.pack("<II", len(file), limit) + bytes(file)


def build(folder, revision):
    def original(name):
        return subprocess.check_output(["git", "show", f"{revision}:{ICONS}/{name}"], cwd=CRATE, encoding="utf-8")

    source = original("PortableIconPNG.swift")
    source = "\n".join(line for line in source.splitlines() if not line.startswith("import ")).replace("public ", "")
    other = original("PortableIcon.swift")
    start = other.index("struct IconPixels")
    pixels = other[start : other.index("\n}\n", start) + 3]
    (folder / "main.swift").write_text(STUBS + source + "\n" + pixels + MAIN, encoding="utf-8")
    swift = folder / ("swift" + EXE)
    subprocess.run(["swiftc", "-O", "-wmo", folder / "main.swift", "-o", swift], cwd=folder, check=True)
    env = os.environ.copy()
    env["RUSTFLAGS"] = (env.get("RUSTFLAGS", "") + " -C overflow-checks=on").strip()
    subprocess.run(
        ["cargo", "build", "--release", "--locked", "--example", "compare", "--manifest-path", CRATE.parent / "Cargo.toml",
         "-p", "telegram-png-pixels", "--target-dir", folder / "target"],
        env=env, check=True,
    )
    return swift, folder / "target/release/examples" / ("compare" + EXE)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--count", type=int, default=100_000)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--revision", default="7c165ed895", help="commit with the Swift PNG reader")
    args = parser.parse_args()
    if args.count <= 0:
        parser.error("--count must be positive")
    rng = random.Random(args.seed)
    with TemporaryDirectory() as scratch:
        folder = Path(scratch)
        swift, rust = build(folder, args.revision)
        done = pictures = 0
        while done < args.count:
            cases = [case(rng) for _ in range(min(5000, args.count - done))]
            (folder / "cases").write_bytes(b"".join(cases))
            for binary, name in ((swift, "swift.out"), (rust, "rust.out")):
                subprocess.run([binary, folder / "cases", folder / name], check=True)
            a, b = (folder / "swift.out").read_bytes(), (folder / "rust.out").read_bytes()
            if a != b:
                at = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
                raise SystemExit(f"batch at case {done}: differs at byte {at}, lengths {len(a)} and {len(b)}")
            position = 0
            for _ in cases:
                if a[position]:
                    width, height = struct.unpack_from("<II", a, position + 1)
                    position += 9 + width * height * 4
                    pictures += 1
                else:
                    position += 1
            if position != len(a):
                raise SystemExit(f"batch at case {done}: replies take {position} bytes, but there are {len(a)}")
            done += len(cases)
        print(f"{done} files: {pictures} pictures and {done - pictures} refusals as in Swift, no difference")


if __name__ == "__main__":
    main()
