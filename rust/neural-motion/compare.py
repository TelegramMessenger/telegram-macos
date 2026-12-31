"""Compare with the last Swift-only neural motion sources. Requires a12b576316 in local Git history."""

import math
import os
import struct
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

CRATE = Path(__file__).resolve().parent
SWIFT_SRC = (
    "a12b576316b31f77e4b8670e3c0385fdd161de5f:"
    "packages/NeuralActivityViews/Sources/NeuralActivityMotion/"
)
OUT = Path(tempfile.mkdtemp())
TARGET = Path(os.environ.get("CARGO_TARGET_DIR", OUT / "target"))
EXE = ".exe" if os.name == "nt" else ""
SWIFT_BIN = OUT / ("swift_driver" + EXE)
RUST_BIN = TARGET / "release/examples" / ("compare" + EXE)

SWIFT_MAIN = r'''#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

final class IO {
    private var inBuf: [UInt8]
    private var inPos = 0
    private var outBuf: [UInt8] = []

    init(data: Data) {
        self.inBuf = Array(data)
        self.outBuf.reserveCapacity(1 << 20)
    }

    var hasMore: Bool { inPos < inBuf.count }

    func rU8() -> UInt8 { let v = inBuf[inPos]; inPos += 1; return v }
    func rBool() -> Bool { rU8() != 0 }
    func rU32() -> UInt32 {
        let v = UInt32(inBuf[inPos]) | (UInt32(inBuf[inPos + 1]) << 8) | (UInt32(inBuf[inPos + 2]) << 16) | (UInt32(inBuf[inPos + 3]) << 24)
        inPos += 4
        return v
    }
    func rU64() -> UInt64 {
        let lo = UInt64(rU32()), hi = UInt64(rU32())
        return lo | (hi << 32)
    }
    func rF32() -> Float { Float(bitPattern: rU32()) }
    func rF64() -> Double { Double(bitPattern: rU64()) }
    func rVec2() -> SIMD2<Float> { SIMD2(rF32(), rF32()) }
    func rVec4() -> SIMD4<Float> { SIMD4(rF32(), rF32(), rF32(), rF32()) }
    func rVec4s() -> [SIMD4<Float>] {
        let n = Int(rU32())
        var out: [SIMD4<Float>] = []
        out.reserveCapacity(n)
        for _ in 0 ..< n { out.append(rVec4()) }
        return out
    }
    func rBytes() -> [UInt8] {
        let n = Int(rU32())
        let slice = Array(inBuf[inPos ..< inPos + n])
        inPos += n
        return slice
    }
    func rFrame() -> ChatNeuralFrame {
        var f = ChatNeuralFrame()
        f.particles = rVec4s()
        f.segments = rVec4s()
        f.segmentInfo = rVec4s()
        f.rings = rVec4s()
        f.ringInfo = rVec4s()
        f.core = rVec4()
        f.disk = rVec4()
        f.mark = rVec4()
        f.flare = rVec4()
        f.glints = rVec4s()
        f.glintInfo = rVec4s()
        f.sprites = rVec4s()
        f.bound = rF32()
        return f
    }

    func wU8(_ v: UInt8) { outBuf.append(v) }
    func wBool(_ v: Bool) { outBuf.append(v ? 1 : 0) }
    func wU32(_ v: UInt32) {
        outBuf.append(UInt8(v & 0xFF))
        outBuf.append(UInt8((v >> 8) & 0xFF))
        outBuf.append(UInt8((v >> 16) & 0xFF))
        outBuf.append(UInt8((v >> 24) & 0xFF))
    }
    func wI32(_ v: Int32) { wU32(UInt32(bitPattern: v)) }
    func wU64(_ v: UInt64) { wU32(UInt32(v & 0xFFFF_FFFF)); wU32(UInt32(v >> 32)) }
    func wF32(_ v: Float) { wU32(v.bitPattern) }
    func wF64(_ v: Double) { wU64(v.bitPattern) }
    func wVec2(_ v: SIMD2<Float>) { wF32(v.x); wF32(v.y) }
    func wVec4(_ v: SIMD4<Float>) { wF32(v.x); wF32(v.y); wF32(v.z); wF32(v.w) }
    func wVec4s(_ arr: [SIMD4<Float>]) {
        wU32(UInt32(arr.count))
        for item in arr { wVec4(item) }
    }
    func wFrame(_ f: ChatNeuralFrame) {
        wVec4s(f.particles)
        wVec4s(f.segments)
        wVec4s(f.segmentInfo)
        wVec4s(f.rings)
        wVec4s(f.ringInfo)
        wVec4(f.core)
        wVec4(f.disk)
        wVec4(f.mark)
        wVec4(f.flare)
        wVec4s(f.glints)
        wVec4s(f.glintInfo)
        wVec4s(f.sprites)
        wF32(f.bound)
    }
    func wPixels(_ p: NeuralPixels?) {
        guard let p else { wU8(0); return }
        wU8(1)
        wU32(UInt32(p.width))
        wU32(UInt32(p.height))
        wU32(UInt32(p.bytes.count))
        outBuf.append(contentsOf: p.bytes)
    }
    func wRasterOut(_ o: NeuralRasterOutput) {
        wBool(o.usesSRGB)
        wF64(Double(o.rect.origin.x))
        wF64(Double(o.rect.origin.y))
        wF64(Double(o.rect.size.width))
        wF64(Double(o.rect.size.height))
        wPixels(o.pixels)
    }

    func write(to path: String) throws {
        try Data(outBuf).write(to: URL(fileURLWithPath: path))
    }
}

let inPath = CommandLine.arguments[1]
let outPath = CommandLine.arguments[2]
let io = IO(data: try Data(contentsOf: URL(fileURLWithPath: inPath)))

let raster = NeuralRaster()
let mosaic = NeuralMosaic()
var masks: [ChatNeuralMask?] = []
var frames: [ChatNeuralFrame] = []
var clouds: [ChatNeuralCloud] = []

while io.hasMore {
    let op = io.rU8()
    switch op {
    case 1:
        let seed = io.rU64()
        var cloud = ChatNeuralCloud(seed: seed)
        cloud.quiet = io.rBool()
        if io.rBool() { cloud.side = io.rF32() } else { _ = io.rF32() }
        if io.rBool() { cloud.reach = io.rF32() } else { _ = io.rF32() }
        if io.rBool() { cloud.anchor = io.rVec2() } else { _ = io.rVec2() }
        let size = CGSize(width: io.rF64(), height: io.rF64())
        let nEvents = Int(io.rU32())
        for _ in 0 ..< nEvents {
            let ev = io.rU8()
            switch ev {
            case 1:
                let t = io.rF64()
                let emitFrame = io.rBool()
                let saveFrame = io.rBool()
                cloud.step(to: t, size: size)
                io.wI32(Int32(cloud.bursts))
                io.wI32(Int32(cloud.tears))
                io.wI32(Int32(cloud.landings))
                io.wBool(cloud.engaged)
                io.wBool(cloud.resting)
                if emitFrame || saveFrame {
                    let f = cloud.frame(time: t, size: size)
                    if emitFrame { io.wFrame(f) }
                    if saveFrame { frames.append(f) }
                }
            case 2:
                cloud.excite(at: io.rF64())
            case 3:
                let p = io.rVec2()
                let t = io.rF64()
                io.wBool(cloud.grab(at: p, time: t, size: size))
            case 4:
                let p = io.rVec2()
                if let res = cloud.drag(to: p, size: size) {
                    io.wBool(true); io.wF32(res)
                } else {
                    io.wBool(false)
                }
            case 5:
                cloud.release(at: io.rF64())
            case 6:
                cloud.calm()
            case 7:
                let t = io.rF64()
                let r = io.rF32()
                cloud.beginMorph(at: t, radius: r)
            case 8:
                let t = io.rF64()
                let sw = io.rF64(), sh = io.rF64()
                let custom = CGSize(width: sw, height: sh)
                cloud.step(to: t, size: custom)
                io.wI32(Int32(cloud.bursts))
                io.wI32(Int32(cloud.tears))
                io.wI32(Int32(cloud.landings))
                io.wBool(cloud.engaged)
                io.wBool(cloud.resting)
                io.wFrame(cloud.frame(time: t, size: custom))
            default:
                fatalError("unknown cloud ev \(ev)")
            }
        }
        clouds.append(cloud)

    case 2:
        let w = Int(Int32(bitPattern: io.rU32()))
        let h = Int(Int32(bitPattern: io.rU32()))
        let bytes = io.rBytes()
        let mask = ChatNeuralMask(width: w, height: h, bytes: bytes)
        io.wBool(mask != nil)
        let nPts = Int(io.rU32())
        for _ in 0 ..< nPts {
            let x = io.rF32(), y = io.rF32()
            if let mask { io.wF32(mask.sample(x, y)) }
        }
        masks.append(mask)

    case 3:
        let w = Int(Int32(bitPattern: io.rU32()))
        let h = Int(Int32(bitPattern: io.rU32()))
        let bytes = io.rBytes()
        let rect = CGRect(x: io.rF64(), y: io.rF64(), width: io.rF64(), height: io.rF64())
        let cw = Int(Int32(bitPattern: io.rU32()))
        let ch = Int(Int32(bitPattern: io.rU32()))
        let mask = ChatNeuralMask(coverage: bytes, width: w, height: h, in: rect, canvas: (cw, ch))
        io.wBool(mask != nil)
        if let mask {
            for y in 0 ..< mask.height {
                for x in 0 ..< mask.width {
                    io.wF32(mask.sample(Float(x) + 0.5, Float(y) + 0.5))
                }
            }
        }
        masks.append(mask)

    case 4:
        let useSaved = io.rBool()
        let frame = useSaved ? frames[Int(io.rU32())] : io.rFrame()
        let comp = io.rVec4()
        let srgb = io.rVec4()
        let size = CGSize(width: io.rF64(), height: io.rF64())
        let scale = CGFloat(io.rF64())
        let maskIdx = Int(Int32(bitPattern: io.rU32()))
        let mask = maskIdx >= 0 ? masks[maskIdx] : nil
        let out = raster.render(frame, components: comp, srgb: srgb, size: size, scale: scale, mask: mask)
        io.wRasterOut(out)

    case 5:
        let n = Int(io.rU32())
        for _ in 0 ..< n {
            io.wF32(NeuralMosaic.smoothstep(io.rF32(), io.rF32(), io.rF32()))
        }

    case 6:
        let size = CGSize(width: io.rF64(), height: io.rF64())
        let radius = io.rF32(), cell = io.rF32()
        let homes = NeuralMosaic.homes(size: size, radius: radius, cell: cell)
        io.wU32(UInt32(homes.count))
        for h in homes { io.wVec2(h) }

    case 7:
        if io.rBool() {
            let w = Int(Int32(bitPattern: io.rU32()))
            let h = Int(Int32(bitPattern: io.rU32()))
            let bytes = io.rBytes()
            mosaic.source = NeuralPixels(bytes: bytes, width: w, height: h)
        } else {
            mosaic.source = nil
        }

    case 8:
        let useSaved = io.rBool()
        let frame = useSaved ? frames[Int(io.rU32())] : io.rFrame()
        let nHomes = Int(io.rU32())
        var homes: [SIMD2<Float>] = []
        homes.reserveCapacity(nHomes)
        for _ in 0 ..< nHomes { homes.append(io.rVec2()) }
        let time = io.rF32(), settling = io.rF32()
        let center = io.rVec2()
        let radius = io.rF32(), cell = io.rF32()
        let size = CGSize(width: io.rF64(), height: io.rF64())
        let scale = CGFloat(io.rF64())
        let out = mosaic.render(frame, homes: homes, time: time, settling: settling, center: center, radius: radius, cell: cell, size: size, scale: scale)
        io.wPixels(out)

    case 9:
        frames.removeAll(keepingCapacity: true)
        clouds.removeAll(keepingCapacity: true)

    default:
        fatalError("unknown op \(op)")
    }
}

try io.write(to: outPath)
'''


