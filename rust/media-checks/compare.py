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
SWIFT_DIR = ROOT / "packages/MediaDecodeXPC/Sources/MediaDecodeValidation"
SWIFT_FILES = [
    SWIFT_DIR / "MediaDecodeLimits.swift",
    SWIFT_DIR / "MediaDecodeFramePlan.swift",
    SWIFT_DIR / "PortableMediaTime.swift",
    SWIFT_DIR / "MediaDecodeResources.swift",
]
EXE = ".exe" if os.name == "nt" else ""

INT64_MIN = -(1 << 63)
INT64_MAX = (1 << 63) - 1
INT32_MIN = -(1 << 31)
INT32_MAX = (1 << 31) - 1

EDGE_I64 = [
    0, 1, -1, 2, -2, 3, 4, 8, 16, 64, 100, 1024, 2048, 2049, 4096, 4097,
    8192, 8193, 16_777_216, 16_777_217, 128 * 1024 * 1024, 128 * 1024 * 1024 + 1,
    INT32_MAX, INT32_MAX + 1, INT32_MIN, INT64_MAX, INT64_MAX - 1, INT64_MIN, INT64_MIN + 1,
]
EDGE_I32 = [
    0, 1, -1, 2, 3, 24, 30, 600, 8000, 44100, 48000, 90000,
    192000, 192001, 1_000_000_000, 1_000_000_007, INT32_MAX, INT32_MAX - 1, INT32_MIN,
]
EDGE_F64 = [
    0.0, -0.0, 1.0, -1.0, 0.5, 1.5, 2.5, 0.49999999999999994, 1.0 / 3.0,
    2048.0, 2048.5, 2049.0, 1280.0, 720.0, 640.0, 360.0, 361.0, 8192.0,
    1e-308, 1e-320, 5e-324, 1e-40, 1e38, 1e39, 1e308, 1.7976931348623157e308,
    float(1 << 63), float((1 << 63) - 1024), float(-(1 << 63)), float(-(1 << 63) - 2048),
    float("inf"), float("-inf"), float("nan"),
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

    mutating func i32() -> Int32 { Int32(bitPattern: u32()) }

    mutating func u64() -> UInt64 {
        let lo = UInt64(u32())
        let hi = UInt64(u32())
        return lo | (hi << 32)
    }

    mutating func i64() -> Int64 { Int64(bitPattern: u64()) }
    mutating func f64() -> Double { Double(bitPattern: u64()) }
}

struct Writer {
    var bytes: [UInt8] = []

    mutating func u8(_ v: UInt8) { bytes.append(v) }
    mutating func bool(_ v: Bool) { bytes.append(v ? 1 : 0) }

    mutating func u32(_ v: UInt32) {
        bytes.append(UInt8(v & 0xFF))
        bytes.append(UInt8((v >> 8) & 0xFF))
        bytes.append(UInt8((v >> 16) & 0xFF))
        bytes.append(UInt8((v >> 24) & 0xFF))
    }

    mutating func i32(_ v: Int32) { u32(UInt32(bitPattern: v)) }

    mutating func u64(_ v: UInt64) {
        u32(UInt32(v & 0xFFFF_FFFF))
        u32(UInt32(v >> 32))
    }

    mutating func i64(_ v: Int64) { u64(UInt64(bitPattern: v)) }

    mutating func f64Bits(_ v: Double) {
        u64(v.isNaN ? 0x7ff8_0000_0000_0000 : v.bitPattern)
    }

    mutating func writeTime(_ t: PortableMediaTime) {
        bool(t.isValid)
        bool(t.isNumeric)
        i64(t.value)
        i32(t.timescale)
        f64Bits(t.seconds)
    }
}

func makeUUID(_ id: UInt64) -> UUID {
    UUID(uuid: (
        0, 0, 0, 0, 0, 0, 0, 0,
        UInt8((id >> 56) & 0xFF), UInt8((id >> 48) & 0xFF), UInt8((id >> 40) & 0xFF), UInt8((id >> 32) & 0xFF),
        UInt8((id >> 24) & 0xFF), UInt8((id >> 16) & 0xFF), UInt8((id >> 8) & 0xFF), UInt8(id & 0xFF)
    ))
}

