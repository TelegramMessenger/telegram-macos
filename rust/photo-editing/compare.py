import argparse
import os
import random
import re
import statistics
import struct
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

CRATE = Path(__file__).resolve().parent
ROOT = CRATE.parents[1]
PHOTO_CUT_SRC = ROOT / "packages/ImageCanvasUI/Sources/PhotoEditing/PhotoCut.swift"
EXE = ".exe" if os.name == "nt" else ""
THREADS = (0, 1, 3, 7)

INT64_MIN = -(1 << 63)
INT64_MAX = (1 << 63) - 1

EDGE_F64 = [
    0.0, -0.0, 1.0, -1.0, 0.5, -0.5, 0.25, 1.2, 0.4, 0.6, 0.2, 2.0, 3.0, 3.1,
    10.0, 100.0, 300.0, -30.0, 1e-300, 1e300, 1e308, -1e308,
    float(1 << 63), float(-(1 << 63)), float("inf"), float("-inf"), float("nan"),
]

SWIFT_DRIVER = r"""import Foundation

struct Reader {
    let bytes: [UInt8]
    var pos = 0

    mutating func u8() -> UInt8 {
        let v = bytes[pos]
        pos += 1
        return v
    }

    mutating func bool() -> Bool { u8() != 0 }

    mutating func u32() -> UInt32 {
        let v = UInt32(bytes[pos])
            | (UInt32(bytes[pos + 1]) << 8)
            | (UInt32(bytes[pos + 2]) << 16)
            | (UInt32(bytes[pos + 3]) << 24)
        pos += 4
        return v
    }

    mutating func u64() -> UInt64 {
        let lo = UInt64(u32())
        let hi = UInt64(u32())
        return lo | (hi << 32)
    }

    mutating func i64() -> Int64 { Int64(bitPattern: u64()) }
    mutating func f64() -> Double { Double(bitPattern: u64()) }

    mutating func slice(_ count: Int) -> [UInt8] {
        let out = Array(bytes[pos ..< pos + count])
        pos += count
        return out
    }
}

struct Writer {
    var bytes: [UInt8] = []

    mutating func u8(_ v: UInt8) { bytes.append(v) }

    mutating func u32(_ v: UInt32) {
        bytes.append(UInt8(v & 0xFF))
        bytes.append(UInt8((v >> 8) & 0xFF))
        bytes.append(UInt8((v >> 16) & 0xFF))
        bytes.append(UInt8((v >> 24) & 0xFF))
    }

    mutating func u64(_ v: UInt64) {
        u32(UInt32(v & 0xFFFF_FFFF))
        u32(UInt32(v >> 32))
    }

    mutating func i64(_ v: Int64) { u64(UInt64(bitPattern: v)) }
    mutating func f64Bits(_ v: Double) { u64(v.isNaN ? 0x7ff8_0000_0000_0000 : v.bitPattern) }
    mutating func raw(_ slice: [UInt8]) { bytes.append(contentsOf: slice) }
}

func decodeTurn(_ b: UInt8) -> PhotoCut.Turn? {
    switch b {
    case 1: return .right
    case 2: return .down
    case 3: return .left
    default: return nil
    }
}

func runCases(inputPath: String, outputPath: String) throws {
    let data = try Data(contentsOf: URL(fileURLWithPath: inputPath))
    var r = Reader(bytes: [UInt8](data))
    var w = Writer()
    w.bytes.reserveCapacity(data.count * 2)
    let count = Int(r.u32())
    w.u32(UInt32(count))
    for _ in 0 ..< count {
        let tag = r.u8()
        w.u8(tag)
        switch tag {
        case 0:
            let width = Int(r.i64()), height = Int(r.i64())
            let turn = decodeTurn(r.u8())
            let mirrored = r.bool()
            let hasCrop = r.bool()
            let crop: CGRect? = hasCrop ? NSMakeRect(r.f64(), r.f64(), r.f64(), r.f64()) : nil
            let source = r.slice(Int(r.u32()))
            if let cut = PhotoCut(width: width, height: height, turn: turn, isMirrored: mirrored, crop: crop) {
                w.u8(1)
                w.i64(Int64(cut.columns))
                w.i64(Int64(cut.rows))
                let fs = cut.fullSize
                w.f64Bits(Double(fs.width))
                w.f64Bits(Double(fs.height))
                let t = cut.transform
                w.f64Bits(Double(t.m11))
                w.f64Bits(Double(t.m12))
                w.f64Bits(Double(t.m21))
                w.f64Bits(Double(t.m22))
                w.f64Bits(Double(t.tX))
                w.f64Bits(Double(t.tY))
                let fr = cut.frame
                w.f64Bits(Double(fr.origin.x))
                w.f64Bits(Double(fr.origin.y))
                w.f64Bits(Double(fr.size.width))
                w.f64Bits(Double(fr.size.height))
                if let out = cut.pixels(source) {
                    w.u8(1)
                    w.u32(UInt32(out.count))
                    w.raw(out)
                } else {
                    w.u8(0)
                }
            } else {
                w.u8(0)
            }
        case 1:
            let sel = NSMakeRect(r.f64(), r.f64(), r.f64(), r.f64())
            let from = NSMakeSize(r.f64(), r.f64())
            let to = NSMakeSize(r.f64(), r.f64())
            if let cropped = PhotoCut.crop(sel, from: from, to: to) {
                w.u8(1)
                w.f64Bits(Double(cropped.origin.x))
                w.f64Bits(Double(cropped.origin.y))
                w.f64Bits(Double(cropped.size.width))
                w.f64Bits(Double(cropped.size.height))
            } else {
                w.u8(0)
            }
        default:
            fatalError("unknown tag")
        }
    }
    try Data(w.bytes).write(to: URL(fileURLWithPath: outputPath))
}

func fingerprint(_ bytes: [UInt8]) -> UInt64 {
    bytes.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }
}

func makeImage(_ w: Int, _ h: Int) -> [UInt8] {
    let total = w * h * 4
    var out = [UInt8](repeating: 0, count: total)
    for i in 0 ..< total {
        out[i] = UInt8((i &* 31 &+ 7) & 0xFF)
    }
    return out
}

func bench(_ kind: String, _ rounds: Int) {
    let w: Int, h: Int, turn: PhotoCut.Turn?, mirrored: Bool, crop: CGRect?
    switch kind {
    case "cut_4k_none": (w, h, turn, mirrored, crop) = (3840, 2160, nil, false, nil)
    case "cut_4k_right": (w, h, turn, mirrored, crop) = (3840, 2160, .right, false, nil)
    case "cut_4k_left_mirror": (w, h, turn, mirrored, crop) = (3840, 2160, .left, true, nil)
    case "cut_4k_down": (w, h, turn, mirrored, crop) = (3840, 2160, .down, false, nil)
    case "cut_12mp_right_crop": (w, h, turn, mirrored, crop) = (4000, 3000, .right, false, NSMakeRect(300, 400, 2400, 3200))
    default: fatalError("unknown bench")
    }
    let source = makeImage(w, h)
    let cut = PhotoCut(width: w, height: h, turn: turn, isMirrored: mirrored, crop: crop)!
    var acc: UInt64 = 0
    var last: [UInt8] = []
    let start = DispatchTime.now().uptimeNanoseconds
    for _ in 0 ..< rounds {
        let out = cut.pixels(source)!
        acc &+= UInt64(out[0]) ^ UInt64(out[out.count - 1])
        last = out
    }
    let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    acc ^= fingerprint(last)
    print(String(format: "%.3f %016llx", ms, acc))
}

let args = Array(CommandLine.arguments.dropFirst())
if args.count == 3 && args[0] == "cases" {
    try runCases(inputPath: args[1], outputPath: args[2])
} else if args.count == 3 && args[0] == "bench" {
    bench(args[1], Int(args[2])!)
} else {
    fatalError("usage: cases IN OUT | bench KIND ROUNDS")
}
"""


