import argparse
import filecmp
import os
import random
import struct
import subprocess
import sys
import time
import zlib
from pathlib import Path
from tempfile import TemporaryDirectory

CRATE = Path(__file__).resolve().parent
ICONS = "packages/DocumentXPC/Sources/DocumentIcons"
EXE = ".exe" if os.name == "nt" else ""

STUBS = r"""import Foundation

struct DocumentImagePreview {
    let data: Data
    let width: Int
    let height: Int
    let size: CGSize
}

enum DocumentLimits {
    static func validDimensions(width: Int, height: Int) -> Bool {
        (1 ... 8192).contains(width) && (1 ... 8192).contains(height)
    }
}

enum LoomWireBytes {
    static func word<T: FixedWidthInteger>(_ data: Data, at offset: Int, as _: T.Type) -> T {
        var value: T = 0
        for index in 0 ..< MemoryLayout<T>.size {
            value |= T(data[offset + index]) << (index * 8)
        }
        return value
    }
}

enum LoomInflater {
    static let table: [UInt32] = (0..<256).map { n in (0..<8).reduce(UInt32(n)) { c, _ in c & 1 == 1 ? 0xedb8_8320 ^ (c >> 1) : c >> 1 } }
    static func crc32(_ bytes: [UInt8], _ range: Range<Int>) -> UInt32 {
        ~range.reduce(~UInt32(0)) { table[Int(($0 ^ UInt32(bytes[$1])) & 255)] ^ ($0 >> 8) }
    }
    static func zlib(_ data: [UInt8], expected: Int) -> [UInt8]? {
        guard data.count >= 7, data[0] == 0x78, data[1] == 1, data[2] == 1 else { return nil }
        let size = Int(data[3]) | Int(data[4]) << 8
        guard size == expected, data[5] == data[3] ^ 255, data[6] == data[4] ^ 255, data.count == 11 + size else { return nil }
        let raw = Array(data[7 ..< 7 + size])
        var a: UInt32 = 1, b: UInt32 = 0
        for v in raw {
            a = (a + UInt32(v)) % 65521
            b = (b + a) % 65521
        }
        let check = (b << 16) | a
        let end = 7 + size
        guard data[end] == UInt8((check >> 24) & 255),
              data[end + 1] == UInt8((check >> 16) & 255),
              data[end + 2] == UInt8((check >> 8) & 255),
              data[end + 3] == UInt8(check & 255) else { return nil }
        return raw
    }
}

"""

MAIN = r"""
func word32(_ bytes: [UInt8], _ at: Int) -> UInt32 {
    UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
}

func word64(_ bytes: [UInt8], _ at: Int) -> UInt64 {
    var value: UInt64 = 0
    for shift in 0 ..< 8 { value |= UInt64(bytes[at + shift]) << (shift * 8) }
    return value
}

func put32(_ out: inout [UInt8], _ value: Int) {
    let v = UInt32(value)
    out.append(contentsOf: [UInt8(v & 255), UInt8((v >> 8) & 255), UInt8((v >> 16) & 255), UInt8((v >> 24) & 255)])
}

let args = CommandLine.arguments
let input = [UInt8](try Data(contentsOf: URL(fileURLWithPath: args[1])))
var output: [UInt8] = []
var at = 0
while at + 29 <= input.count {
    let length = Int(word32(input, at))
    let limit = Int(word32(input, at + 4))
    let mode = input[at + 8]
    let frameRaw = Int(Int32(bitPattern: word32(input, at + 9)))
    let targetW = Double(bitPattern: word64(input, at + 13))
    let targetH = Double(bitPattern: word64(input, at + 21))
    at += 29
    let data = Data(input[at ..< at + length])
    at += length
    guard let icon = PortableIcon(data) else {
        output.append(0)
        continue
    }
    output.append(1)
    put32(&output, icon.count)
    let target: CGSize? = (mode & 1) != 0 ? CGSize(width: targetW, height: targetH) : nil
    let frameIndex: Int? = (mode & 2) != 0 ? frameRaw : nil
    if let picture = icon.preview(fitting: target, pixelLimit: limit, frameIndex: frameIndex) {
        output.append(1)
        put32(&output, picture.width)
        put32(&output, picture.height)
        output.append(contentsOf: picture.data)
    } else {
        output.append(0)
    }
}
try Data(output).write(to: URL(fileURLWithPath: args[2]))
"""