func readTime(_ r: inout Reader) -> PortableMediaTime {
    switch r.u8() {
    case 0: return PortableMediaTime(value: r.i64(), timescale: r.i32())
    case 1: return PortableMediaTime(seconds: r.f64(), preferredTimescale: r.i32())
    case 2: return .zero
    case 3: return .invalid
    default: return .positiveInfinity
    }
}

func runCases(inputPath: String, outputPath: String) throws {
    let data = try Data(contentsOf: URL(fileURLWithPath: inputPath))
    var r = Reader(bytes: [UInt8](data))
    var w = Writer()
    w.bytes.reserveCapacity(data.count)
    let count = Int(r.u32())
    w.u32(UInt32(count))
    for _ in 0 ..< count {
        let tag = r.u8()
        w.u8(tag)
        switch tag {
        case 0:
            w.bool(MediaDecodeLimits.admits(audio: r.bool(), streams: Int(r.i64()), audioStreams: Int(r.i64()), maximum: Int(r.i64()), reservedForAudio: Int(r.i64())))
        case 1:
            w.bool(MediaDecodeLimits.acceptsTime(value: r.i64(), timescale: r.i64()))
        case 2:
            w.bool(MediaDecodeLimits.validDimensions(width: Int(r.i64()), height: Int(r.i64())))
        case 3:
            w.bool(MediaDecodeLimits.validPlane(width: Int(r.i64()), height: Int(r.i64()), bytesPerRow: Int(r.i64()), bytesPerElement: Int(r.i64()), offset: Int(r.i64()), allocationSize: Int(r.i64())))
        case 4:
            let planeCount = Int(r.u8())
            var planes: [MediaDecodePlane] = []
            planes.reserveCapacity(planeCount)
            for _ in 0 ..< planeCount {
                planes.append(MediaDecodePlane(width: Int(r.i64()), height: Int(r.i64()), bytesPerRow: Int(r.i64()), bytesPerElement: Int(r.i64()), offset: Int(r.i64())))
            }
            w.bool(MediaDecodeLimits.validPlanes(planes, width: Int(r.i64()), height: Int(r.i64()), alpha: r.bool(), bytesPerSample: Int(r.i64()), allocationSize: Int(r.i64())))
        case 5:
            let width = Int(r.i64()), height = Int(r.i64()), ow = r.f64(), oh = r.f64()
            let fmtByte = r.u8()
            let format: MediaDecodeFramePlan.Format = fmtByte == 0 ? .bgra : fmtByte == 1 ? .videoRangeNV12 : .other
            let a = r.f64(), b = r.f64(), c = r.f64(), d = r.f64()
            if let plan = MediaDecodeFramePlan(width: width, height: height, output: CGSize(width: ow, height: oh), format: format, a: a, b: b, c: c, d: d) {
                w.u8(1)
                switch plan.conversion {
                case .bgra: w.u8(0); w.u8(0); w.u8(0)
                case .transfer: w.u8(1); w.u8(0); w.u8(0)
                case let .orientedNV12(rotated, resample): w.u8(2); w.bool(rotated); w.bool(resample)
                }
                w.f64Bits(Double(plan.transferSize.width))
                w.f64Bits(Double(plan.transferSize.height))
            } else {
                w.u8(0)
            }
        case 6:
            let bw = r.f64(), bh = r.f64(), mw = r.f64(), mh = r.f64()
            if let fit = MediaDecodeFramePlan.fit(CGSize(width: bw, height: bh), within: CGSize(width: mw, height: mh)) {
                w.u8(1)
                w.f64Bits(Double(fit.scale))
                w.f64Bits(Double(fit.size.width))
                w.f64Bits(Double(fit.size.height))
            } else {
                w.u8(0)
            }
        case 7:
            let left = readTime(&r)
            let right = readTime(&r)
            let targetScale = r.i32()
            w.writeTime(left)
            w.writeTime(right)
            w.i64(left.roundedUp(timescale: targetScale))
            w.bool(left < right)
            w.bool(left == right)
            w.writeTime(left + right)
            if right.isNumeric && right.value == Int64.min {
                w.u8(0)
            } else {
                w.u8(1)
                w.writeTime(left - right)
            }
        case 8:
            w.bool(MediaDecodeAudioFormat.accepts(sampleRate: r.i32(), channels: r.i32(), expectedRate: r.i32(), expectedChannels: r.i32()))
        case 9:
            let maximum = Int(r.i64()), reserved = Int(r.i64()), ops = Int(r.u32())
            let budget = MediaDecodeStreamBudget(maximum: maximum, reservedForAudio: reserved)
            for _ in 0 ..< ops {
                let op = r.u8(), audio = r.bool()
                if op == 0 { w.bool(budget.reserve(audio: audio)) } else { budget.release(audio: audio) }
            }
        case 10:
            let maxBytes = Int(r.i64()), maxSurface = Int(r.i64()), maxPerOwner = Int(r.i64()), maxResident = Int(r.i64())
            var resident = Int(r.i64())
            let ops = Int(r.u32())
            let budget = MediaDecodeSurfaceBudget(maximumBytes: maxBytes, maximumSurfaceBytes: maxSurface, maximumSurfacesPerOwner: maxPerOwner, maximumResidentBytes: maxResident, residentBytes: { resident })
            var uuids: [UInt64: UUID] = [:]
            func owner(_ id: UInt64) -> UUID {
                if let existing = uuids[id] { return existing }
                let u = makeUUID(id)
                uuids[id] = u
                return u
            }
            for _ in 0 ..< ops {
                switch r.u8() {
                case 0: resident = Int(r.i64())
                case 1:
                    let id = r.u64(), b = Int(r.i64()), h = Int(r.i64())
                    w.bool(budget.reserveWorking(owner: owner(id), bytes: b, outputHeadroom: h))
                    w.i64(Int64(budget.reservedBytes))
                case 2:
                    let id = r.u64(), b = Int(r.i64()), hasH = r.bool(), h = Int(r.i64())
                    w.bool(budget.resizeWorking(owner: owner(id), bytes: b, outputHeadroom: hasH ? h : nil))
                    w.i64(Int64(budget.reservedBytes))
                case 3:
                    budget.materializeWorking(owner: owner(r.u64()))
                    w.i64(Int64(budget.reservedBytes))
                case 4:
                    budget.releaseWorking(owner: owner(r.u64()))
                    w.i64(Int64(budget.reservedBytes))
                case 5:
                    let id = r.u64(), b = Int(r.i64())
                    w.bool(budget.reserveAllocation(owner: owner(id), bytes: b))
                    w.i64(Int64(budget.reservedBytes))
                case 6:
                    budget.releaseAllocation(owner: owner(r.u64()))
                    w.i64(Int64(budget.reservedBytes))
                case 7:
                    let id = r.u64(), surface = r.u32(), b = Int(r.i64())
                    w.bool(budget.reserve(owner: owner(id), surface: surface, bytes: b))
                    w.i64(Int64(budget.reservedBytes))
                case 8:
                    budget.release(owner: owner(r.u64()), surface: r.u32())
                    w.i64(Int64(budget.reservedBytes))
                case 9:
                    budget.release(owner: owner(r.u64()))
                    w.i64(Int64(budget.reservedBytes))
                default:
                    w.i64(Int64(budget.reservedBytes))
                }
            }
        default:
            fatalError("unknown tag")
        }
    }
    try Data(w.bytes).write(to: URL(fileURLWithPath: outputPath))
}

