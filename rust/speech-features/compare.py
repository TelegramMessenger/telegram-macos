import argparse
import math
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
WAVEFORM_SRC = ROOT / "packages/OnDeviceSpeech/Sources/OnDeviceSpeech/AudioRecording/AudioWaveform.swift"
STICKER_SRC = ROOT / "packages/OnDeviceSpeech/Sources/OnDeviceSpeech/TextRecognizing/SubjectSticker.swift"
ROUTING_SRC = ROOT / "packages/OnDeviceSpeech/Sources/SpeechRoutingCore/SpeechRouting.swift"
EXE = ".exe" if os.name == "nt" else ""

SWIFT_DRIVER = r"""import Foundation

public protocol ValueEquatable {}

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

    mutating func i32(_ v: Int32) { u32(UInt32(bitPattern: v)) }

    mutating func u64(_ v: UInt64) {
        u32(UInt32(v & 0xFFFF_FFFF))
        u32(UInt32(v >> 32))
    }

    mutating func i64(_ v: Int64) { u64(UInt64(bitPattern: v)) }

    mutating func f32Bits(_ v: Float) { u32(v.isNaN ? 0x7fc0_0000 : v.bitPattern) }
    mutating func f64Bits(_ v: Double) { u64(v.isNaN ? 0x7ff8_0000_0000_0000 : v.bitPattern) }
    mutating func raw(_ slice: [UInt8]) { bytes.append(contentsOf: slice) }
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
            let bits = Int(r.i64())
            let raw = r.slice(Int(r.u32()))
            let wf = AudioWaveform(bitstream: Data(raw), bitsPerSample: bits)
            w.i32(wf.peak)
            w.u32(UInt32(wf.samples.count))
            w.raw([UInt8](wf.samples))
        case 1:
            let peak = r.i32()
            let raw = r.slice(Int(r.u32()))
            let bs = AudioWaveform(samples: Data(raw), peak: peak).makeBitstream()
            w.u32(UInt32(bs.count))
            w.raw([UInt8](bs))
        case 2:
            let peak = r.i32()
            let barCount = Int(r.i64())
            let raw = r.slice(Int(r.u32()))
            let peaks = AudioWaveform(samples: Data(raw), peak: peak).peaks(count: barCount)
            w.u32(UInt32(peaks.count))
            for p in peaks { w.f64Bits(Double(p)) }
        case 3:
            let st = SubjectSticker(width: Int(r.i64()), height: Int(r.i64()), side: Int(r.i64()), outline: r.bool())
            w.i64(Int64(st.width))
            w.i64(Int64(st.height))
            w.i64(Int64(st.inset))
            w.i64(Int64(st.canvasWidth))
            w.i64(Int64(st.canvasHeight))
        case 4:
            let width = Int(r.i64()), height = Int(r.i64()), stride = Int(r.i64())
            var pixels = r.slice(Int(r.u32()))
            SubjectSticker.outline(&pixels, width: width, height: height, bytesPerRow: stride)
            w.u32(UInt32(pixels.count))
            w.raw(pixels)
        case 5:
            let len = Int(r.u32())
            var pcm: [Float] = []
            pcm.reserveCapacity(len)
            for _ in 0 ..< len { pcm.append(Float(bitPattern: r.u32())) }
            let out = SpeechLanguageVerdict.speechOnly(pcm)
            w.u32(UInt32(out.count))
            for s in out { w.f32Bits(s) }
        case 6:
            let len = Int(r.u32())
            var pcm: [Float] = []
            pcm.reserveCapacity(len)
            for _ in 0 ..< len { pcm.append(Float(bitPattern: r.u32())) }
            let rms: Float = pcm.isEmpty ? 0 : sqrt(pcm.reduce(Float.zero) { $0 + $1 * $1 } / Float(pcm.count))
            w.f32Bits(rms)
            w.u8(!pcm.isEmpty && rms >= 400.0 / 32768.0 ? 1 : 0)
        default:
            fatalError("unknown tag")
        }
    }
    try Data(w.bytes).write(to: URL(fileURLWithPath: outputPath))
}

func fingerprint(_ bytes: [UInt8]) -> UInt64 {
    bytes.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }
}

func fingerprint(_ data: Data) -> UInt64 {
    data.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }
}

func bench(_ kind: String, _ rounds: Int) {
    var acc: UInt64 = 0
    let ms: Double
    switch kind {
    case "bitstream_decode":
        let bitstream = Data((0 ..< 1024 * 1024).map { UInt8(truncatingIfNeeded: ($0 &* 131) &+ 17) })
        var last = Data()
        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0 ..< rounds {
            let wf = AudioWaveform(bitstream: bitstream, bitsPerSample: 5)
            acc &+= UInt64(wf.samples[0]) ^ UInt64(wf.samples[wf.samples.count - 2])
            last = wf.samples
        }
        ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        acc ^= fingerprint(last)
    case "bitstream_encode":
        let n = 1024 * 1024 * 8 / 5
        var raw = [UInt8]()
        raw.reserveCapacity(n * 2)
        for i in 0 ..< n {
            let v = Int16((Int32(i) * 97 - 16000) % 32767)
            let bits = UInt16(bitPattern: v)
            raw.append(UInt8(bits & 0xFF))
            raw.append(UInt8(bits >> 8))
        }
        let wf = AudioWaveform(samples: Data(raw), peak: 32767)
        var last = Data()
        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0 ..< rounds {
            let bs = wf.makeBitstream()
            acc &+= UInt64(bs[0]) ^ UInt64(bs[bs.count - 1])
            last = bs
        }
        ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        acc ^= fingerprint(last)
    case "peaks":
        let n = 1024 * 1024 * 8 / 5
        var raw = [UInt8]()
        raw.reserveCapacity(n * 2)
        for i in 0 ..< n {
            let bits = UInt16((i * 257 + 13) & 0xFFFF)
            raw.append(UInt8(bits & 0xFF))
            raw.append(UInt8(bits >> 8))
        }
        let wf = AudioWaveform(samples: Data(raw), peak: 31)
        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0 ..< rounds {
            let p = wf.peaks(count: 100)
            for v in p { acc &+= Double(v).bitPattern }
        }
        ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    case "sticker_512", "sticker_2560":
        let side = kind == "sticker_512" ? 512 : 2560
        let stride = side * 4
        var base = [UInt8](repeating: 0, count: stride * side)
        let cx = side / 2, cy = side / 2, r2 = (side / 3) * (side / 3)
        for y in 0 ..< side {
            for x in 0 ..< side {
                let dx = x - cx, dy = y - cy
                if dx * dx + dy * dy <= r2 {
                    let i = y * stride + x * 4
                    base[i] = UInt8(x & 0xFF)
                    base[i + 1] = UInt8(y & 0xFF)
                    base[i + 2] = 180
                    base[i + 3] = dx * dx + dy * dy <= r2 - 4000 ? 255 : 140
                }
            }
        }
        var work = base
        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0 ..< rounds {
            work = base
            SubjectSticker.outline(&work, width: side, height: side, bytesPerRow: stride)
            acc &+= UInt64(work[0]) ^ UInt64(work[stride * (side / 2) + 3])
        }
        ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        acc ^= fingerprint(work)
    case "speech_only_30s":
        let n = 30 * 16_000
        var pcm = [Float]()
        pcm.reserveCapacity(n)
        for i in 0 ..< n {
            let sec = i / 16_000
            let amp: Float = sec % 3 == 0 ? 0.0002 : 0.25
            pcm.append(sin(Float(i) * 0.07) * amp)
        }
        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0 ..< rounds {
            let out = SpeechLanguageVerdict.speechOnly(pcm)
            acc &+= UInt64(out.count)
            if let first = out.first { acc ^= UInt64(first.bitPattern) }
            if let last = out.last {
                let v = UInt64(last.bitPattern)
                acc ^= (v << 17) | (v >> 47)
            }
        }
        ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    case "speech_rms":
        let n = 30 * 16_000
        let pcm: [Float] = (0 ..< n).map { sin(Float($0) * 0.05) * 0.03 }
        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0 ..< rounds {
            var offset = 0
            while offset < n {
                let end = min(offset + 960, n)
                let slice = pcm[offset ..< end]
                let r = sqrt(slice.reduce(Float.zero) { $0 + $1 * $1 } / Float(slice.count))
                acc &+= UInt64(r.bitPattern)
                offset = end
            }
        }
        ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    default:
        fatalError("unknown bench")
    }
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
    wf = folder / "AudioWaveform.swift"
    wf.write_text(WAVEFORM_SRC.read_text(encoding="utf-8").replace("import Strings\n", ""), encoding="utf-8")
    swift_main = folder / "main.swift"
    swift_main.write_text(SWIFT_DRIVER, encoding="utf-8")
    swift_bin = folder / ("swift_driver" + EXE)
    run(
        [
            "swiftc", "-O", "-wmo", "-num-threads", "4", "-package-name", "OnDeviceSpeech",
            swift_main, wf, STICKER_SRC, ROUTING_SRC, "-o", swift_bin,
        ],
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
            "--example", "compare_speech", "--manifest-path", ROOT / "rust/Cargo.toml",
            "-p", "telegram-speech-features", "--target-dir", target,
        ],
        cwd=folder,
        env=env,
    )
    return swift_bin, target / "release/examples" / ("compare_speech" + EXE)


def generate_batch(rng, count, include_edges, include_large_limits):
    buf = bytearray()
    cases = 0

    def add(raw):
        nonlocal cases
        buf.extend(raw)
        cases += 1

    if include_edges:
        for bits in (-1, 0, 4, 5, 6):
            for n in (0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 15, 16, 31, 32):
                raw = bytes(rng.getrandbits(8) for _ in range(n))
                add(struct.pack("<BqI", 0, bits, len(raw)) + raw)
        for peak in (-10, 0, 1, 31, 32767, 32768, 100000):
            for n in (0, 1, 2, 3, 4, 10, 16, 17, 33):
                raw = bytes(rng.getrandbits(8) for _ in range(n))
                add(struct.pack("<BiI", 1, peak, len(raw)) + raw)
        raw_min = struct.pack("<hhhh", -32768, 32767, 0, -1)
        add(struct.pack("<BiI", 1, 32768, len(raw_min)) + raw_min)
        add(struct.pack("<BiI", 1, 31, len(raw_min)) + raw_min)
        for bar_count in (-1, 0, 1, 2, 3, 4, 6, 65536, 65537):
            raw = bytes(rng.getrandbits(8) for _ in range(83))
            add(struct.pack("<BiqI", 2, 31, bar_count, len(raw)) + raw)
        for w, h, side, outline in [
            (300, 600, 512, False), (300, 600, 512, True), (8, 3, 512, True),
            (1, 2000, 512, True), (2000, 1, 512, False), (6000, 3000, 2560, False),
            (0, 0, 512, False), (-5, 10, 512, True), (100, 100, 20, True),
        ]:
            add(struct.pack("<Bqqq?", 3, w, h, side, outline))
        for w, h, stride, n in [
            (0, 1, 4, 4), (1, 1, 0, 4), (1, 1, 3, 4), (1, 2, 4, 4),
            (1, 1, 4, 4), (1, 25, 7, 25 * 7), (29, 1, 29 * 4 + 3, 29 * 4 + 3),
            (21, 22, 21 * 4 + 3, 22 * (21 * 4 + 3)),
            (17, 7, 17 * 4 + 3, 7 * (17 * 4 + 3)),
        ]:
            raw = bytes(rng.getrandbits(8) if rng.random() < 0.25 else 0 for _ in range(n))
            add(struct.pack("<BqqqI", 4, w, h, stride, len(raw)) + raw)
        for n in (0, 1, 479, 480, 481, 960, 1440, 4800):
            samples = [0.0 if (i // 480) % 3 == 0 else math.sin(i * 0.1) * 0.2 for i in range(n)]
            add(struct.pack("<BI", 5, n) + struct.pack(f"<{n}f", *samples))
        for samples in ([], [0.0], [400.0 / 32768.0], [399.0 / 32768.0], [1.0, -1.0], [float("inf")]):
            add(struct.pack("<BI", 6, len(samples)) + struct.pack(f"<{len(samples)}f", *samples))

    if include_large_limits:
        oversized_bs = bytes([0x5A] * (1024 * 1024 + 1))
        add(struct.pack("<BqI", 0, 5, len(oversized_bs)) + oversized_bs)
        oversized_samples = bytes([0x10, 0x00] * (1024 * 1024 * 8 // 5 + 1))
        add(struct.pack("<BiI", 1, 31, len(oversized_samples)) + oversized_samples)
        for index, n in enumerate((1 << 20, (1 << 20) + 1, 1_500_000, (1 << 21) + 479, 3_000_000)):
            loud = [rng.uniform(-0.5, 0.5) for _ in range(997)]
            samples = [loud[i % 997] * (0.0001 if (i // (48_000 * (index + 1))) % 3 == 0 else 1.0) for i in range(n)]
            if index % 2:
                for _ in range(5):
                    samples[rng.randrange(n)] = rng.choice([float("nan"), float("inf")])
            add(struct.pack("<BI", 5, n) + struct.pack(f"<{n}f", *samples))

    for _ in range(count):
        tag = rng.randint(0, 6)
        if tag == 0:
            bits = 5 if rng.random() < 0.85 else rng.choice([-1, 0, 4, 6])
            n = rng.randint(0, 40)
            raw = rng.randbytes(n) if hasattr(rng, "randbytes") else bytes(rng.getrandbits(8) for _ in range(n))
            add(struct.pack("<BqI", 0, bits, n) + raw)
        elif tag == 1:
            peak = rng.choice([-5, 0, 1, 31, 100, 32767, 32768])
            n = rng.randint(0, 40)
            raw = rng.randbytes(n) if hasattr(rng, "randbytes") else bytes(rng.getrandbits(8) for _ in range(n))
            add(struct.pack("<BiI", 1, peak, n) + raw)
        elif tag == 2:
            bar_count = rng.choice([-1, 0, 1, 2, 5, 16, 32, 65537])
            n = rng.randint(0, 40)
            raw = rng.randbytes(n) if hasattr(rng, "randbytes") else bytes(rng.getrandbits(8) for _ in range(n))
            add(struct.pack("<BiqI", 2, 31, bar_count, n) + raw)
        elif tag == 3:
            w = rng.randint(-10, 4000)
            h = rng.randint(-10, 4000)
            side = rng.choice([20, 64, 512, 2560])
            add(struct.pack("<Bqqq?", 3, w, h, side, rng.choice([False, True])))
        elif tag == 4:
            w = rng.randint(1, 24)
            h = rng.randint(1, 24)
            pad = rng.choice([0, 0, 1, 3, 4])
            stride = w * 4 + pad
            if rng.random() < 0.1:
                stride = max(0, w * 4 - 1)
            n = stride * h + rng.choice([0, 0, 3])
            if rng.random() < 0.1 and n > 0:
                n -= 1
            raw = bytearray(n)
            if rng.random() < 0.85 and n >= 4:
                for _ in range(rng.randint(0, max(1, (w * h) // 6))):
                    raw[rng.randrange(0, n)] = rng.randint(0, 255)
            add(struct.pack("<BqqqI", 4, w, h, stride, n) + bytes(raw))
        elif tag == 5:
            n = rng.choice([0, 1, 16, 480, 960, 1440])
            samples = [rng.uniform(-1.0, 1.0) * (0.0001 if (i // 480) % 2 == 0 else 0.5) for i in range(n)]
            add(struct.pack("<BI", 5, n) + struct.pack(f"<{n}f", *samples))
        elif tag == 6:
            n = rng.choice([0, 1, 8, 64, 160])
            scale = rng.choice([0.0, 0.005, 0.01220703125, 0.02, 0.5])
            samples = [rng.uniform(-scale, scale) for _ in range(n)]
            add(struct.pack("<BI", 6, n) + struct.pack(f"<{n}f", *samples))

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
    batch_size = 20_000
    remaining = count
    batch_idx = 0
    while remaining > 0 or batch_idx == 0:
        n = min(batch_size, remaining)
        remaining -= n
        cases, data = generate_batch(
            rng,
            n,
            include_edges=(batch_idx == 0),
            include_large_limits=(batch_idx == 0 and record_dir is None),
        )
        cases_path = folder / "cases.bin"
        swift_out = folder / "swift.bin"
        rust_out = folder / "rust.bin"
        cases_path.write_bytes(data)
        run([swift_bin, "cases", cases_path, swift_out], cwd=folder)
        run([rust_bin, "cases", cases_path, rust_out], cwd=folder)
        s_bytes = swift_out.read_bytes()
        r_bytes = rust_out.read_bytes()
        compare_outputs(s_bytes, r_bytes, batch_idx)
        if record_dir is not None and batch_idx == 0:
            record_dir.mkdir(parents=True, exist_ok=True)
            (record_dir / "swift_cases.bin").write_bytes(data)
            (record_dir / "swift_answers.bin").write_bytes(s_bytes)
        total_cases += cases
        total_bytes += len(s_bytes)
        batch_idx += 1
    print(f"{total_cases} cases, {total_bytes} bytes of answers, no difference")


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
        ("bitstream_decode", 50),
        ("bitstream_encode", 50),
        ("peaks", 200),
        ("sticker_512", 20),
        ("sticker_2560", 3),
        ("speech_only_30s", 100),
        ("speech_rms", 200),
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