class Writer:
    def __init__(self):
        self.buf = bytearray()

    def u8(self, v):
        self.buf.append(v & 0xFF)

    def bool(self, v):
        self.u8(1 if v else 0)

    def u32(self, v):
        self.buf.extend(struct.pack("<I", v & 0xFFFFFFFF))

    def i32(self, v):
        self.buf.extend(struct.pack("<i", v))

    def u64(self, v):
        self.buf.extend(struct.pack("<Q", v & 0xFFFFFFFFFFFFFFFF))

    def f32(self, v):
        self.buf.extend(struct.pack("<f", v))

    def f32_bits(self, bits):
        self.u32(bits)

    def f64(self, v):
        self.buf.extend(struct.pack("<d", v))

    def vec2(self, x, y):
        self.f32(x)
        self.f32(y)

    def vec4(self, x, y, z, w):
        self.f32(x)
        self.f32(y)
        self.f32(z)
        self.f32(w)

    def vec4s(self, arr):
        self.u32(len(arr))
        for item in arr:
            self.vec4(*item)

    def bytes(self, b):
        self.u32(len(b))
        self.buf.extend(b)

    def frame(self, particles=(), segments=(), segment_info=(), rings=(), ring_info=(),
              core=(0, 0, 0, 0), disk=(0, 0, 0, 0), mark=(0, 0, 0, 0), flare=(0, 0, 0, 0),
              glints=(), glint_info=(), sprites=(), bound=0.0):
        self.vec4s(particles)
        self.vec4s(segments)
        self.vec4s(segment_info)
        self.vec4s(rings)
        self.vec4s(ring_info)
        self.vec4(*core)
        self.vec4(*disk)
        self.vec4(*mark)
        self.vec4(*flare)
        self.vec4s(glints)
        self.vec4s(glint_info)
        self.vec4s(sprites)
        self.f32(bound)