func bench(_ kind: String, _ rounds: Int) {
    let start = DispatchTime.now().uptimeNanoseconds
    var acc: UInt64 = 0
    switch kind {
    case "planes":
        let planes = [
            MediaDecodePlane(width: 1920, height: 1080, bytesPerRow: 1920, bytesPerElement: 1, offset: 0),
            MediaDecodePlane(width: 960, height: 540, bytesPerRow: 1920, bytesPerElement: 2, offset: 1920 * 1080),
            MediaDecodePlane(width: 1920, height: 1080, bytesPerRow: 1920, bytesPerElement: 1, offset: 1920 * 1080 + 1920 * 540),
        ]
        for i in 0 ..< rounds {
            let alloc = 1920 * 1080 * 3 + (i & 1023)
            if MediaDecodeLimits.validPlanes(planes, width: 1920, height: 1080, alpha: true, bytesPerSample: 1, allocationSize: alloc) {
                acc &+= 1
            }
        }
    case "time":
        let scales: [Int32] = [24, 30, 600, 44100, 48000, 90000, 1_000_000, 1_000_000_007]
        for i in 0 ..< rounds {
            let s1 = scales[i & 7], s2 = scales[(i >> 3) & 7]
            let a = PortableMediaTime(value: Int64(i) * 1001 - 500_000, timescale: s1)
            let b = PortableMediaTime(value: (Int64(i) * 37) % 100_000, timescale: s2)
            let sum = a + b
            let diff = a - b
            let ru = sum.roundedUp(timescale: s2)
            acc &+= UInt64(bitPattern: ru) ^ (a < b ? 1 : 0) ^ UInt64(bitPattern: diff.value)
        }
    case "budget", "budget_locked":
        let resident = 30 * 1024 * 1024
        let budget = MediaDecodeSurfaceBudget(maximumBytes: 432 * 1024 * 1024, maximumSurfaceBytes: 128 * 1024 * 1024, maximumSurfacesPerOwner: 64, maximumResidentBytes: 448 * 1024 * 1024, residentBytes: { resident })
        for r in 0 ..< rounds {
            let base = UInt64(r) << 8
            var owners: [UUID] = []
            owners.reserveCapacity(32)
            for ownerI in 0 ..< UInt64(32) {
                let owner = makeUUID(base + ownerI + 1)
                owners.append(owner)
                if budget.reserveWorking(owner: owner, bytes: 4 * 1024 * 1024, outputHeadroom: 0) {
                    _ = budget.resizeWorking(owner: owner, bytes: 6 * 1024 * 1024, outputHeadroom: 9 * 1024 * 1024)
                    budget.materializeWorking(owner: owner)
                    for s in UInt32(1) ... 8 {
                        if budget.reserveAllocation(owner: owner, bytes: 1_500_000) {
                            _ = budget.reserve(owner: owner, surface: s, bytes: 1_500_000)
                        }
                    }
                }
            }
            acc &+= UInt64(bitPattern: Int64(budget.reservedBytes))
            for owner in owners {
                for s in UInt32(1) ... 8 { budget.release(owner: owner, surface: s) }
                budget.release(owner: owner)
                budget.releaseWorking(owner: owner)
            }
        }
    case "fit":
        for i in 0 ..< rounds {
            let bw = Double(320 + (i * 17) % 7800)
            let bh = Double(240 + (i * 29) % 4100)
            let mw = Double(128 + (i * 13) % 2048)
            let mh = Double(128 + (i * 19) % 2048)
            if let (s, sz) = MediaDecodeFramePlan.fit(CGSize(width: bw, height: bh), within: CGSize(width: mw, height: mh)) {
                acc &+= Double(s).bitPattern ^ Double(sz.width).bitPattern ^ Double(sz.height).bitPattern
            }
        }
    default:
        fatalError("unknown bench")
    }
    let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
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
        ["swiftc", "-O", "-wmo", "-num-threads", "4", swift_main] + SWIFT_FILES + ["-o", swift_bin],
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
            "--example", "compare_media", "--manifest-path", ROOT / "rust/Cargo.toml",
            "-p", "telegram-media-checks", "--target-dir", target,
        ],
        cwd=folder,
        env=env,
    )
    return swift_bin, target / "release/examples" / ("compare_media" + EXE)