def png_chunk(kind, body):
    return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body) & 0xFFFFFFFF)


def make_png(w, h, rng):
    raw = bytearray()
    for _ in range(h):
        raw.append(0)
        raw.extend(rng.randbytes(w * 4))
    stored = (
        b"\x78\x01\x01"
        + struct.pack("<HH", len(raw), len(raw) ^ 0xFFFF)
        + bytes(raw)
        + struct.pack(">I", zlib.adler32(bytes(raw)) & 0xFFFFFFFF)
    )
    ihdr = png_chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
    return b"\x89PNG\r\n\x1a\n" + ihdr + png_chunk(b"IDAT", stored) + png_chunk(b"IEND", b"")


def make_dib(w, h, depth, rng, header=40, compression=0, alpha_mask=0, with_mask=True, colors=0, zero_alpha=False, srgb=True):
    row = ((w * depth + 31) // 32) * 4
    mask_row = ((w + 31) // 32) * 4
    if header == 40:
        max_colors = (1 << depth) if depth <= 8 else 0
        used = colors if colors > 0 else max_colors
        hdr = struct.pack("<IIIHHIIIIII", 40, w, h * 2, 1, depth, compression, 0, 0, 0, colors, 0)
        palette = rng.randbytes(used * 4) if depth <= 8 else b""
    else:
        hdr = bytearray(header)
        struct.pack_into("<IIIHHIIIIII", hdr, 0, header, w, h * 2, 1, 32, compression, 0, 0, 0, 0, 0)
        if compression == 3:
            struct.pack_into("<IIII", hdr, 40, 0x00FF0000, 0x0000FF00, 0x000000FF, alpha_mask)
        else:
            struct.pack_into("<I", hdr, 52, alpha_mask)
        if srgb:
            struct.pack_into("<I", hdr, 56, 0x73524742)
        if header == 124 and rng.random() < 0.5:
            struct.pack_into("<I", hdr, 108, rng.randrange(1, 5))
        hdr = bytes(hdr)
        palette = b""
        used = 0
    pixels = bytearray(rng.randbytes(row * h))
    if depth <= 8 and colors > 0 and colors < (1 << depth):
        for y in range(h):
            for x in range(w):
                idx = rng.randrange(colors)
                if depth == 8:
                    pixels[y * row + x] = idx
                elif depth == 4:
                    p = y * row + (x >> 1)
                    if x & 1 == 0:
                        pixels[p] = (pixels[p] & 0x0F) | (idx << 4)
                    else:
                        pixels[p] = (pixels[p] & 0xF0) | idx
                else:
                    p = y * row + (x >> 3)
                    bit = 1 << (7 - (x & 7))
                    if idx:
                        pixels[p] |= bit
                    else:
                        pixels[p] &= ~bit
    if depth == 32 and zero_alpha:
        for i in range(3, len(pixels), 4):
            pixels[i] = 0
    mask = rng.randbytes(mask_row * h) if with_mask else b""
    return hdr + palette + bytes(pixels) + mask


def pack_ico(entries):
    count = len(entries)
    offset = 6 + count * 16
    directory = bytearray(struct.pack("<HHH", 0, 1, count))
    payload = bytearray()
    for w, h, depth, data in entries:
        directory += struct.pack("<BBBBHHII", 0 if w == 256 else w, 0 if h == 256 else h, 0, 0, 1, depth, len(data), offset)
        payload += data
        offset += len(data)
    return bytes(directory + payload)


def pack_case(data, limit=1 << 24, target=None, frame_index=None):
    mode = (1 if target is not None else 0) | (2 if frame_index is not None else 0)
    tw, th = target if target is not None else (0.0, 0.0)
    fi = frame_index if frame_index is not None else 0
    return struct.pack("<IIBidd", len(data), limit, mode, fi, tw, th) + data


def curated_cases(rng):
    cases = []
    for depth in (1, 4, 8, 24, 32):
        for w, h in ((1, 1), (3, 2), (7, 5), (9, 4), (16, 16)):
            dib = make_dib(w, h, depth, rng, zero_alpha=(depth == 32 and w == 3))
            cases.append(pack_case(pack_ico([(w, h, depth, dib)])))
    for depth, max_c in ((1, 2), (4, 16), (8, 256)):
        used = max(1, max_c // 2)
        dib = make_dib(5, 3, depth, rng, colors=used)
        cases.append(pack_case(pack_ico([(5, 3, depth, dib)])))
        bad = bytearray(dib)
        pixel_off = 40 + used * 4
        bad[pixel_off] = 0xFF
        cases.append(pack_case(pack_ico([(5, 3, depth, bytes(bad))])))
    for header in (108, 124):
        for comp, amask, wmask, za, srgb in (
            (0, 0, True, False, True),
            (0, 0, True, True, False),
            (0, 0xFF000000, True, True, True),
            (0, 0xFF000000, False, True, True),
            (3, 0, True, False, True),
            (3, 0xFF000000, True, True, False),
            (3, 0xFF000000, False, False, True),
        ):
            dib = make_dib(4, 3, 32, rng, header=header, compression=comp, alpha_mask=amask, with_mask=wmask, zero_alpha=za, srgb=srgb)
            cases.append(pack_case(pack_ico([(4, 3, 32, dib)])))
            if header == 124 and comp == 3 and amask == 0xFF000000 and wmask:
                for off in (0, 4, 8, 12, 14, 16, 32, 40, 44, 48, 52, 55, 56, 112, 116, 120):
                    mut = bytearray(dib)
                    mut[off] ^= 1
                    cases.append(pack_case(pack_ico([(4, 3, 32, bytes(mut))])))
                cases.append(pack_case(pack_ico([(4, 3, 32, dib[:-1])])))
                cases.append(pack_case(pack_ico([(4, 3, 32, dib[:-9])])))
    no_mask_32_zero = make_dib(3, 2, 32, rng, with_mask=False, zero_alpha=True)
    no_mask_32_alpha = make_dib(3, 2, 32, rng, with_mask=False, zero_alpha=False)
    cases.append(pack_case(pack_ico([(3, 2, 32, no_mask_32_zero)])))
    cases.append(pack_case(pack_ico([(3, 2, 32, no_mask_32_alpha)])))
    f1 = (4, 4, 8, make_dib(4, 4, 8, rng))
    f2 = (4, 4, 32, make_dib(4, 4, 32, rng))
    f3 = (4, 4, 32, make_dib(4, 4, 32, rng, header=124, compression=3, alpha_mask=0xFF000000))
    f4 = (8, 6, 24, make_dib(8, 6, 24, rng))
    f5 = (6, 6, 32, make_png(6, 6, rng))
    f6 = (5, 5, 32, make_png(4, 5, rng))
    bad_frame = (3, 3, 16, b"\x28" + b"\x00" * 60)
    multi = pack_ico([f1, bad_frame, f2, f3, f4, f5, f6])
    for target in (None, (3.0, 3.0), (4.0, 4.0), (4.5, 4.0), (6.0, 6.0), (8.0, 6.0), (10.0, 10.0), (0.0, 0.0), (-5.0, -5.0), (float("nan"), 4.0), (float("inf"), 4.0)):
        cases.append(pack_case(multi, target=target))
    for idx in (-1, 0, 1, 2, 3, 4, 5, 6, 7):
        cases.append(pack_case(multi, frame_index=idx))
    cases.append(pack_case(multi, limit=15))
    cases.append(pack_case(multi, limit=16))
    cases.append(pack_case(multi, limit=0))
    standalone_png = make_png(3, 2, rng)
    cases.append(pack_case(standalone_png))
    cases.append(pack_case(standalone_png, frame_index=0))
    cases.append(pack_case(standalone_png, frame_index=1))
    cases.append(pack_case(standalone_png, limit=5))
    cases.append(pack_case(b"not an icon"))
    cases.append(pack_case(b"\x00\x00\x01\x00"))
    cases.append(pack_case(b"\x00\x00\x01\x00\x00\x00"))
    small_ico = pack_ico([(2, 2, 4, make_dib(2, 2, 4, rng))])
    for cut in range(len(small_ico)):
        cases.append(pack_case(small_ico[:cut]))
    overflow_ico = bytearray(pack_ico([(1, 1, 32, make_dib(1, 1, 32, rng))]))
    for off, val in ((14, 0xFFFFFFFF), (18, 0xFFFFFFFF), (18, 6), (14, 39)):
        bad = bytearray(overflow_ico)
        struct.pack_into("<I", bad, off, val)
        cases.append(pack_case(bytes(bad)))
    return cases


def random_case(rng):
    if rng.random() < 0.05:
        w, h = rng.randint(1, 12), rng.randint(1, 12)
        png = bytearray(make_png(w, h, rng))
        if rng.random() < 0.2:
            png = png[: rng.randrange(8, len(png))]
        fi = rng.choice([None, 0, 1, -1])
        return pack_case(bytes(png), limit=rng.choice([1 << 24, w * h - 1, w * h, 0]), frame_index=fi)
    n = rng.randint(1, 6)
    entries = []
    for _ in range(n):
        w = rng.choice([1, 2, 3, 4, 5, 7, 8, 9, 13, 16])
        h = rng.choice([1, 2, 3, 4, 5, 7, 8, 12])
        kind = rng.random()
        if kind < 0.15:
            pw = w if rng.random() < 0.8 else max(1, w - 1)
            data = make_png(pw, h, rng)
            depth = rng.choice([0, 24, 32])
        elif kind < 0.35:
            header = rng.choice([108, 124])
            comp = rng.choice([0, 3])
            amask = rng.choice([0, 0xFF000000])
            wmask = rng.random() < 0.7
            data = make_dib(w, h, 32, rng, header=header, compression=comp, alpha_mask=amask, with_mask=wmask, zero_alpha=rng.random() < 0.3, srgb=rng.random() < 0.5)
            depth = 32
        else:
            depth = rng.choice([1, 4, 8, 24, 32])
            colors = 0 if (depth > 8 or rng.random() < 0.6) else rng.randint(1, 1 << depth)
            wmask = True if depth != 32 else (rng.random() < 0.7)
            data = make_dib(w, h, depth, rng, colors=colors, with_mask=wmask, zero_alpha=(depth == 32 and rng.random() < 0.3))
        if rng.random() < 0.12 and len(data) > 8:
            b = bytearray(data)
            b[rng.randrange(len(b))] ^= 1 << rng.randrange(8)
            data = bytes(b)
        entries.append((w, h, depth, data))
    ico = bytearray(pack_ico(entries))
    damage = rng.random()
    if damage < 0.05 and len(ico) > 6:
        ico = ico[: rng.randrange(4, len(ico))]
    elif damage < 0.10 and len(ico) > 6:
        ico[rng.randrange(4, len(ico))] ^= 1 << rng.randrange(8)
    limit = rng.choice([1 << 24, 1 << 24, 1 << 24, 16, 64, 0])
    sel = rng.random()
    if sel < 0.35:
        return pack_case(bytes(ico), limit=limit, frame_index=rng.randint(-1, n + 1))
    if sel < 0.70:
        return pack_case(bytes(ico), limit=limit, target=(rng.choice([0.0, 2.0, 4.0, 4.5, 8.0, 16.0, 32.0]), rng.choice([0.0, 2.0, 4.0, 8.0, 16.0])))
    return pack_case(bytes(ico), limit=limit)


def has_short_mask(case):
    icon = case[29:]
    if icon[:4] != b"\0\0\1\0" or len(icon) < 6:
        return False
    directory = 6 + struct.unpack_from("<H", icon, 4)[0] * 16
    for at in range(6, directory if directory <= len(icon) else 6, 16):
        w, h = icon[at] or 256, icon[at + 1] or 256
        length, start = struct.unpack_from("<II", icon, at + 8)
        frame = icon[start : start + length]
        if len(frame) < 40 or frame[:4] != b"\x28\0\0\0":
            continue
        depth, used = struct.unpack_from("<H", frame, 14)[0], struct.unpack_from("<I", frame, 32)[0]
        mask = length - 40 - (used or (1 << depth if depth <= 8 else 0)) * 4 - (w * depth + 31) // 32 * 4 * h
        if (w + 7) // 8 * h <= mask < (w + 31) // 32 * 4 * h:
            return True
    return False


def build(folder, icon_rev, png_rev):
    def original(rev, name):
        return subprocess.check_output(["git", "show", f"{rev}:{ICONS}/{name}"], cwd=CRATE, encoding="utf-8")

    def clean(src):
        return "\n".join(line for line in src.splitlines() if not line.startswith("import ")).replace("public ", "")

    ico_src = clean(original(icon_rev, "PortableIcon.swift"))
    png_src = clean(original(png_rev, "PortableIconPNG.swift"))
    (folder / "main.swift").write_text(STUBS + png_src + "\n" + ico_src + MAIN, encoding="utf-8")
    swift = folder / ("swift" + EXE)
    subprocess.run(["swiftc", "-O", "-wmo", folder / "main.swift", "-o", swift], cwd=folder, check=True)
    env = os.environ.copy()
    env["RUSTFLAGS"] = (env.get("RUSTFLAGS", "") + " -C overflow-checks=on").strip()
    subprocess.run(
        [
            "cargo", "build", "--release", "--locked", "--example", "compare_ico",
            "--manifest-path", CRATE.parent / "Cargo.toml",
            "-p", "telegram-png-pixels", "--target-dir", folder / "target",
        ],
        env=env,
        check=True,
    )
    return swift, folder / "target/release/examples" / ("compare_ico" + EXE)


def rss_timer():
    if sys.platform != "linux":
        return []
    timer = ["/usr/bin/time", "-f", "%M"]
    try:
        probe = subprocess.run([*timer, sys.executable, "-I", "-S", "-c", "pass"], capture_output=True)
    except OSError:
        return []
    return timer if probe.returncode == 0 and probe.stderr.strip().isdigit() else []


def bench(folder, swift, rust):
    def peak(samples):
        return f"{max(samples):.2f}" if samples else "n/a"

    timer = rss_timer()
    rng = random.Random(4493)
    workloads = [
        ("16x16 32-bit DIB", pack_ico([(16, 16, 32, make_dib(16, 16, 32, rng))]), 4000),
        ("32x32 8-bit palette", pack_ico([(32, 32, 8, make_dib(32, 32, 8, rng))]), 2000),
        ("64x64 24-bit masked", pack_ico([(64, 64, 24, make_dib(64, 64, 24, rng))]), 1000),
        ("256x256 32-bit alpha", pack_ico([(256, 256, 32, make_dib(256, 256, 32, rng))]), 200),
        ("256x256 32-bit masked", pack_ico([(256, 256, 32, make_dib(256, 256, 32, rng, zero_alpha=True))]), 200),
        ("256x256 4-bit palette", pack_ico([(256, 256, 4, make_dib(256, 256, 4, rng))]), 200),
        ("256x256 1-bit palette", pack_ico([(256, 256, 1, make_dib(256, 256, 1, rng))]), 200),
        (
            "multi-frame (8 sizes, fit 32x32)",
            pack_ico(
                [(s, s, d, make_dib(s, s, d, rng)) for s, d in ((16, 8), (16, 32), (24, 32), (32, 8), (32, 32), (48, 32), (64, 32), (256, 32))]
            ),
            1000,
        ),
        ("4096-entry directory", pack_ico([(16, 16, 32, make_dib(16, 16, 32, rng)) for _ in range(4096)]), 10),
    ]
    print("| Workload | Reps | Swift median ms | Rust median ms | Speedup | Swift peak RSS MiB | Rust peak RSS MiB |")
    print("|---|---:|---:|---:|---:|---:|---:|")
    for label, data, reps in workloads:
        target = (32.0, 32.0) if "fit 32x32" in label else None
        blob = pack_case(data, target=target) * reps
        case_path = folder / "bench.bin"
        case_path.write_bytes(blob)
        s_times, r_times, s_rss, r_rss = [], [], [], []
        for repeat in range(1, 6):
            for binary, times, rsses, outname in ((swift, s_times, s_rss, "bs.out"), (rust, r_times, r_rss, "br.out")):
                output = folder / outname
                output.unlink(missing_ok=True)
                t0 = time.perf_counter()
                proc = subprocess.run([*timer, binary, case_path, output], capture_output=True, text=True, check=True)
                dt = (time.perf_counter() - t0) * 1000.0
                times.append(dt)
                if timer:
                    rsses.append(int(proc.stderr.strip().splitlines()[-1]) / 1024.0)
            filecmp.clear_cache()
            if not filecmp.cmp(folder / "bs.out", folder / "br.out", shallow=False):
                raise SystemExit(f"mismatch on {label}, repeat {repeat}")
        s_med = sorted(s_times)[2]
        r_med = sorted(r_times)[2]
        print(f"| {label} | {reps} | {s_med:.2f} | {r_med:.2f} | {s_med / r_med:.2f}x | {peak(s_rss)} | {peak(r_rss)} |")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--count", type=int, default=20_000)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--revision", default="a1706f7bb3", help="commit with Swift PortableIcon.swift")
    parser.add_argument("--png-revision", default="7c165ed895", help="commit with Swift PortableIconPNG.swift")
    parser.add_argument("--record", type=Path, help="record deterministic curated cases + Swift answers")
    parser.add_argument("--bench", action="store_true", help="run Release benchmarks")
    args = parser.parse_args()
    rng = random.Random(args.seed)
    with TemporaryDirectory() as scratch:
        folder = Path(scratch)
        swift, rust = build(folder, args.revision, args.png_revision)
        curated = curated_cases(random.Random(4493))
        (folder / "curated.in").write_bytes(b"".join(curated))
        for binary, name in ((swift, "cs.out"), (rust, "cr.out")):
            subprocess.run([binary, folder / "curated.in", folder / name], check=True)
        cs, cr = (folder / "cs.out").read_bytes(), (folder / "cr.out").read_bytes()
        if cs != cr:
            at = next((i for i, (x, y) in enumerate(zip(cs, cr)) if x != y), min(len(cs), len(cr)))
            raise SystemExit(f"curated cases differ at byte {at}, lengths {len(cs)} and {len(cr)}")
        if args.record:
            args.record.parent.mkdir(parents=True, exist_ok=True)
            args.record.write_bytes(struct.pack("<I", len(curated)) + b"".join(curated) + cs)
            print(f"recorded {len(curated)} curated cases ({args.record.stat().st_size} bytes) to {args.record}")
        done = frames_ok = 0
        while done < args.count:
            made = (random_case(rng) for _ in range(min(2000, args.count - done)))
            batch = [case for case in made if not has_short_mask(case)]
            (folder / "cases").write_bytes(b"".join(batch))
            for binary, name in ((swift, "swift.out"), (rust, "rust.out")):
                subprocess.run([binary, folder / "cases", folder / name], check=True)
            a, b = (folder / "swift.out").read_bytes(), (folder / "rust.out").read_bytes()
            if a != b:
                at = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
                raise SystemExit(f"batch at case {done}: differs at byte {at}, lengths {len(a)} and {len(b)}")
            pos = 0
            for _ in batch:
                if a[pos]:
                    pos += 5
                    if a[pos]:
                        w, h = struct.unpack_from("<II", a, pos + 1)
                        pos += 9 + w * h * 4
                        frames_ok += 1
                    else:
                        pos += 1
                else:
                    pos += 1
            done += len(batch)
        print(f"{len(curated)} curated + {done} random files: {frames_ok} decoded and {done - frames_ok} refused as in Swift, no difference")
        if args.bench:
            bench(folder, swift, rust)


if __name__ == "__main__":
    main()