class Reader:
    def __init__(self, data):
        self.data = memoryview(data)
        self.pos = 0

    def u8(self):
        v = self.data[self.pos]
        self.pos += 1
        return v

    def bool(self):
        return self.u8() != 0

    def u32(self):
        (v,) = struct.unpack_from("<I", self.data, self.pos)
        self.pos += 4
        return v

    def i32(self):
        (v,) = struct.unpack_from("<i", self.data, self.pos)
        self.pos += 4
        return v

    def u64(self):
        (v,) = struct.unpack_from("<Q", self.data, self.pos)
        self.pos += 8
        return v

    def vec4_bits(self):
        vals = struct.unpack_from("<4I", self.data, self.pos)
        self.pos += 16
        return vals

    def vec4s_bits(self):
        n = self.u32()
        end = self.pos + n * 16
        raw = self.data[self.pos:end]
        self.pos = end
        return n, raw

    def rect_bits(self):
        vals = struct.unpack_from("<4Q", self.data, self.pos)
        self.pos += 32
        return vals

    def pixels(self):
        present = self.u8()
        if not present:
            return None
        w = self.u32()
        h = self.u32()
        n = self.u32()
        end = self.pos + n
        raw = self.data[self.pos:end]
        self.pos = end
        return (w, h, raw)


def fmt_f32(bits):
    (val,) = struct.unpack("<f", struct.pack("<I", bits))
    return f"0x{bits:08x} ({val!r})"


def fmt_f64(bits):
    (val,) = struct.unpack("<d", struct.pack("<Q", bits))
    return f"0x{bits:016x} ({val!r})"


def fail(seed, frame, place, swift_val, rust_val):
    print(f"DIFFERENCE FOUND:")
    print(f"  seed:  {seed}")
    print(f"  frame: {frame}")
    print(f"  place: {place}")
    print(f"  swift: {swift_val}")
    print(f"  rust:  {rust_val}")
    sys.exit(1)


def cmp_vec4(seed, frame, place, sa, rb):
    if sa != rb:
        for ch, name in enumerate(("x", "y", "z", "w")):
            if sa[ch] != rb[ch]:
                fail(seed, frame, f"{place}.{name}", fmt_f32(sa[ch]), fmt_f32(rb[ch]))


def cmp_vec4s(seed, frame, place, sn, sraw, rn, rraw):
    if sn != rn:
        fail(seed, frame, f"{place}.len", sn, rn)
    if sraw != rraw:
        for i in range(sn):
            sv = struct.unpack_from("<4I", sraw, i * 16)
            rv = struct.unpack_from("<4I", rraw, i * 16)
            if sv != rv:
                cmp_vec4(seed, frame, f"{place}[{i}]", sv, rv)


def cmp_frame(seed, frame, place, sr, rr):
    for field in ("particles", "segments", "segment_info", "rings", "ring_info"):
        sn, sraw = sr.vec4s_bits()
        rn, rraw = rr.vec4s_bits()
        cmp_vec4s(seed, frame, f"{place}.{field}", sn, sraw, rn, rraw)
    for field in ("core", "disk", "mark", "flare"):
        cmp_vec4(seed, frame, f"{place}.{field}", sr.vec4_bits(), rr.vec4_bits())
    for field in ("glints", "glint_info", "sprites"):
        sn, sraw = sr.vec4s_bits()
        rn, rraw = rr.vec4s_bits()
        cmp_vec4s(seed, frame, f"{place}.{field}", sn, sraw, rn, rraw)
    sb, rb = sr.u32(), rr.u32()
    if sb != rb:
        fail(seed, frame, f"{place}.bound", fmt_f32(sb), fmt_f32(rb))


def cmp_pixels(seed, frame, place, sp, rp):
    if sp is None and rp is None:
        return 0
    if (sp is None) != (rp is None):
        fail(seed, frame, f"{place}.present", sp is not None, rp is not None)
    sw, sh, sb = sp
    rw, rh, rb = rp
    if (sw, sh) != (rw, rh):
        fail(seed, frame, f"{place}.dims", (sw, sh), (rw, rh))
    if sb != rb:
        b1 = bytes(sb)
        b2 = bytes(rb)
        for i in range(len(b1)):
            if b1[i] != b2[i]:
                px = i // 4
                x = px % sw
                y = px // sw
                ch = ("B", "G", "R", "A")[i % 4]
                fail(seed, frame, f"{place} pixel ({x},{y}).{ch} [byte {i}]", b1[i], b2[i])
    return len(sb)


def cmp_raster(seed, frame, place, sr, rr):
    su, ru = sr.bool(), rr.bool()
    if su != ru:
        fail(seed, frame, f"{place}.usesSRGB", su, ru)
    srect, rrect = sr.rect_bits(), rr.rect_bits()
    if srect != rrect:
        for i, name in enumerate(("x", "y", "width", "height")):
            if srect[i] != rrect[i]:
                fail(seed, frame, f"{place}.rect.{name}", fmt_f64(srect[i]), fmt_f64(rrect[i]))
    return cmp_pixels(seed, frame, place, sr.pixels(), rr.pixels())


def build_both():
    (OUT / "main.swift").write_text(SWIFT_MAIN, encoding="utf-8")
    files = []
    for name in ("NeuralVector.swift", "ChatNeuralCloud.swift", "NeuralMosaic.swift", "ChatNeuralRaster.swift"):
        path = OUT / name
        path.write_bytes(subprocess.check_output(["git", "show", SWIFT_SRC + name], cwd=CRATE))
        files.append(path)
    subprocess.run(["swiftc", "-O", *files, OUT / "main.swift", "-o", SWIFT_BIN], check=True)
    env = dict(os.environ, CARGO_TARGET_DIR=str(TARGET))
    env.setdefault("RUSTFLAGS", "-C overflow-checks=on")
    subprocess.run(["cargo", "build", "--release", "--example", "compare"], cwd=CRATE, env=env, check=True)