def generate_cases(seed, random_count):
    rng = random.Random(seed)
    buf = bytearray()
    cases = 0

    def add(raw):
        nonlocal cases
        buf.extend(raw)
        cases += 1

    for audio in (False, True):
        for s in (0, 59, 60, 61, 63, 64, -1):
            for a in (0, 1, 4, 60):
                add(struct.pack("<B?qqqq", 0, audio, s, a, 64, 4))

    for val in [
        0, 1, -1, INT64_MIN, INT64_MAX,
        INT32_MAX * INT32_MAX, INT32_MAX * INT32_MAX + 1,
        -INT32_MAX * INT32_MAX, -INT32_MAX * INT32_MAX - 1,
    ]:
        for ts in [0, -1, 1, 1000, INT32_MAX, INT32_MAX + 1, INT64_MAX, INT64_MIN]:
            add(struct.pack("<Bqq", 1, val, ts))

    for w in [0, -1, 1, 4096, 4097, 8192, 8193, INT64_MAX, INT64_MIN]:
        for h in [0, -1, 1, 2048, 2049, 4096, 8192, 8193, INT64_MAX]:
            add(struct.pack("<Bqq", 2, w, h))

    for w, h, bpr, bpe, off, alloc in [
        (1920, 1080, 7680, 4, 0, 8294400),
        (1920, 1080, 64, 4, 0, 8294400),
        (1920, 1080, 7680, 4, 1, 8294400),
        (1920, 1080, INT64_MAX, 4, 0, 8294400),
        (INT64_MAX, 1, INT64_MAX, 4, 0, 8294400),
        (1920, 1080, 7680, 4, -1, 8294400),
        (8192, 2048, 8192 * 4, 4, 0, 128 * 1024 * 1024),
        (8192, 2048, 8192 * 4, 4, 0, 128 * 1024 * 1024 + 1),
    ]:
        add(struct.pack("<Bqqqqqq", 3, w, h, bpr, bpe, off, alloc))

    for bw in EDGE_F64[:20]:
        for mw in [1.0, 640.0, 2048.0, 1e-308, 1e308, float("inf"), float("nan"), 0.0, -1.0]:
            add(struct.pack("<Bdddd", 6, bw, 720.0, mw, 360.0))

    for sec in EDGE_F64:
        for ts in [0, -1, 1, 600, 1_000_000_000, INT32_MAX, INT32_MIN]:
            add(struct.pack("<BBdiBi", 7, 1, sec, ts, 2, 600))

    for _ in range(random_count):
        tag = rng.randint(0, 10)
        if tag == 0:
            s = rng.randint(-1000, 1000)
            a = rng.randint(-1000, 1000)
            m = rng.randint(-100, 200)
            res = rng.randint(-100, 100)
            add(struct.pack("<B?qqqq", 0, rng.choice([False, True]), s, a, m, res))
        elif tag == 1:
            v = rng.choice(EDGE_I64) if rng.random() < 0.3 else rng.randint(-10**18, 10**18)
            ts = rng.choice(EDGE_I64) if rng.random() < 0.3 else rng.randint(-10, INT32_MAX + 10)
            add(struct.pack("<Bqq", 1, v, ts))
        elif tag == 2:
            w = rng.choice(EDGE_I64) if rng.random() < 0.4 else rng.randint(-5, 9000)
            h = rng.choice(EDGE_I64) if rng.random() < 0.4 else rng.randint(-5, 9000)
            add(struct.pack("<Bqq", 2, w, h))
        elif tag == 3:
            w = rng.choice(EDGE_I64) if rng.random() < 0.25 else rng.randint(1, 8200)
            h = rng.choice(EDGE_I64) if rng.random() < 0.25 else rng.randint(1, 8200)
            bpe = rng.choice([0, 1, 2, 3, 4, 5, -1])
            bpr = rng.choice(EDGE_I64) if rng.random() < 0.2 else min(INT64_MAX, max(1, w) * max(1, bpe) + rng.randint(-4, 64))
            off = rng.choice([-1, 0, 1, 64, 4096, INT64_MAX]) if rng.random() < 0.3 else rng.randint(0, 10000)
            alloc = rng.choice(EDGE_I64) if rng.random() < 0.2 else max(1, min(128 * 1024 * 1024, max(0, off) + max(0, bpr) * max(0, h) + rng.randint(-10, 100)))
            add(struct.pack("<Bqqqqqq", 3, w, h, bpr, bpe, off, alloc))
        elif tag == 4:
            w = rng.randint(1, 200) if rng.random() < 0.8 else rng.choice([0, -1, 8192, 8193])
            h = rng.randint(1, 200) if rng.random() < 0.8 else rng.choice([0, -1, 2048, 2049])
            alpha = rng.choice([False, True])
            bps = rng.choice([1, 2, 0, 3])
            pcount = (3 if alpha else 2) if rng.random() < 0.85 else rng.randint(0, 4)
            pbuf = bytearray(struct.pack("<BB", 4, pcount))
            off = 0
            for idx in range(pcount):
                chroma = idx == 1
                pw = (w + 1) // 2 if chroma else w
                ph = (h + 1) // 2 if chroma else h
                pbpe = bps * 2 if chroma else bps
                if rng.random() < 0.15:
                    pw += rng.choice([-1, 1])
                if rng.random() < 0.15:
                    ph += rng.choice([-1, 1])
                if rng.random() < 0.15:
                    pbpe += rng.choice([-1, 1])
                pbpr = max(1, pw * max(1, pbpe)) + rng.choice([0, 0, 16, -1])
                poff = off + rng.choice([0, 0, 0, -1, 16])
                pbuf.extend(struct.pack("<qqqqq", pw, ph, pbpr, pbpe, poff))
                off = max(0, poff) + max(0, pbpr * max(0, ph))
            alloc = max(1, off + rng.choice([0, 0, 100, -1]))
            pbuf.extend(struct.pack("<qq?qq", w, h, alpha, bps, alloc))
            add(pbuf)
        elif tag == 5:
            w = rng.choice([0, 1, 640, 1920, 4096, 8192, 8193])
            h = rng.choice([0, 1, 360, 1080, 4096, 2048, 2049])
            ow = rng.choice(EDGE_F64) if rng.random() < 0.3 else float(rng.randint(1, 2050))
            oh = rng.choice(EDGE_F64) if rng.random() < 0.3 else float(rng.randint(1, 2050))
            fmt = rng.randint(0, 2)
            mats = [
                (1.0, 0.0, 0.0, 1.0), (0.0, -1.0, 1.0, 0.0), (0.0, 1.0, -1.0, 0.0),
                (-1.0, 0.0, 0.0, -1.0), (0.0, 0.0, 0.0, 0.0), (0.1, -1.0, 1.0, 0.1),
                (float("nan"), 0.0, 0.0, 1.0), (float("inf"), 0.0, 0.0, 1.0),
            ]
            a, b, c, d = rng.choice(mats)
            add(struct.pack("<BqqddBdddd", 5, w, h, ow, oh, fmt, a, b, c, d))
        elif tag == 6:
            vals = [rng.choice(EDGE_F64) if rng.random() < 0.4 else rng.uniform(0.01, 20000.0) for _ in range(4)]
            add(struct.pack("<Bdddd", 6, *vals))
        elif tag == 7:
            tbuf = bytearray(struct.pack("<B", 7))
            for _ in range(2):
                k = rng.choice([0, 0, 1, 1, 2, 3, 4])
                tbuf.append(k)
                if k == 0:
                    val = rng.choice(EDGE_I64) if rng.random() < 0.4 else rng.randint(-10**12, 10**12)
                    ts = rng.choice(EDGE_I32) if rng.random() < 0.4 else rng.randint(-5, 100000)
                    tbuf.extend(struct.pack("<qi", val, ts))
                elif k == 1:
                    sec = rng.choice(EDGE_F64) if rng.random() < 0.4 else rng.uniform(-1e6, 1e6)
                    ts = rng.choice(EDGE_I32) if rng.random() < 0.4 else rng.randint(-5, 1_000_000)
                    tbuf.extend(struct.pack("<di", sec, ts))
            tbuf.extend(struct.pack("<i", rng.choice(EDGE_I32)))
            add(tbuf)
        elif tag == 8:
            sr = rng.choice([0, 7999, 8000, 44100, 48000, 192000, 192001, -1])
            ch = rng.choice([-1, 0, 1, 2, 3])
            esr = sr if rng.random() < 0.7 else rng.choice([8000, 44100, 48000, 0])
            ech = ch if rng.random() < 0.7 else rng.choice([1, 2, 3])
            add(struct.pack("<Biiii", 8, sr, ch, esr, ech))
        elif tag == 9:
            mx = rng.randint(0, 16)
            res = rng.randint(0, mx)
            ops = rng.randint(1, 12)
            sbuf = bytearray(struct.pack("<BqqI", 9, mx, res, ops))
            for _ in range(ops):
                op = rng.choice([0, 0, 1])
                sbuf.extend(struct.pack("<B?", op, rng.choice([False, True])))
            add(sbuf)
        elif tag == 10:
            max_b = rng.choice([0, 100, 1000, 10_000])
            max_s = rng.choice([0, 50, 500, 5_000])
            max_p = rng.choice([0, 2, 8, 64])
            max_r = rng.choice([100, 1000, 10_000, INT64_MAX])
            init_r = rng.choice([-10, 0, 20, 50, 200])
            ops = rng.randint(1, 20)
            sbuf = bytearray(struct.pack("<BqqqqqI", 10, max_b, max_s, max_p, max_r, init_r, ops))
            for _ in range(ops):
                op = rng.randint(0, 10)
                sbuf.append(op)
                owner = rng.randint(1, 5)
                if op == 0:
                    sbuf.extend(struct.pack("<q", rng.randint(-10, 1200)))
                elif op == 1:
                    sbuf.extend(struct.pack("<Qqq", owner, rng.randint(-5, 600), rng.randint(-5, 300)))
                elif op == 2:
                    sbuf.extend(struct.pack("<Qq?q", owner, rng.randint(-5, 600), rng.choice([False, True]), rng.randint(-5, 300)))
                elif op in (3, 4, 6, 9):
                    sbuf.extend(struct.pack("<Q", owner))
                elif op == 5:
                    sbuf.extend(struct.pack("<Qq", owner, rng.randint(-5, 600)))
                elif op == 7:
                    sbuf.extend(struct.pack("<QIq", owner, rng.randint(0, 8), rng.randint(-5, 600)))
                elif op == 8:
                    sbuf.extend(struct.pack("<QI", owner, rng.randint(0, 8)))
            add(sbuf)

    return cases, struct.pack("<I", cases) + bytes(buf)