def run(command, cwd, env=None):
    return subprocess.run(
        [str(word) for word in command],
        cwd=cwd,
        env=env,
        check=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )


def build(folder, overflow_checks):
    swift_main = folder / "main.swift"
    swift_main.write_text(SWIFT_DRIVER, encoding="utf-8")
    swift_bin = folder / ("swift_driver" + EXE)
    run(
        ["swiftc", "-O", "-wmo", "-num-threads", "4", swift_main, PHOTO_CUT_SRC, "-o", swift_bin],
        cwd=folder,
    )
    target = folder / ("target_checked" if overflow_checks else "target_release")
    env = os.environ.copy()
    if overflow_checks:
        existing = env.get("RUSTFLAGS", "")
        env["RUSTFLAGS"] = (existing + " -C overflow-checks=on").strip()
    run(
        [
            "cargo", "build", "--release", "--locked", "-j", "4",
            "--example", "compare", "--manifest-path", ROOT / "rust/Cargo.toml",
            "-p", "telegram-photo-editing", "--target-dir", target,
        ],
        cwd=folder,
        env=env,
    )
    return swift_bin, target / "release/examples" / ("compare" + EXE)


def generate_batch(rng, count, include_edges):
    buf = bytearray()
    cases = 0

    def add(raw):
        nonlocal cases
        buf.extend(raw)
        cases += 1

    if include_edges:
        for w, h in [(1, 1), (3, 2), (5, 3), (31, 33), (32, 32), (33, 31), (65, 35)]:
            px = bytes((i * 19 + 3) & 0xFF for i in range(w * h * 4))
            for turn in range(4):
                for mirrored in (False, True):
                    add(struct.pack("<BqqB??I", 0, w, h, turn, mirrored, False, len(px)) + px)
                    full_c, full_r = (h, w) if turn in (1, 3) else (w, h)
                    if full_c >= 2 and full_r >= 2:
                        add(struct.pack("<BqqB??ddddI", 0, w, h, turn, mirrored, True, 0.5, 0.2, float(full_c - 1), float(full_r - 1), len(px)) + px)
        for w, h in [(0, 1), (1, 0), (-1, -1), (INT64_MAX, 1), (INT64_MAX // 4, 2), (INT64_MIN, 1)]:
            add(struct.pack("<BqqB??I", 0, w, h, 0, False, False, 0))
        for crop in [
            (2.0, 0.0, 2.0, 2.0), (0.0, 1.0, 1.0, 2.0), (-1.0, 0.0, 2.0, 2.0),
            (0.0, -0.1, 1.0, 1.0), (0.0, 0.0, 0.0, 1.0), (0.0, 0.0, 3.1, 1.0),
            (0.0, 0.0, 0.0, 0.0), (float("inf"), float("inf"), 0.0, 0.0),
            (float("nan"), 0.0, 1.0, 1.0), (0.0, 0.0, float("nan"), 1.0),
            (0.0, 0.0, float("inf"), 1.0), (1e300, 0.0, 1.0, 1.0),
            (2.0, 2.0, -1.5, -1.5), (-0.0, -0.0, 1.0, 1.0),
        ]:
            for turn in range(4):
                add(struct.pack("<BqqB??ddddI", 0, 2, 2, turn, False, True, *crop, 16) + bytes(16))
        for sel in [
            (30.0, 20.0, 150.0, 100.0), (-30.0, 150.0, 100.0, 100.0),
            (180.0, 120.0, -150.0, -100.0), (-0.0, -0.0, 10.0, 10.0),
            (0.0, 0.0, 0.0, 0.0), (float("inf"), float("inf"), 0.0, 0.0),
            (float("-inf"), float("-inf"), float("inf"), float("inf")),
            (300.0, 0.0, 10.0, 10.0), (0.0, 0.0, float("nan"), 1.0),
        ]:
            add(struct.pack("<Bdddddddd", 1, *sel, 300.0, 200.0, 600.0, 800.0))
        add(struct.pack("<Bdddddddd", 1, 0.0, 0.0, 1.0, 1.0, 1e-300, 1.0, 1e300, 1.0))

    for _ in range(count):
        if rng.random() < 0.55:
            if rng.random() < 0.15:
                w = rng.choice([-5, 0, 1, INT64_MAX, INT64_MAX // 4, INT64_MIN])
                h = rng.choice([-5, 0, 1, 2, INT64_MAX])
                turn = rng.randint(0, 3)
                mirrored = rng.choice([False, True])
                add(struct.pack("<BqqB??I", 0, w, h, turn, mirrored, False, 0))
            else:
                w = rng.randint(1, 10)
                h = rng.randint(1, 10)
                turn = rng.randint(0, 3)
                mirrored = rng.choice([False, True])
                has_crop = rng.random() < 0.75
                full_c, full_r = (h, w) if turn in (1, 3) else (w, h)
                px_len = w * h * 4 if rng.random() < 0.85 else rng.choice([0, max(0, w * h * 4 - 4), w * h * 4 + 4])
                px = rng.randbytes(px_len) if hasattr(rng, "randbytes") else bytes(rng.getrandbits(8) for _ in range(px_len))
                if has_crop:
                    if rng.random() < 0.25:
                        crop = [rng.choice(EDGE_F64) for _ in range(4)]
                    else:
                        crop = [
                            rng.uniform(-1.0, full_c + 1.0),
                            rng.uniform(-1.0, full_r + 1.0),
                            rng.uniform(-full_c, full_c + 1.0),
                            rng.uniform(-full_r, full_r + 1.0),
                        ]
                    add(struct.pack("<BqqB??ddddI", 0, w, h, turn, mirrored, True, *crop, px_len) + px)
                else:
                    add(struct.pack("<BqqB??I", 0, w, h, turn, mirrored, False, px_len) + px)
        else:
            vals = [rng.choice(EDGE_F64) if rng.random() < 0.35 else rng.uniform(-500.0, 1000.0) for _ in range(8)]
            add(struct.pack("<Bdddddddd", 1, *vals))

    return cases, struct.pack("<I", cases) + bytes(buf)


def compare_outputs(swift_bytes, rust_bytes, batch_idx):
    if swift_bytes == rust_bytes:
        return
    limit = min(len(swift_bytes), len(rust_bytes))
    diff = next((i for i in range(limit) if swift_bytes[i] != rust_bytes[i]), limit)
    sys.exit(
        f"batch {batch_idx} mismatch at byte {diff}: swift len={len(swift_bytes)} rust len={len(rust_bytes)} "
        f"swift={swift_bytes[max(0, diff - 4):diff + 12].hex()} rust={rust_bytes[max(0, diff - 4):diff + 12].hex()}"
    )


def run_compare(folder, seed, count, record_dir):
    swift_bin, rust_bin = build(folder, overflow_checks=True)
    rng = random.Random(seed)
    total_cases = 0
    total_bytes = 0
    batch_size = 25_000
    remaining = count
    batch_idx = 0
    while remaining > 0 or batch_idx == 0:
        n = min(batch_size, remaining)
        remaining -= n
        cases, data = generate_batch(rng, n, include_edges=(batch_idx == 0))
        cases_path = folder / "cases.bin"
        swift_out = folder / "swift.bin"
        rust_out = folder / "rust.bin"
        cases_path.write_bytes(data)
        run([swift_bin, "cases", cases_path, swift_out], cwd=folder)
        s_bytes = swift_out.read_bytes()
        for threads in THREADS:
            run([rust_bin, "cases", cases_path, rust_out, str(threads)], cwd=folder)
            compare_outputs(s_bytes, rust_out.read_bytes(), batch_idx)
        if record_dir is not None and batch_idx == 0:
            record_dir.mkdir(parents=True, exist_ok=True)
            (record_dir / "swift_cases.bin").write_bytes(data)
            (record_dir / "swift_answers.bin").write_bytes(s_bytes)
        total_cases += cases
        total_bytes += len(s_bytes)
        batch_idx += 1
    print(f"{total_cases} cases, {total_bytes} bytes of answers by size and on {', '.join(map(str, THREADS[1:]))} threads, no difference")


def measure_one(binary, kind, rounds, cwd):
    proc = subprocess.run(
        ["/usr/bin/time", "-l", str(binary), "bench", kind, str(rounds)],
        cwd=cwd,
        check=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    parts = proc.stdout.strip().split()
    ms = float(parts[0])
    digest = parts[1]
    rss_match = re.search(r"(\d+)\s+maximum resident set size", proc.stderr)
    fp_match = re.search(r"(\d+)\s+peak memory footprint", proc.stderr)
    rss = int(rss_match.group(1)) if rss_match else 0
    fp = int(fp_match.group(1)) if fp_match else 0
    return ms, digest, rss, fp


def run_bench(folder, repeats):
    swift_bin, rust_bin = build(folder, overflow_checks=False)
    specs = [
        ("cut_4k_none", 5),
        ("cut_4k_right", 5),
        ("cut_4k_left_mirror", 5),
        ("cut_4k_down", 5),
        ("cut_12mp_right_crop", 3),
    ]
    for kind, rounds in specs:
        s_runs, r_runs = [], []
        expected = None
        for i in range(repeats):
            order = [("swift", swift_bin), ("rust", rust_bin)] if i % 2 == 0 else [("rust", rust_bin), ("swift", swift_bin)]
            for name, binary in order:
                ms, digest, rss, fp = measure_one(binary, kind, rounds, folder)
                if expected is None:
                    expected = digest
                elif digest != expected:
                    sys.exit(f"bench {kind} hash mismatch: {expected} vs {digest}")
                (s_runs if name == "swift" else r_runs).append((ms, rss, fp))
        s_ms = [x[0] for x in s_runs]
        r_ms = [x[0] for x in r_runs]
        s_rss = [x[1] / (1024 * 1024) for x in s_runs]
        r_rss = [x[1] / (1024 * 1024) for x in r_runs]
        s_fp = [x[2] / (1024 * 1024) for x in s_runs]
        r_fp = [x[2] / (1024 * 1024) for x in r_runs]
        s_med = statistics.median(s_ms)
        r_med = statistics.median(r_ms)
        print(
            f"{kind} ({rounds}): swift_med={s_med:.2f}ms rust_med={r_med:.2f}ms speedup={s_med / r_med:.2f}x "
            f"swift_rss={statistics.median(s_rss):.2f}MB rust_rss={statistics.median(r_rss):.2f}MB "
            f"swift_fp={statistics.median(s_fp):.2f}MB rust_fp={statistics.median(r_fp):.2f}MB hash={expected}"
        )
        print("  swift ms:", ", ".join(f"{x:.2f}" for x in s_ms))
        print("  rust  ms:", ", ".join(f"{x:.2f}" for x in r_ms))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--count", type=int, default=100_000)
    parser.add_argument("--record", type=Path)
    parser.add_argument("--bench", action="store_true")
    parser.add_argument("--repeats", type=int, default=5)
    parser.add_argument("--folder", type=Path)
    args = parser.parse_args()
    with TemporaryDirectory() as scratch:
        folder = (args.folder or Path(scratch)).resolve()
        folder.mkdir(parents=True, exist_ok=True)
        if args.bench:
            run_bench(folder, args.repeats)
        else:
            run_compare(folder, args.seed, args.count, args.record)


if __name__ == "__main__":
    main()