class PRNG:
    def __init__(self, seed):
        self.s = seed | 1

    def next_u64(self):
        x = (self.s + 0x9E3779B97F4A7C15) & 0xFFFFFFFFFFFFFFFF
        x = ((x ^ (x >> 30)) * 0xBF58476D1CE4E5B9) & 0xFFFFFFFFFFFFFFFF
        x = ((x ^ (x >> 27)) * 0x94D049BB133111EB) & 0xFFFFFFFFFFFFFFFF
        self.s = x ^ (x >> 31)
        return self.s

    def unit(self):
        return (self.next_u64() >> 40) / float(1 << 24)

    def choice(self, seq):
        return seq[self.next_u64() % len(seq)]

    def rand_int(self, lo, hi):
        return lo + (self.next_u64() % (hi - lo + 1))


def run_batch(name, w, checks):
    in_file = OUT / "batch.in"
    swift_out = OUT / "batch.swift.out"
    rust_out = OUT / "batch.rust.out"
    in_file.write_bytes(w.buf)
    subprocess.run([str(SWIFT_BIN), str(in_file), str(swift_out)], check=True)
    subprocess.run([str(RUST_BIN), str(in_file), str(rust_out)], check=True)
    sd = swift_out.read_bytes()
    rd = rust_out.read_bytes()
    if not sd or not rd:
        fail(name, -1, "empty reply", len(sd), len(rd))
    if sd == rd:
        return len(sd)
    sr = Reader(sd)
    rr = Reader(rd)
    for kind, seed, frame_no, place in checks:
        if kind == "cloud_step":
            for fld in ("bursts", "tears", "landings"):
                sv, rv = sr.i32(), rr.i32()
                if sv != rv:
                    fail(seed, frame_no, f"{place}.{fld}", sv, rv)
            for fld in ("engaged", "resting"):
                sv, rv = sr.bool(), rr.bool()
                if sv != rv:
                    fail(seed, frame_no, f"{place}.{fld}", sv, rv)
        elif kind == "frame":
            cmp_frame(seed, frame_no, place, sr, rr)
        elif kind == "bool":
            sv, rv = sr.bool(), rr.bool()
            if sv != rv:
                fail(seed, frame_no, place, sv, rv)
        elif kind == "opt_f32":
            ss, rs = sr.bool(), rr.bool()
            if ss != rs:
                fail(seed, frame_no, f"{place}.isSome", ss, rs)
            if ss:
                sv, rv = sr.u32(), rr.u32()
                if sv != rv:
                    fail(seed, frame_no, place, fmt_f32(sv), fmt_f32(rv))
        elif kind == "f32_n":
            for idx in range(frame_no):
                sv, rv = sr.u32(), rr.u32()
                if sv != rv:
                    fail(seed, idx, place, fmt_f32(sv), fmt_f32(rv))
        elif kind == "mask_new":
            sv, rv = sr.bool(), rr.bool()
            if sv != rv:
                fail(seed, 0, f"{place}.valid", sv, rv)
            if sv:
                for idx in range(frame_no):
                    sa, rb = sr.u32(), rr.u32()
                    if sa != rb:
                        fail(seed, idx, f"{place}.sample[{idx}]", fmt_f32(sa), fmt_f32(rb))
        elif kind == "mask_cov":
            sv, rv = sr.bool(), rr.bool()
            if sv != rv:
                fail(seed, 0, f"{place}.valid", sv, rv)
            if sv:
                for idx in range(frame_no):
                    sa, rb = sr.u32(), rr.u32()
                    if sa != rb:
                        fail(seed, idx, f"{place}.cell[{idx}]", fmt_f32(sa), fmt_f32(rb))
        elif kind == "raster":
            cmp_raster(seed, frame_no, place, sr, rr)
        elif kind == "homes":
            sn, rn = sr.u32(), rr.u32()
            if sn != rn:
                fail(seed, 0, f"{place}.len", sn, rn)
            for idx in range(sn):
                sx, sy = sr.u32(), sr.u32()
                rx, ry = rr.u32(), rr.u32()
                if (sx, sy) != (rx, ry):
                    fail(seed, idx, f"{place}[{idx}]", (fmt_f32(sx), fmt_f32(sy)), (fmt_f32(rx), fmt_f32(ry)))
        elif kind == "mosaic":
            cmp_pixels(seed, frame_no, place, sr.pixels(), rr.pixels())
    if sr.pos != len(sd) or rr.pos != len(rd):
        fail(name, -1, "trailing bytes", (sr.pos, len(sd)), (rr.pos, len(rd)))
    fail(name, -1, "raw buffer differed without logical mismatch", len(sd), len(rd))