def compare_outputs(swift_bytes, rust_bytes):
    if swift_bytes == rust_bytes:
        return
    limit = min(len(swift_bytes), len(rust_bytes))
    diff = next((i for i in range(limit) if swift_bytes[i] != rust_bytes[i]), limit)
    sys.exit(
        f"mismatch at byte {diff}: swift len={len(swift_bytes)} rust len={len(rust_bytes)} "
        f"swift={swift_bytes[max(0, diff - 4):diff + 12].hex()} rust={rust_bytes[max(0, diff - 4):diff + 12].hex()}"
    )


def run_compare(folder, seed, count, record_dir):
    swift_bin, rust_bin = build(folder, overflow_checks=True)
    total_cases, data = generate_cases(seed, count)
    cases_path = folder / "cases.bin"
    swift_out = folder / "swift.bin"
    rust_out = folder / "rust.bin"
    cases_path.write_bytes(data)
    run([swift_bin, "cases", cases_path, swift_out], cwd=folder)
    run([rust_bin, "cases", cases_path, rust_out], cwd=folder)
    s_bytes = swift_out.read_bytes()
    r_bytes = rust_out.read_bytes()
    compare_outputs(s_bytes, r_bytes)
    if record_dir is not None:
        record_dir.mkdir(parents=True, exist_ok=True)
        (record_dir / "swift_cases.bin").write_bytes(data)
        (record_dir / "swift_answers.bin").write_bytes(s_bytes)
    print(f"{total_cases} cases, {len(s_bytes)} bytes of answers, no difference")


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
        ("planes", 5_000_000),
        ("time", 2_000_000),
        ("budget", 10_000),
        ("budget_locked", 10_000),
        ("fit", 5_000_000),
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
    parser.add_argument("--count", type=int, default=120_000)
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
