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
BUBBLE_SRC = ROOT / "packages/AIAssistantUI/Sources/AssistantMotion/AIDuckBubblePhysics.swift"
FLOATING_SRC = ROOT / "packages/AIAssistantUI/Sources/AssistantMotion/AIFloatingPhysics.swift"
EXE = ".exe" if os.name == "nt" else ""

INT64_MIN = -(1 << 63)
INT64_MAX = (1 << 63) - 1

SWIFT_DRIVER = r"""import Foundation

extension Optional where Wrapped == CGPoint {
    func matches(_ other: CGPoint?) -> Bool {
        switch (self, other) {
        case (nil, nil): return true
        case let (a?, b?): return NSEqualPoints(a, b)
        default: return false
        }
    }
}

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

    mutating func u64(_ v: UInt64) {
        u32(UInt32(v & 0xFFFF_FFFF))
        u32(UInt32(v >> 32))
    }

    mutating func i64(_ v: Int64) { u64(UInt64(bitPattern: v)) }
    mutating func f64Bits(_ v: Double) { u64(v.isNaN ? 0x7ff8_0000_0000_0000 : v.bitPattern) }
}

func dumpBubble(_ p: AIDuckBubblePhysics, into w: inout Writer) {
    w.f64Bits(p.time)
    w.f64Bits(Double(p.position.x))
    w.f64Bits(Double(p.position.y))
    w.f64Bits(Double(p.position.z))
    w.f64Bits(Double(p.velocity.x))
    w.f64Bits(Double(p.velocity.y))
    w.f64Bits(Double(p.velocity.z))
    w.f64Bits(Double(p.coreLevel))
    w.f64Bits(Double(p.layout.bubble))
    w.f64Bits(Double(p.layout.avatar))
    w.f64Bits(Double(p.layout.core))
    w.bool(p.front)
    w.bool(p.isCalm)
    w.f64Bits(Double(p.depth))
    w.f64Bits(Double(p.scale))
    w.f64Bits(Double(p.opacity))
    w.f64Bits(Double(p.radius))
    w.u32(UInt32(p.nodes.count))
    for n in p.nodes {
        w.f64Bits(Double(n.position.x))
        w.f64Bits(Double(n.position.y))
    }
    w.u32(UInt32(p.avatars.count))
    for a in p.avatars {
        w.i64(a.id)
        w.f64Bits(Double(a.position.x))
        w.f64Bits(Double(a.position.y))
        w.f64Bits(Double(a.velocity.dx))
        w.f64Bits(Double(a.velocity.dy))
        w.f64Bits(Double(a.angle))
        w.f64Bits(Double(a.presence))
        w.bool(a.leaving)
    }
}

func runCases(inputPath: String, outputPath: String) throws {
    let data = try Data(contentsOf: URL(fileURLWithPath: inputPath))
    var r = Reader(bytes: [UInt8](data))
    var w = Writer()
    w.bytes.reserveCapacity(data.count * 2)
    let count = Int(r.u32())
    w.u32(UInt32(count))
    var members: [Int64] = []
    for _ in 0 ..< count {
        let tag = r.u8()
        w.u8(tag)
        switch tag {
        case 0:
            let dcx = r.f64(), dcy = r.f64(), dr = r.f64()
            let bx = r.f64(), by = r.f64(), bw = r.f64(), bh = r.f64()
            let busy = r.bool()
            let mcount = Int(r.u8())
            members.removeAll(keepingCapacity: true)
            for _ in 0 ..< mcount { members.append(r.i64()) }
            var p = AIDuckBubblePhysics(
                duckCenter: CGPoint(x: dcx, y: dcy),
                duckRadius: CGFloat(dr),
                members: members,
                bounds: NSMakeRect(bx, by, bw, bh),
                busy: busy
            )
            let ops = Int(r.u32())
            for _ in 0 ..< ops {
                switch r.u8() {
                case 0: p.advance(r.f64())
                case 1: p.duckCenter = CGPoint(x: r.f64(), y: r.f64())
                case 2: p.busy = r.bool()
                case 3:
                    let n = Int(r.u8())
                    members.removeAll(keepingCapacity: true)
                    for _ in 0 ..< n { members.append(r.i64()) }
                    p.setMembers(members)
                case 4: p.hideCore()
                case 5: w.bool(p.contains(CGPoint(x: r.f64(), y: r.f64())))
                default: break
                }
            }
            dumpBubble(p, into: &w)
        case 1:
            var f = AIFloatingPhysics(position: CGPoint(x: r.f64(), y: r.f64()))
            let ops = Int(r.u32())
            for _ in 0 ..< ops {
                switch r.u8() {
                case 0: f.beginDrag()
                case 1: f.drag(to: CGPoint(x: r.f64(), y: r.f64()), dt: CGFloat(r.f64()))
                case 2: f.release(in: NSMakeRect(r.f64(), r.f64(), r.f64(), r.f64()), size: NSMakeSize(r.f64(), r.f64()), margin: CGFloat(r.f64()))
                case 3: f.settle(in: NSMakeRect(r.f64(), r.f64(), r.f64(), r.f64()), size: NSMakeSize(r.f64(), r.f64()), margin: CGFloat(r.f64()))
                case 4: f.jolt(.init(dx: CGFloat(r.f64()), dy: CGFloat(r.f64())))
                case 5: w.bool(f.step(dt: CGFloat(r.f64())))
                default: break
                }
            }
            w.f64Bits(Double(f.position.x))
            w.f64Bits(Double(f.position.y))
            w.f64Bits(Double(f.velocity.dx))
            w.f64Bits(Double(f.velocity.dy))
            if let t = f.target {
                w.u8(1); w.f64Bits(Double(t.x)); w.f64Bits(Double(t.y))
            } else {
                w.u8(0)
            }
            w.f64Bits(Double(f.stretch.dx))
            w.f64Bits(Double(f.stretch.dy))
            w.bool(f.isAtRest)
            let def = f.deformation
            w.f64Bits(Double(def.angle))
            w.f64Bits(Double(def.along))
            w.f64Bits(Double(def.across))
        case 2:
            let id = r.i64()
            let cnt = Int(r.u32())
            let core = r.bool()
            let pt = CGPoint(x: r.f64(), y: r.f64())
            let bounds = NSMakeRect(r.f64(), r.f64(), r.f64(), r.f64())
            let size = NSMakeSize(r.f64(), r.f64())
            let margin = CGFloat(r.f64())
            w.f64Bits(AIDuckBubblePhysics.phase(id))
            let layout = AIDuckBubblePhysics.Layout.make(count: cnt, core: core)
            w.f64Bits(Double(layout.bubble))
            w.f64Bits(Double(layout.avatar))
            w.f64Bits(Double(layout.core))
            let clamped = AIFloatingPhysics.clamp(pt, in: bounds, size: size, margin: margin)
            w.f64Bits(Double(clamped.x))
            w.f64Bits(Double(clamped.y))
        default:
            fatalError("unknown tag")
        }
    }
    try Data(w.bytes).write(to: URL(fileURLWithPath: outputPath))
}

func bench(_ kind: String, _ rounds: Int) {
    var acc: UInt64 = 0
    let start = DispatchTime.now().uptimeNanoseconds
    switch kind {
    case "bubble_idle_4":
        var p = AIDuckBubblePhysics(
            duckCenter: CGPoint(x: 700, y: 400),
            duckRadius: 26,
            members: [1, 2, 3, 4],
            bounds: NSMakeRect(0, 0, 1512, 945),
            busy: false
        )
        for _ in 0 ..< rounds {
            p.advance(1.0 / 120.0)
            acc ^= Double(p.nodes[0].position.x).bitPattern ^ Double(p.nodes[20].position.y).bitPattern
        }
        for n in p.nodes { acc &+= Double(n.position.x).bitPattern ^ Double(n.position.y).bitPattern }
        for a in p.avatars { acc &+= Double(a.position.x).bitPattern ^ Double(a.position.y).bitPattern }
    case "bubble_drag_8":
        var p = AIDuckBubblePhysics(
            duckCenter: CGPoint(x: 700, y: 400),
            duckRadius: 26,
            members: [1, 2, 3, 4, 5, 6, 7, 8],
            bounds: NSMakeRect(0, 0, 1512, 945),
            busy: true
        )
        for frame in 0 ..< rounds {
            let t = Double(frame) * (1.0 / 60.0)
            p.duckCenter = CGPoint(x: 750.0 + sin(t * 2.3) * 400.0, y: 470.0 + cos(t * 1.7) * 250.0)
            if frame % 300 == 150 {
                p.setMembers([2, 3, 4, 5, 6, 7, 8, 9])
            } else if frame % 300 == 0 && frame > 0 {
                p.setMembers([1, 2, 3, 4, 5, 6, 7, 8])
            }
            p.advance(1.0 / 60.0)
        }
        for n in p.nodes { acc &+= Double(n.position.x).bitPattern ^ Double(n.position.y).bitPattern }
        for a in p.avatars { acc &+= Double(a.position.x).bitPattern ^ Double(a.position.y).bitPattern }
    case "bubble_crowd_16":
        var p = AIDuckBubblePhysics(
            duckCenter: CGPoint(x: 700, y: 400),
            duckRadius: 26,
            members: Array(1 ... 16),
            bounds: NSMakeRect(0, 0, 1512, 945),
            busy: true
        )
        for frame in 0 ..< rounds {
            let t = Double(frame) * (1.0 / 60.0)
            p.duckCenter = CGPoint(x: 700.0 + sin(t * 1.5) * 120.0, y: 400.0 + cos(t * 1.1) * 80.0)
            p.advance(1.0 / 60.0)
        }
        for n in p.nodes { acc &+= Double(n.position.x).bitPattern ^ Double(n.position.y).bitPattern }
        for a in p.avatars { acc &+= Double(a.position.x).bitPattern ^ Double(a.position.y).bitPattern }
    case "floating_physics":
        let bounds = NSMakeRect(-1440, 0, 1440, 900)
        let size = NSMakeSize(56, 56)
        var f = AIFloatingPhysics(position: CGPoint(x: -700, y: 400))
        for i in 0 ..< rounds {
            if i % 240 == 0 {
                f.beginDrag()
                f.drag(to: CGPoint(x: -680.0 + Double(i % 500), y: 390.0), dt: 0.05)
                f.release(in: bounds, size: size, margin: 16)
                f.jolt(.init(dx: 3, dy: 7))
            }
            let moving = f.step(dt: 1.0 / 120.0)
            let def = f.deformation
            acc &+= (moving ? 1 : 0) ^ Double(f.position.x).bitPattern ^ Double(def.angle).bitPattern ^ Double(def.along).bitPattern ^ Double(def.across).bitPattern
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
    fp = folder / "AIFloatingPhysics.swift"
    fp.write_text(FLOATING_SRC.read_text(encoding="utf-8").replace("import PlatformServices\n", ""), encoding="utf-8")
    swift_main = folder / "main.swift"
    swift_main.write_text(SWIFT_DRIVER, encoding="utf-8")
    swift_bin = folder / ("swift_driver" + EXE)
    run(
        [
            "swiftc", "-O", "-wmo", "-num-threads", "4", "-package-name", "AssistantMotion",
            swift_main, BUBBLE_SRC, fp, "-o", swift_bin,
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
            "--example", "compare", "--manifest-path", ROOT / "rust/Cargo.toml",
            "-p", "telegram-assistant-motion", "--target-dir", target,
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
        for busy in (False, True):
            for members in ([], [1], [1, 2, 3], [1, 2, 3, 4, 5, 6, 7, 8], [INT64_MIN, -1, 0, INT64_MAX]):
                b = bytearray(struct.pack("<Bddddddd?B", 0, 700.0, 400.0, 26.0, 0.0, 0.0, 1512.0, 945.0, busy, len(members)))
                for m in members:
                    b.extend(struct.pack("<q", m))
                ops = 14
                b.extend(struct.pack("<I", ops))
                b.extend(struct.pack("<Bd", 0, 0.0))
                b.extend(struct.pack("<Bd", 0, -0.05))
                b.extend(struct.pack("<Bd", 0, 1.0 / 120.0))
                b.extend(struct.pack("<Bdd", 1, 100.0, 100.0))
                b.extend(struct.pack("<Bd", 0, 0.25))
                b.extend(struct.pack("<B?", 2, not busy))
                b.extend(struct.pack("<BBqq", 3, 2, 42, 1))
                b.extend(struct.pack("<Bd", 0, 1.0 / 60.0))
                b.extend(struct.pack("<B", 4))
                b.extend(struct.pack("<Bdd", 5, 100.0, 100.0))
                b.extend(struct.pack("<Bdd", 5, 9999.0, 9999.0))
                b.extend(struct.pack("<Bd", 0, 0.05))
                b.extend(struct.pack("<Bd", 0, 0.05))
                b.extend(struct.pack("<Bd", 0, 0.05))
                add(b)
        b_small = bytearray(struct.pack("<Bddddddd?BqI", 0, 10.0, 10.0, 26.0, 0.0, 0.0, 20.0, 20.0, True, 1, 7, 3))
        b_small.extend(struct.pack("<Bd", 0, 0.05))
        b_small.extend(struct.pack("<Bdd", 1, 10.0, 10.0))
        b_small.extend(struct.pack("<Bd", 0, 0.05))
        add(b_small)

    for _ in range(count):
        r = rng.random()
        if r < 0.08:
            dcx = rng.uniform(-200.0, 1800.0)
            dcy = rng.uniform(-200.0, 1200.0)
            dr = rng.choice([0.0, 10.0, 26.0, 50.0])
            bx = rng.choice([-1440.0, 0.0, 100.0])
            by = rng.choice([-300.0, 0.0, 50.0])
            bw = rng.choice([10.0, 200.0, 1440.0, 1512.0])
            bh = rng.choice([10.0, 200.0, 900.0, 945.0])
            busy = rng.choice([False, True])
            mcount = rng.randint(0, 6)
            b = bytearray(struct.pack("<Bddddddd?B", 0, dcx, dcy, dr, bx, by, bw, bh, busy, mcount))
            for _ in range(mcount):
                b.extend(struct.pack("<q", rng.choice([INT64_MIN, -1, 0, 1, 2, 3, 4, 5, 6, 7, INT64_MAX])))
            ops = rng.randint(1, 6)
            b.extend(struct.pack("<I", ops))
            for _ in range(ops):
                op = rng.choices([0, 1, 2, 3, 4, 5], weights=[5, 2, 1, 1, 1, 1])[0]
                b.append(op)
                if op == 0:
                    b.extend(struct.pack("<d", rng.choice([-0.1, 0.0, 0.001, 1.0 / 120.0, 1.0 / 60.0, 0.03, 0.2])))
                elif op == 1:
                    b.extend(struct.pack("<dd", dcx + rng.uniform(-300.0, 300.0), dcy + rng.uniform(-300.0, 300.0)))
                elif op == 2:
                    b.extend(struct.pack("<?", rng.choice([False, True])))
                elif op == 3:
                    n = rng.randint(0, 5)
                    b.append(n)
                    for _ in range(n):
                        b.extend(struct.pack("<q", rng.randint(-2, 10)))
                elif op == 5:
                    b.extend(struct.pack("<dd", dcx + rng.uniform(-100.0, 100.0), dcy + rng.uniform(-100.0, 100.0)))
            add(b)
        elif r < 0.45:
            f = bytearray(struct.pack("<Bdd", 1, rng.uniform(-2000.0, 2000.0), rng.uniform(-1000.0, 1500.0)))
            ops = rng.randint(1, 12)
            f.extend(struct.pack("<I", ops))
            for _ in range(ops):
                op = rng.randint(0, 5)
                f.append(op)
                if op == 1:
                    f.extend(struct.pack("<ddd", rng.uniform(-2000.0, 2000.0), rng.uniform(-1000.0, 1500.0), rng.choice([-0.1, 0.0, 0.008, 0.016, 0.1])))
                elif op in (2, 3):
                    f.extend(struct.pack("<ddddddd", rng.choice([-1440.0, 0.0]), rng.choice([-300.0, 0.0]), rng.choice([10.0, 1440.0]), rng.choice([10.0, 900.0]), 56.0, 56.0, 16.0))
                elif op == 4:
                    f.extend(struct.pack("<dd", rng.uniform(-50.0, 50.0), rng.uniform(-50.0, 50.0)))
                elif op == 5:
                    f.extend(struct.pack("<d", rng.choice([0.0, 1.0 / 120.0, 1.0 / 60.0, 0.05, 0.5])))
            add(f)
        else:
            id_val = rng.choice([INT64_MIN, -1, 0, 1, INT64_MAX]) if rng.random() < 0.2 else rng.randint(INT64_MIN, INT64_MAX)
            cnt = rng.choice([0, 1, 2, 3, 4, 5, 6, 7, 10, 50])
            core = rng.choice([False, True])
            vals = [rng.choice([0.0, -0.0, -1440.0, 1440.0, 1e6, -1e6, float("nan"), float("inf"), float("-inf")]) if rng.random() < 0.15 else rng.uniform(-2000.0, 2000.0) for _ in range(9)]
            add(struct.pack("<BqI?ddddddddd", 2, id_val, cnt, core, *vals))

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
        ("bubble_idle_4", 20_000),
        ("bubble_drag_8", 5_000),
        ("bubble_crowd_16", 2_000),
        ("floating_physics", 2_000_000),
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