def emit_cloud_run(w, checks, seed, size, n_frames, scenario, save_at=(), quiet=False, side=None, reach=None, anchor=None, emit_all=True):
    events = []
    cx, cy = size[0] * 0.5, size[1] * 0.5
    if anchor is not None:
        cx, cy = anchor
    save_set = set(save_at)
    for i in range(n_frames):
        t = i / 60.0
        if scenario == "excite":
            if i in (0, 20, 90, 240, 420):
                events.append(("excite", t))
        elif scenario == "grab_release":
            if i == 15:
                events.append(("grab", (cx, cy), t))
            elif 16 <= i < 55:
                events.append(("drag", (cx + (i - 15) * 0.8, cy - (i - 15) * 0.4)))
            elif i == 55:
                events.append(("release", t))
            elif i == 180:
                events.append(("grab", (cx + 1.0, cy - 1.0), t))
            elif 181 <= i < 210:
                events.append(("drag", (cx - (i - 180) * 1.1, cy + (i - 180) * 0.7)))
            elif i == 210:
                events.append(("release", t))
        elif scenario == "burst_full":
            if i == 10:
                events.append(("grab", (cx, cy), t))
            elif i == 12:
                events.append(("drag", (cx + 4000.0, cy - 150.0)))
            elif i == 45:
                events.append(("drag", (cx + 3800.0, cy + 50.0)))
            elif i == 65:
                events.append(("release", t))
            elif i == 400:
                events.append(("excite", t))
        elif scenario == "calm_mid":
            if i == 10:
                events.append(("grab", (cx, cy), t))
            elif i == 12:
                events.append(("drag", (cx + 4000.0, cy)))
            elif i == 20:
                events.append(("calm",))
            elif i == 50:
                events.append(("grab", (cx, cy), t))
            elif i == 52:
                events.append(("drag", (cx + 4000.0, cy)))
            elif i == 90:
                events.append(("calm",))
        elif scenario == "morph":
            if i == 25:
                events.append(("morph", t, max(4.0, min(size) * 0.35)))
            elif i == 40:
                events.append(("grab", (cx, cy), t))
                events.append(("morph", t, 50.0))
        elif scenario == "burst_then_morph":
            if i == 10:
                events.append(("grab", (cx, cy), t))
                events.append(("drag", (cx + 4000.0, cy)))
            elif i == 250:
                events.append(("calm",))
                events.append(("morph", t, max(4.0, min(size) * 0.3)))
        elif scenario == "time_jumps":
            if i == 10:
                events.append(("excite", t))
            if i == 40:
                t = 5000.0
            elif i == 41:
                t = 5000.0
            elif i == 42:
                t = 4999.0
            elif i > 42:
                t = 5000.0 + (i - 42) / 60.0
        do_emit = emit_all or (i in save_set) or (i == n_frames - 1)
        events.append(("step", t, do_emit, i in save_set, i))

    w.u8(1)
    w.u64(seed)
    w.bool(quiet)
    w.bool(side is not None)
    w.f32(side if side is not None else 0.0)
    w.bool(reach is not None)
    w.f32(reach if reach is not None else 0.0)
    w.bool(anchor is not None)
    w.vec2(*(anchor if anchor is not None else (0.0, 0.0)))
    w.f64(size[0])
    w.f64(size[1])
    w.u32(len(events))
    for ev in events:
        kind = ev[0]
        if kind == "step":
            _, t, do_emit, do_save, fno = ev
            w.u8(1)
            w.f64(t)
            w.bool(do_emit)
            w.bool(do_save)
            checks.append(("cloud_step", seed, fno, f"cloud({scenario})"))
            if do_emit:
                checks.append(("frame", seed, fno, f"cloud({scenario})"))
        elif kind == "excite":
            w.u8(2)
            w.f64(ev[1])
        elif kind == "grab":
            w.u8(3)
            w.vec2(*ev[1])
            w.f64(ev[2])
            checks.append(("bool", seed, -1, f"cloud({scenario}).grab"))
        elif kind == "drag":
            w.u8(4)
            w.vec2(*ev[1])
            checks.append(("opt_f32", seed, -1, f"cloud({scenario}).drag"))
        elif kind == "release":
            w.u8(5)
            w.f64(ev[1])
        elif kind == "calm":
            w.u8(6)
        elif kind == "morph":
            w.u8(7)
            w.f64(ev[1])
            w.f32(ev[2])


def make_homes_py(size, radius, cell):
    if not (cell > 0.0 and radius > 0.0):
        return []
    cx, cy = float(struct.unpack("<f", struct.pack("<f", size[0] / 2.0))[0]), float(struct.unpack("<f", struct.pack("<f", size[1] / 2.0))[0])
    span = math.ceil(radius / cell) + 1
    out = []
    for row in range(-span, span + 1):
        shift = 0.5 if abs(row) % 2 == 1 else 0.0
        for col in range(-span - 1, span + 2):
            lx = (col + 0.5 + shift) * cell
            ly = (row + 0.5) * cell
            if math.sqrt(lx * lx + ly * ly) < radius * 0.9:
                out.append((cx + lx, cy + ly))
    return out


def main():
    t0 = time.time()
    build_both()
    total_bytes = 0
    total_runs = 0
    total_frames = 0
    total_renders = 0

    w = Writer()
    checks = []
    small_specs = [
        (0, (1.0, 1.0), "idle", False, None, None, None),
        (1, (18.0, 18.0), "idle", True, None, None, None),
        (2, (24.0, 24.0), "excite", False, None, None, None),
        (3, (34.0, 34.0), "grab_release", False, None, None, None),
        (4, (40.0, 40.0), "burst_full", False, None, None, None),
        (5, (62.0, 62.0), "morph", False, None, None, None),
        (6, (34.0, 34.0), "calm_mid", False, 34.0, 48.0, None),
        (7, (48.0, 36.0), "burst_then_morph", False, None, None, (20.0, 16.0)),
        (8, (20.0, 28.0), "time_jumps", False, None, None, None),
        (9, (32.0, 32.0), "burst_full", True, 28.0, 36.0, None),
        (10, (40.0, 40.0), "morph", False, None, None, (18.0, 22.0)),
        (11, (62.0, 48.0), "grab_release", False, 40.0, 60.0, (25.0, 25.0)),
    ]
    mbytes = bytes(((x * 7 + y * 13) % 256 if (x - 32) ** 2 + (y - 32) ** 2 < 20 ** 2 else 0) for y in range(64) for x in range(64))
    w.u8(2); w.i32(64); w.i32(64); w.bytes(mbytes); w.u32(0)
    checks.append(("mask_new", 0, 0, "mask0"))
    src16 = bytes([((i * 19 + 40) & 255, (i * 37 + 90) & 255, (i * 71 + 130) & 255, 255)[c] for i in range(256) for c in range(4)])
    w.u8(7); w.bool(True); w.i32(16); w.i32(16); w.bytes(src16)

    saved_idx = 0
    for seed, sz, scen, quiet, side, reach, anchor in small_specs:
        save_at = (0, 18, 35, 65, 110, 260, 599)
        emit_cloud_run(w, checks, seed, sz, 600, scen, save_at=save_at, quiet=quiet, side=side, reach=reach, anchor=anchor, emit_all=True)
        total_runs += 1
        total_frames += 600
        homes = make_homes_py(sz, max(1.0, min(sz) * 0.46), max(0.5, min(sz) * 0.46 / 8.0))
        for k, fno in enumerate(save_at):
            sc = (1.0, 2.0, 3.0)[(seed + k) % 3]
            comp = (0.2, 0.4, 0.8, 0.5)
            srgb = (1.0, 0.9, 0.8, 0.9) if (k % 2 == 0) else (0.2, 0.3, 0.4, 0.8)
            w.u8(4); w.bool(True); w.u32(saved_idx); w.vec4(*comp); w.vec4(*srgb); w.f64(sz[0]); w.f64(sz[1]); w.f64(sc); w.i32(0 if k % 3 == 0 else -1)
            checks.append(("raster", seed, fno, f"small600_raster({sz},s={sc})"))
            total_renders += 1
            if homes and sz[0] >= 18.0:
                w.u8(8); w.bool(True); w.u32(saved_idx); w.u32(len(homes))
                for hx, hy in homes:
                    w.vec2(hx, hy)
                w.f32(fno / 60.0); w.f32(1.0 if k % 2 == 0 else 0.0)
                w.vec2(sz[0] * 0.5, sz[1] * 0.5); w.f32(min(sz) * 0.46); w.f32(min(sz) * 0.46 / 8.0)
                w.f64(sz[0]); w.f64(sz[1]); w.f64(sc)
                checks.append(("mosaic", seed, fno, f"small600_mosaic({sz},s={sc})"))
                total_renders += 1
            saved_idx += 1
    total_bytes += run_batch("small_600_frames", w, checks)
    print(f"[OK] Batch 1 (12 x 600-frame small runs, all states/scales): {total_frames} frames, {total_renders} renders")

    rng = PRNG(0xC0FFEE_2026)
    scenarios = ("idle", "excite", "grab_release", "burst_full", "calm_mid", "morph", "burst_then_morph", "time_jumps")
    size_pool = [
        (1.0, 1.0), (2.0, 1.0), (1.0, 2.0), (7.0, 13.0), (18.0, 18.0), (24.0, 32.0),
        (34.0, 34.0), (40.0, 40.0), (62.0, 62.0), (80.0, 50.0), (120.0, 90.0),
        (160.0, 160.0), (161.0, 161.0), (200.0, 120.0), (240.0, 180.0), (320.0, 200.0),
    ]
    special_seeds = [0, 1, 42, 71, 1337, 0xFFFFFFFF, (1 << 63), 0xDEADBEEFCAFEBABE, (1 << 64) - 2, (1 << 64) - 1]
    all_seeds = special_seeds + list(range(100, 290))

    for batch_i in range(0, len(all_seeds), 40):
        chunk = all_seeds[batch_i:batch_i + 40]
        w = Writer()
        checks = []
        w.u8(2); w.i32(64); w.i32(64); w.bytes(mbytes); w.u32(0)
        checks.append(("mask_new", batch_i, 0, "mask0"))
        w.u8(7); w.bool(True); w.i32(16); w.i32(16); w.bytes(src16)
        saved_idx = 0
        for seed in chunk:
            sz = rng.choice(size_pool)
            scen = rng.choice(scenarios)
            quiet = (rng.next_u64() & 1) == 1
            side = (20.0 + rng.unit() * 60.0) if (rng.next_u64() % 4 == 0) else None
            reach = (20.0 + rng.unit() * 100.0) if (rng.next_u64() % 4 == 0) else None
            anchor = (rng.unit() * sz[0], rng.unit() * sz[1]) if (rng.next_u64() % 4 == 0) else None
            n_frames = 90 if max(sz) <= 160 else 45
            save_at = (0, n_frames // 2, n_frames - 1)
            emit_cloud_run(w, checks, seed, sz, n_frames, scen, save_at=save_at, quiet=quiet, side=side, reach=reach, anchor=anchor, emit_all=(n_frames <= 90))
            total_runs += 1
            total_frames += n_frames
            sc = rng.choice((1.0, 2.0, 3.0))
            if sz[0] * sc * sz[1] * sc > 400_000:
                sc = 1.0
            comp = (rng.unit(), rng.unit(), rng.unit(), 0.2 + rng.unit() * 0.8)
            srgb = (rng.unit(), rng.unit(), rng.unit(), 0.2 + rng.unit() * 0.8)
            for k, fno in enumerate(save_at):
                w.u8(4); w.bool(True); w.u32(saved_idx); w.vec4(*comp); w.vec4(*srgb); w.f64(sz[0]); w.f64(sz[1]); w.f64(sc); w.i32(0 if (k == 2 and scen == "morph") else -1)
                checks.append(("raster", seed, fno, f"rand_raster({sz},s={sc},{scen})"))
                total_renders += 1
                if k == 2 and max(sz) <= 160 and min(sz) >= 8:
                    rad = min(sz) * 0.45
                    cell = max(1.0, rad / 8.0)
                    homes = make_homes_py(sz, rad, cell)
                    if homes:
                        w.u8(8); w.bool(True); w.u32(saved_idx); w.u32(len(homes))
                        for hx, hy in homes:
                            w.vec2(hx, hy)
                        w.f32(fno / 60.0); w.f32(rng.unit())
                        w.vec2(sz[0] * 0.5, sz[1] * 0.5); w.f32(rad); w.f32(cell)
                        w.f64(sz[0]); w.f64(sz[1]); w.f64(sc)
                        checks.append(("mosaic", seed, fno, f"rand_mosaic({sz},s={sc})"))
                        total_renders += 1
                saved_idx += 1
        total_bytes += run_batch(f"seeded_{batch_i}", w, checks)
        print(f"[OK] Seeded batch {batch_i // 40 + 1}/5 ({len(chunk)} seeds)")

    w = Writer()
    checks = []
    w.u8(7); w.bool(True); w.i32(16); w.i32(16); w.bytes(src16)
    large_specs = [
        (301, (500.0, 500.0), 1.0, False, True),
        (302, (500.0, 500.0), 2.0, False, False),
        (303, (1000.0, 1000.0), 1.0, False, True),
        (304, (1000.0, 1000.0), 1.0, True, False),
        (305, (667.0, 667.0), 3.0, False, False),
        (306, (2000.0, 2000.0), 1.0, False, True),
        (307, (2000.0, 2000.0), 1.0, True, False),
        (308, (2000.0, 2000.0), 2.0, False, False),
        (309, (2000.0, 2000.0), 3.0, False, False),
    ]
    saved_idx = 0
    for seed, sz, sc, do_morph, do_mosaic in large_specs:
        side = 62.0 if (sz[0] >= 1000 and sc > 1.0) else None
        scen = "morph" if do_morph else "burst_full"
        emit_cloud_run(w, checks, seed, sz, 40, scen, save_at=(39,), side=side, emit_all=False)
        total_runs += 1
        total_frames += 40
        w.u8(4); w.bool(True); w.u32(saved_idx); w.vec4(0.2, 0.4, 0.8, 0.7); w.vec4(1.0, 0.9, 0.8, 0.9)
        w.f64(sz[0]); w.f64(sz[1]); w.f64(sc); w.i32(-1)
        checks.append(("raster", seed, 39, f"large_raster({sz},s={sc},morph={do_morph})"))
        total_renders += 1
        if do_mosaic:
            rad = min(sz) * 0.46
            cell = rad / 8.0
            homes = make_homes_py(sz, rad, cell)
            w.u8(8); w.bool(True); w.u32(saved_idx); w.u32(len(homes))
            for hx, hy in homes:
                w.vec2(hx, hy)
            w.f32(1.5); w.f32(0.8); w.vec2(sz[0] * 0.5, sz[1] * 0.5); w.f32(rad); w.f32(cell)
            w.f64(sz[0]); w.f64(sz[1]); w.f64(sc)
            checks.append(("mosaic", seed, 39, f"large_mosaic({sz},s={sc})"))
            total_renders += 1
        saved_idx += 1
    total_bytes += run_batch("large_up_to_2000x2000", w, checks)
    print(f"[OK] Batch 7 (large sizes 500x500..2000x2000, scales 1/2/3)")

    w = Writer()
    checks = []
    ss_vals = [
        (0.0, 1.0, -1e30), (0.0, 1.0, -0.0), (0.0, 1.0, 0.0), (0.0, 1.0, 0.5), (0.0, 1.0, 1.0), (0.0, 1.0, 1e30),
        (1.0, 1.0, 0.5), (1.0, 1.0, 1.0), (1.0, 1.0, 1.5), (2.0, 1.0, 1.5),
        (0.0, 1.0, float("nan")), (0.0, 1.0, float("inf")), (0.0, 1.0, float("-inf")),
        (float("nan"), 1.0, 0.5), (0.0, float("nan"), 0.5), (float("-inf"), float("inf"), 0.0),
    ]
    w.u8(5); w.u32(len(ss_vals))
    for a, b, x in ss_vals:
        w.f32(a); w.f32(b); w.f32(x)
    checks.append(("f32_n", 400, len(ss_vals), "smoothstep_extremes"))

    home_cases = [
        ((40.0, 40.0), 16.0, 4.0), ((0.0, 0.0), 10.0, 3.0), ((-20.0, -20.0), 10.0, 3.0),
        ((40.0, 40.0), 0.0, 4.0), ((40.0, 40.0), -5.0, 4.0), ((40.0, 40.0), 16.0, 0.0),
        ((40.0, 40.0), 16.0, -2.0), ((40.0, 40.0), float("nan"), 4.0), ((40.0, 40.0), 16.0, float("nan")),
    ]
    for ci, (sz, rad, cell) in enumerate(home_cases):
        w.u8(6); w.f64(sz[0]); w.f64(sz[1]); w.f32(rad); w.f32(cell)
        checks.append(("homes", 401, ci, f"homes[{ci}]"))

    mask_pts = [
        (0.5, 0.5), (1.5, 0.5), (1.0, 1.0), (2.0, 0.5), (3.0, 0.5),
        (-0.5, -0.5), (-0.5001, 0.5), (2.4999, 2.4999), (2.5, 2.5),
        (float("nan"), 0.5), (0.5, float("nan")), (float("inf"), 0.5), (float("-inf"), 0.5), (1e30, -1e30),
    ]
    w.u8(2); w.i32(2); w.i32(2); w.bytes(bytes([0, 255, 128, 64])); w.u32(len(mask_pts))
    for x, y in mask_pts:
        w.f32(x); w.f32(y)
    checks.append(("mask_new", 402, len(mask_pts), "mask_sample_extremes"))
    w.u8(2); w.i32(0); w.i32(2); w.bytes(b""); w.u32(0)
    checks.append(("mask_new", 403, 0, "mask_zero_w"))
    w.u8(2); w.i32(-2); w.i32(2); w.bytes(b""); w.u32(0)
    checks.append(("mask_new", 404, 0, "mask_neg_w"))
    w.u8(2); w.i32(2); w.i32(2); w.bytes(b"\x01"); w.u32(0)
    checks.append(("mask_new", 405, 0, "mask_mismatch"))
    cov_cases = [
        (bytes([10, 20, 30, 40]), 2, 2, (1.0, 0.0, 2.0, 2.0), 3, 2),
        (bytes([0, 100, 200, 100]), 2, 2, (0.0, 0.0, 1.0, 1.0), 1, 1),
        (bytes([200]), 1, 1, (0.5, 0.0, 1.0, 1.0), 2, 1),
        (bytes([10, 20, 30, 40]), 2, 2, (-1.0, -1.0, 2.0, 2.0), 1, 1),
        (bytes([255]), 1, 1, (40.0, 40.0, 1.0, 1.0), 2, 1),
        (bytes([255]), 1, 1, (0.0, 0.0, 0.0, 1.0), 2, 1),
        (bytes([255]), 2, 1, (0.0, 0.0, 1.0, 1.0), 2, 1),
        (bytes([255]), 1, 1, (0.0, 0.0, float("nan"), 1.0), 2, 1),
    ]
    for ci, (cov, mw, mh, rc, cw, ch) in enumerate(cov_cases):
        w.u8(3); w.i32(mw); w.i32(mh); w.bytes(cov)
        for v in rc:
            w.f64(v)
        w.i32(cw); w.i32(ch)
        checks.append(("mask_cov", 406, cw * ch, f"mask_cov[{ci}]"))

    synth_frames = [
        ("empty_1x1", dict(), (0.2, 0.4, 0.8, 0.5), (1, 1, 1, 1), (1.0, 1.0), 1.0, -1),
        ("empty_200x200", dict(), (0.2, 0.4, 0.8, 0.5), (1, 1, 1, 1), (200.0, 200.0), 1.0, -1),
        ("zero_weight_in_region", dict(
            core=(100, 100, 0, 0),
            particles=[(100, 100, 4, 0)],
            segments=[(90, 90, 110, 110)],
            segment_info=[(0, 1, 2, 0)],
            rings=[(100, 100, 10, 0)],
            ring_info=[(0.2, 0, 0, 0)],
            glints=[(105, 105, 3, 0)],
            glint_info=[(0.1, 0.2, 0, 0)],
        ), (1, 1, 1, 1), (1, 1, 1, 1), (200.0, 200.0), 1.0, -1),
        ("weird_colors", dict(core=(8.5, 8.5, 3, 2.0), disk=(8.5, 8.5, 5, 1), mark=(-0.4, 0, 1, 0)),
         (-0.3, 1.5, 0.6, 1.4), (-0.3, 1.5, 0.6, 1.4), (16.0, 16.0), 1.0, -1),
        ("neg_disk_w", dict(core=(12, 12, 3, 0.5), disk=(12, 12, 5, -0.5), mark=(0.5, 0, 1, 0)),
         (0.2, 0.4, 0.8, 0.5), (1, 1, 1, 1), (24.0, 24.0), 2.0, 0),
        ("extreme_flare_1e11", dict(core=(19.5, 18.5, 3, 0), disk=(19.5, 18.5, 6, 1), mark=(0.5, 0, 1, 0), flare=(1e11, 0, 0, 1.4)),
         (1, 1, 1, 1), (1, 1, 1, 1), (39.0, 37.0), 1.0, -1),
        ("neg_star_bound_solid", dict(core=(19.5, 18.5, 4, 0.4), disk=(19.5, 18.5, 13, 1), mark=(0.55, 0, 1, 0), flare=(0.3, -0.25, 0.4, 1.5), bound=9.5),
         (0.2, 0.4, 0.8, 0.5), (1, 1, 1, 1), (39.0, 37.0), 2.0, 0),
        ("ring_center_and_radial", dict(
            core=(12.5, 12.5, 0, 0),
            rings=[(12.5, 12.5, 5, 0.8), (12.5, 12.5, 8, 1.2)],
            ring_info=[(0.37, 0, 0, 0), (0.1, 1, 0.7, 0)],
        ), (1, 1, 1, 1), (1, 1, 1, 1), (25.0, 25.0), 1.0, -1),
        ("all_sprites_modes", dict(
            core=(30, 30, 0, 0),
            sprites=[
                (10, 10, 3.2, 0.9), (0.6, 0.8, 2.8, 2.0),
                (32, 30, 4.0, 0.85), (-0.5, 0.8660254, 1.7, 1.0),
                (44, 34, 3.5, 0.95), (0.8, -0.6, 2.1, 0.0),
                (30, 30, 2.0, 0.9), (0.0, 1.0, 3.0, 2.0),
                (30, 30, 2.0, 0.9), (1.0, 0.0, 3.0, 2.0),
                (30, 30, 2.0, 0.9), (0.0, 0.0, 3.0, 0.0),
            ],
        ), (0.2, 0.4, 0.8, 0.5), (1, 1, 1, 1), (60.0, 60.0), 2.0, -1),
        ("neg_size_clamp", dict(core=(0.5, 0.5, 1, 1)), (0.2, 0.4, 0.8, 0.5), (1, 1, 1, 1), (-5.0, 0.0), 1.0, -1),
        ("nan_size_clamp", dict(core=(0.5, 0.5, 1, 1)), (0.2, 0.4, 0.8, 0.5), (1, 1, 1, 1), (float("nan"), float("nan")), 1.0, -1),
        ("neg_scale", dict(core=(0.5, 0.5, 1, 1)), (0.2, 0.4, 0.8, 0.5), (1, 1, 1, 1), (10.0, 10.0), -1.0, -1),
    ]
    for ci, (label, fkw, comp, srgb, sz, sc, midx) in enumerate(synth_frames):
        w.u8(4); w.bool(False); w.frame(**fkw); w.vec4(*comp); w.vec4(*srgb); w.f64(sz[0]); w.f64(sz[1]); w.f64(sc); w.i32(midx)
        checks.append(("raster", 500 + ci, 0, f"synth_raster({label})"))
        total_renders += 1

    w.u8(1); w.u64(555); w.bool(False); w.bool(False); w.f32(0.0); w.bool(False); w.f32(0.0); w.bool(False); w.vec2(0.0, 0.0)
    w.f64(0.0); w.f64(0.0); w.u32(6)
    for t, sw, sh in [(0.0, 0.0, 0.0), (-5.0, -10.0, -10.0), (1.0, 100.0, 100.0), (1.5, float("nan"), 100.0)]:
        w.u8(8); w.f64(t); w.f64(sw); w.f64(sh)
        checks.append(("cloud_step", 555, 0, f"cloud_extreme({t},{sw},{sh})"))
        checks.append(("frame", 555, 0, f"cloud_extreme({t},{sw},{sh})"))
    w.u8(7); w.f64(1.5); w.f32(0.0)
    w.u8(8); w.f64(2.0); w.f64(100.0); w.f64(100.0)
    checks.append(("cloud_step", 555, 1, "cloud_extreme_morph_r0"))
    checks.append(("frame", 555, 1, "cloud_extreme_morph_r0"))

    w.u8(7); w.bool(False)
    w.u8(8); w.bool(False); w.frame(); w.u32(1); w.vec2(20, 20); w.f32(1.0); w.f32(1.0); w.vec2(20, 20); w.f32(16); w.f32(4); w.f64(40); w.f64(40); w.f64(1)
    checks.append(("mosaic", 600, 0, "mosaic_no_source"))
    w.u8(7); w.bool(True); w.i32(16); w.i32(16); w.bytes(src16)
    w.u8(8); w.bool(False); w.frame(); w.u32(0); w.f32(1.0); w.f32(1.0); w.vec2(20, 20); w.f32(16); w.f32(4); w.f64(40); w.f64(40); w.f64(1)
    checks.append(("mosaic", 601, 0, "mosaic_empty_homes"))
    w.u8(8); w.bool(False); w.frame(particles=[(20, 20, 2, -5.0)], segments=[(5, 5, 35, 35)], segment_info=[(-0.5, 0.5, 2.0, 0)])
    w.u32(1); w.vec2(22, 22); w.f32(-3.5); w.f32(-0.5); w.vec2(20, 20); w.f32(16); w.f32(4); w.f64(40); w.f64(40); w.f64(2)
    checks.append(("mosaic", 602, 0, "mosaic_neg_time_settling_weights"))

    total_bytes += run_batch("synthetic_and_extremes", w, checks)
    print(f"[OK] Batch 8 (synthetic primitives & non-trapping extremes)")

    w = Writer()
    w.u8(10)
    in_file = OUT / "panic_torture.in"
    out_file = OUT / "panic_torture.out"
    in_file.write_bytes(w.buf)
    subprocess.run([str(RUST_BIN), str(in_file), str(out_file)], check=True)
    assert out_file.read_bytes() == b"\x01"
    print(f"[OK] Batch 9 (Rust no-panic / no-overflow torture on Swift-trapping NaN/Inf/huge/overflow inputs)")

    elapsed = time.time() - t0
    print(
        f"\nALL COMPARISONS PASSED WITH ZERO DIFFERENCES in {elapsed:.1f}s: "
        f"{total_runs} seeded runs, {total_frames} cloud frames, {total_renders} raster/mosaic pictures, "
        f"{total_bytes / (1024 * 1024):.1f} MB exact output compared!"
    )


if __name__ == "__main__":
    try:
        main()
    finally:
        shutil.rmtree(OUT)
