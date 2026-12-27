from __future__ import annotations

import os
import subprocess
import sys
import tempfile
from pathlib import Path

SWIFT_MAIN = r"""import Foundation
@testable import PlatformServices

struct Rng {
    var state: UInt64
    init(_ seed: UInt64) { self.state = seed }
    mutating func next() -> UInt64 {
        state = state &+ 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
    mutating func below(_ bound: UInt64) -> UInt64 { next() % bound }
    mutating func rangeI64(_ low: Int64, _ high: Int64) -> Int64 {
        let span = UInt64(bitPattern: high &- low) &+ 1
        return low &+ Int64(bitPattern: next() % span)
    }
}

struct Digest {
    var a: UInt64 = 0xcbf29ce484222325
    var b: UInt64 = 0x84222325cbf29ce4
    mutating func addU64(_ value: UInt64) {
        a = (a ^ value) &* 0x00000100000001b3
        b = ((b << 13) | (b >> 51)) ^ (value &* 0x9e3779b97f4a7c15)
    }
    mutating func addI64(_ value: Int64) { addU64(UInt64(bitPattern: value)) }
    mutating func addBytes(_ bytes: [UInt8]) {
        addU64(UInt64(bytes.count))
        var i = 0
        let n = bytes.count
        while i + 8 <= n {
            var v: UInt64 = 0
            for k in 0..<8 { v |= UInt64(bytes[i + k]) << (k * 8) }
            addU64(v)
            i += 8
        }
        while i < n {
            let byte = UInt64(bytes[i])
            a = (a ^ byte) &* 0x00000100000001b3
            b = ((b << 7) | (b >> 57)) ^ byte
            i += 1
        }
    }
    var hex: String { String(format: "%016llx%016llx", a, b) }
}

let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)
func hexBytes(_ bytes: [UInt8]) -> String {
    var out = [UInt8]()
    out.reserveCapacity(bytes.count * 2)
    for b in bytes {
        out.append(hexDigits[Int(b >> 4)])
        out.append(hexDigits[Int(b & 0xf)])
    }
    return String(decoding: out, as: UTF8.self)
}

func runFormatCase(_ seed: UInt64, detail: Bool) {
    var rng = Rng(seed &+ 0x1000)
    var digest = Digest()
    if seed == 0 {
        let widths = [-1, 0, 1, 640, 65535, 65536]
        let heights = [-1, 0, 1, 360, 65535, 65536]
        let scales = [-1, 0, 1, 90000, 1_000_000, 1_000_001]
        let configs: [[UInt8]] = [[], [0], [1], [1, 0x64, 0, 0x1f]]
        for w in widths {
            for h in heights {
                for s in scales {
                    for c in configs {
                        let f = VideoExportTrackFormat.h264(width: w, height: h, timescale: s, configuration: Data(c))
                        let ok: UInt64 = f != nil ? 1 : 0
                        digest.addU64(ok)
                        if detail { print("h264 \(w) \(h) \(s) \(hexBytes(c)) -> \(ok)") }
                    }
                }
            }
        }
        let rates = [-1, 0, 1, 44100, 65535, 65536]
        let chans = [-1, 0, 1, 2, 3]
        let bits = [-1, 0, 64000, Int(Int32.max)]
        for r in rates {
            for ch in chans {
                for br in bits {
                    for c in configs {
                        let f = VideoExportTrackFormat.aac(sampleRate: r, channels: ch, bitRate: br, configuration: Data(c))
                        let ok: UInt64 = f != nil ? 1 : 0
                        digest.addU64(ok)
                        if detail { print("aac \(r) \(ch) \(br) \(hexBytes(c)) -> \(ok)") }
                    }
                }
            }
        }
    } else {
        for index in 0..<50 {
            let isVideo = rng.below(2) == 0
            let cfgLen = Int(rng.below(12))
            let cfg: [UInt8] = (0..<cfgLen).map { i in (i == 0 && rng.below(2) == 0) ? 1 : UInt8(rng.below(256)) }
            if isVideo {
                let w = Int(rng.rangeI64(-5, 70000))
                let h = Int(rng.rangeI64(-5, 70000))
                let ts = Int(rng.rangeI64(-5, 1_100_000))
                let f = VideoExportTrackFormat.h264(width: w, height: h, timescale: ts, configuration: Data(cfg))
                let ok: UInt64 = f != nil ? 1 : 0
                digest.addU64(ok)
                if detail { print("r\(index) h264 \(w) \(h) \(ts) \(hexBytes(cfg)) -> \(ok)") }
            } else {
                let sr = Int(rng.rangeI64(-5, 70000))
                let ch = Int(rng.rangeI64(-2, 5))
                let br = Int(rng.rangeI64(-10, 500_000))
                let f = VideoExportTrackFormat.aac(sampleRate: sr, channels: ch, bitRate: br, configuration: Data(cfg))
                let ok: UInt64 = f != nil ? 1 : 0
                digest.addU64(ok)
                if detail { print("r\(index) aac \(sr) \(ch) \(br) \(hexBytes(cfg)) -> \(ok)") }
            }
        }
    }
    if !detail { print("format:\(seed) \(digest.hex)") }
}

func runBoxesCase(_ seed: UInt64, detail: Bool) {
    var rng = Rng(seed &+ 0x2000)
    var digest = Digest()
    let ftyp = VideoExportBoxes.fileType()
    digest.addBytes(ftyp)
    if detail { print("ftyp \(hexBytes(ftyp))") }
    let fixedCounts: [Int64] = [
        0, 1, 7, 8, 15, 16, 1024,
        Int64(UInt32.max) - 9, Int64(UInt32.max) - 8, Int64(UInt32.max) - 7, Int64(UInt32.max),
        (1 << 40) - 1, 1 << 40, 1 << 50,
    ]
    for bc in fixedCounts {
        let mdat = VideoExportBoxes.mediaPrefix(byteCount: bc)
        digest.addBytes(mdat)
        if detail { print("mdat \(bc) \(hexBytes(mdat))") }
    }
    for index in 0..<100 {
        let bc = rng.rangeI64(0, 1 << 48)
        let mdat = VideoExportBoxes.mediaPrefix(byteCount: bc)
        digest.addBytes(mdat)
        let free = VideoExportBoxes.freeSpace(size: Int(rng.rangeI64(0, Int64(Int32.max))))
        digest.addBytes(free)
        if detail { print("rnd\(index) mdat=\(bc):\(hexBytes(mdat)) free=\(hexBytes(free))") }
    }
    if !detail { print("boxes:\(seed) \(digest.hex)") }
}

func runTimelineCase(_ seed: UInt64, detail: Bool) {
    var rng = Rng(seed &+ 0x3000)
    var digest = Digest()
    let rates: [Double] = [
        .nan, .infinity, -.infinity, -1.0, 0.0, 1e-30, 1e-300, 0.5,
        24000.0 / 1001.0, 24.0, 25.0, 30000.0 / 1001.0, 30.0, 60000.0 / 1001.0, 60.0, 120.0, 240.0, 1e9,
    ]
    let scales: [Int32] = [-90000, 0, 1, 1000, 24000, 30000, 48000, 90000, 1_000_000]
    let ts = scales[Int(rng.below(UInt64(scales.count)))]
    let rate = rng.below(3) == 0 ? rates[Int(rng.below(UInt64(rates.count)))] : (Double(rng.below(240_000)) + 1.0) / 1000.0
    var tl = VideoExportTimeline(timescale: ts, frameRate: rate)
    digest.addI64(tl.frameTicks)
    digest.addU64(tl.isResolved ? 1 : 0)
    if detail { print(String(format: "ticks ts=%d rate=%016llx -> %lld", ts, rate.bitPattern, tl.frameTicks)) }
    let count = Int(rng.below(40))
    let basePts: Int64
    switch rng.below(4) {
    case 0: basePts = 0
    case 1: basePts = rng.rangeI64(-1_000_000, 1_000_000)
    case 2: basePts = 1 << 45
    default: basePts = -(1 << 45)
    }
    let step = min(max(tl.frameTicks, 1), 90000)
    var pts = (0..<count).map { basePts + Int64($0) * step }
    let maxReorder = Int(rng.below(6))
    if maxReorder > 0 && pts.count > 1 {
        for i in 0..<pts.count {
            let j = min(i + Int(rng.below(UInt64(maxReorder + 1))), pts.count - 1)
            pts.swapAt(i, j)
        }
    }
    let probe = Int(rng.below(UInt64(count + 2)))
    let minDepth = Int(rng.rangeI64(-1, 4))
    let shouldResolve = rng.below(8) != 0
    if shouldResolve {
        tl.resolve(presentationTimes: Array(pts.prefix(min(probe, pts.count))), minimumDepth: minDepth)
        digest.addU64(tl.isResolved ? 1 : 0)
        tl.resolve(presentationTimes: [], minimumDepth: 9)
    }
    for (index, p) in pts.enumerated() {
        let dts = tl.decodeTime(presentationTime: p)
        digest.addI64(dts)
        if detail { print("dts[\(index)] pts=\(p) -> \(dts)") }
    }
    let dur: Double
    switch rng.below(4) {
    case 0: dur = 0.0
    case 1: dur = Double(rng.below(1000)) / 1000.0
    case 2: dur = Double(rng.below(3600)) + 0.125
    default: dur = Double(rng.below(86400))
    }
    let fps = Double(rng.below(240) + 1)
    let srList = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350, 1, 0]
    let sr = srList[Int(rng.below(UInt64(srList.count)))]
    let resv = VideoExportTimeline.reservedHeaderSize(duration: dur, frameRate: fps, audioSampleRate: sr)
    digest.addI64(resv)
    let ch = Int(rng.rangeI64(0, 6))
    let aac = VideoExportTimeline.aacDecoderConfiguration(sampleRate: sr, channels: ch)
    digest.addBytes(aac)
    if detail {
        print(String(format: "resv dur=%016llx fps=%016llx sr=%d -> %lld", dur.bitPattern, fps.bitPattern, sr, resv))
        print("aac sr=\(sr) ch=\(ch) -> \(hexBytes(aac))")
    }
    var state = VideoExportInterleaving()
    for stepIdx in 0..<32 {
        switch rng.below(9) {
        case 0: state.hasAudio.toggle()
        case 1: state.videoFinished.toggle()
        case 2: state.audioFinished.toggle()
        case 3: state.lastAudioTime = Double(rng.rangeI64(-10, 100)) * 0.25
        case 4: state.submitFrame(at: Double(rng.rangeI64(-10, 100)) * 0.25)
        case 5: state.withdrawFrame()
        case 6: state.finishFrame()
        case 7: state.raiseLimit(ifStalledSince: state.encodedFrames)
        default: state.raiseLimit(ifStalledSince: state.encodedFrames &- 1)
        }
        let bits: UInt64 = (state.isEncoderFull ? 1 : 0) | ((state.acceptsVideo ? 1 : 0) << 1) | ((state.acceptsAudio ? 1 : 0) << 2)
        digest.addU64(bits)
        digest.addI64(Int64(state.encodedFrames))
        digest.addU64(state.lastVideoTime.bitPattern)
        if detail {
            print(String(format: "interleave[%d] bits=%llu enc=%d vt=%016llx", stepIdx, bits, state.encodedFrames, state.lastVideoTime.bitPattern))
        }
    }
    if !detail { print("timeline:\(seed) \(digest.hex)") }
}

func buildMovieTracks(_ seed: UInt64) -> [VideoExportTrack] {
    var rng = Rng(seed &+ 0x4000)
    let vcfg = Data([1, 0x64, 0, 0x1f, 0xff, 0xe1, 0, 4, 0x67, 0x64, 0, 1, 0xac, 0xb2, 1, 0, 4, 0x68, 0xeb, 0xec, 0xb2])
    let acfg = Data([0x12, 0x10])
    switch seed {
    case 0: return []
    case 1: return [VideoExportTrack(format: .h264(width: 640, height: 360, timescale: 90000, configuration: vcfg)!)]
    case 2: return [
        VideoExportTrack(format: .h264(width: 640, height: 360, timescale: 90000, configuration: vcfg)!),
        VideoExportTrack(format: .aac(sampleRate: 44100, channels: 2, bitRate: 64000, configuration: acfg)!),
    ]
    case 3:
        var t = VideoExportTrack(format: .h264(width: 1, height: 1, timescale: 90000, configuration: vcfg)!)
        t.add(.init(decodeTime: 0, displayDelay: 0, size: 5, position: Int64(UInt32.max), isKeyframe: true), duration: Int64(Int32.max))
        return [t]
    case 4:
        var t = VideoExportTrack(format: .h264(width: 1, height: 1, timescale: 90000, configuration: vcfg)!)
        t.add(.init(decodeTime: 0, displayDelay: 0, size: 5, position: Int64(UInt32.max) + 1, isKeyframe: true), duration: Int64(Int32.max) + 1)
        return [t]
    case 5:
        var t = VideoExportTrack(format: .h264(width: 65535, height: 65535, timescale: 1_000_000, configuration: vcfg)!)
        let base: Int64 = (1 << 45) - 10_000
        for i: Int64 in 0..<10 {
            t.add(.init(decodeTime: base + i * 1000, displayDelay: i % 2 == 0 ? 0 : Int32.max / 2, size: Int32.max, position: (1 << 39) + i * Int64(Int32.max), isKeyframe: i == 0), duration: Int64(Int32.max))
        }
        return [t]
    case 6:
        var t = VideoExportTrack(format: .h264(width: 1920, height: 1080, timescale: 90000, configuration: vcfg)!)
        t.add(.init(decodeTime: -6000, displayDelay: 6000, size: 1000, position: 65584, isKeyframe: true), duration: 3000)
        t.add(.init(decodeTime: -3000, displayDelay: 3000, size: 1000, position: 66584, isKeyframe: false), duration: 3000)
        t.add(.init(decodeTime: 0, displayDelay: 0, size: 1000, position: 67584, isKeyframe: false), duration: 3000)
        t.add(.init(decodeTime: 3000, displayDelay: -1000, size: 1000, position: 68584, isKeyframe: false), duration: 3000)
        return [t]
    case 7:
        var t = VideoExportTrack(format: .h264(width: 320, height: 240, timescale: 1, configuration: vcfg)!)
        t.add(.init(decodeTime: -(1 << 40), displayDelay: 0, size: 10, position: 48, isKeyframe: false), duration: 0)
        return [t]
    case 8:
        var t = VideoExportTrack(format: .aac(sampleRate: 48000, channels: 1, bitRate: 0, configuration: acfg)!)
        t.add(.init(decodeTime: -2112, displayDelay: 0, size: 10, position: 48, isKeyframe: true), duration: 1024)
        return [t]
    case 9:
        var t = VideoExportTrack(format: .h264(width: 640, height: 360, timescale: 90000, configuration: vcfg)!)
        t.add(.init(decodeTime: 0, displayDelay: 0, size: 600_000, position: 65584, isKeyframe: true), duration: 3000)
        t.add(.init(decodeTime: 3000, displayDelay: 0, size: 448_575, position: 65584 + 600_000, isKeyframe: false), duration: 3000)
        t.add(.init(decodeTime: 6000, displayDelay: 0, size: 1, position: 65584 + 1_048_575, isKeyframe: false), duration: 3000)
        t.add(.init(decodeTime: 9000, displayDelay: 0, size: 7, position: 65584 + 1_048_576, isKeyframe: false), duration: 3000)
        return [t]
    case 10...15:
        let counts = [100_000, 250_000, 500_000, 1_000_000, 1_000_000, 1_000_000]
        let n = counts[Int(seed - 10)]
        let uniform = seed == 14
        let far = seed == 15
        var t = VideoExportTrack(format: .h264(width: 1920, height: 1080, timescale: 90000, configuration: vcfg)!)
        var pos: Int64 = far ? Int64(UInt32.max) - 10_000 : 65584
        var dts: Int64 = -3000
        for i in 0..<n {
            let sz: Int32 = uniform ? 512 : Int32(200 + (i * 73) % 1500)
            let delay: Int32 = seed == 13 ? Int32((i % 4) * 3000) : 0
            let kf = (i % 60) == 0
            t.add(.init(decodeTime: dts, displayDelay: delay, size: sz, position: pos, isKeyframe: kf), duration: 3000)
            pos += Int64(sz)
            if i % 500 == 499 { pos += 1024 }
            dts += 3000
        }
        return [t]
    default:
        let trackCount = 1 + Int(rng.below(3))
        var tracks: [VideoExportTrack] = []
        var pos: Int64 = rng.below(6) == 0 ? Int64(UInt32.max) - Int64(rng.below(5000)) : rng.rangeI64(48, 100_000)
        for ti in 0..<trackCount {
            let isVideo = ti == 0 ? rng.below(4) != 0 : rng.below(4) == 0
            let format: VideoExportTrackFormat
            if isVideo {
                let w = Int(rng.rangeI64(1, 4096))
                let h = Int(rng.rangeI64(1, 4096))
                let ts = [1, 1000, 24000, 30000, 90000, 1_000_000][Int(rng.below(6))]
                format = .h264(width: w, height: h, timescale: ts, configuration: vcfg)!
            } else {
                let sr = [8000, 16000, 22050, 44100, 48000, 65535][Int(rng.below(6))]
                let ch = Int(rng.rangeI64(1, 2))
                let br = [0, 32000, 64000, 128000, 320000][Int(rng.below(5))]
                format = .aac(sampleRate: sr, channels: ch, bitRate: br, configuration: acfg)!
            }
            var track = VideoExportTrack(format: format)
            let n: Int
            switch rng.below(8) {
            case 0: n = 0
            case 1: n = 1
            case 2: n = Int(rng.below(20))
            case 3...5: n = Int(rng.below(300))
            case 6: n = Int(rng.below(5000))
            default: n = Int(rng.below(25000))
            }
            let uniformSize = rng.below(3) == 0
            let fixedSize = Int32(rng.rangeI64(1, 50_000))
            let allKf = rng.below(4) == 0
            let noKf = !allKf && rng.below(4) == 0
            let hasDelay = rng.below(2) == 0
            var dts: Int64
            switch rng.below(5) {
            case 0: dts = 0
            case 1: dts = -rng.rangeI64(1, 20_000)
            case 2: dts = rng.rangeI64(1, 100_000)
            case 3: dts = 1 << 35
            default: dts = -(1 << 30)
            }
            for i in 0..<n {
                let sz: Int32 = uniformSize ? fixedSize : (rng.below(40) == 0 ? Int32(rng.rangeI64(500_000, 1_200_000)) : Int32(rng.rangeI64(1, 4000)))
                let delay: Int32 = hasDelay ? Int32(rng.rangeI64(0, 18000)) : 0
                let dur = rng.rangeI64(0, 6000)
                let kf = allKf ? true : (noKf ? false : (i == 0 || rng.below(15) == 0))
                track.add(.init(decodeTime: dts, displayDelay: delay, size: sz, position: pos, isKeyframe: kf), duration: dur)
                pos += Int64(sz)
                if rng.below(20) == 0 { pos += rng.rangeI64(1, 4096) }
                dts += rng.rangeI64(1, 6000)
            }
            tracks.append(track)
        }
        return tracks
    }
}

func runMovieCase(_ seed: UInt64, detail: Bool) {
    let tracks = buildMovieTracks(seed)
    let bytes = VideoExportBoxes.movie(tracks: tracks)
    if detail {
        print("tracks \(tracks.count)")
        for (ti, t) in tracks.enumerated() {
            print("track[\(ti)] samples=\(t.samples.count) bytes=\(t.byteCount) end=\(t.endTime) dur=\(t.duration) br=\(t.bitRate) end_ms=\(t.endMilliseconds)")
            for (ei, e) in t.edits.enumerated() {
                print("track[\(ti)].edit[\(ei)] \(e.duration) \(e.mediaTime)")
            }
            let chunks = t.chunks
            print("track[\(ti)].chunks \(chunks.count)")
            for (ci, c) in chunks.prefix(64).enumerated() {
                print("track[\(ti)].chunk[\(ci)] \(c.position) \(c.sampleCount)")
            }
        }
        print("moov_len \(bytes.count)")
        var off = 0
        while off < bytes.count {
            let end = min(off + 32, bytes.count)
            print(String(format: "moov[%08x] %@", off, hexBytes(Array(bytes[off..<end]))))
            off = end
        }
    } else {
        var digest = Digest()
        for t in tracks {
            digest.addI64(t.byteCount)
            digest.addI64(t.endTime)
            digest.addI64(t.duration)
            digest.addI64(t.bitRate)
            digest.addI64(t.endMilliseconds)
            for e in t.edits {
                digest.addI64(e.duration)
                digest.addI64(e.mediaTime)
            }
            for c in t.chunks {
                digest.addI64(c.position)
                digest.addU64(UInt64(c.sampleCount))
            }
        }
        digest.addBytes(bytes)
        print("movie:\(seed) \(bytes.count) \(digest.hex)")
    }
}

let args = CommandLine.arguments
if args.count >= 3 && args[1] == "--detail" {
    let parts = args[2].split(separator: ":", maxSplits: 1)
    if parts.count == 2, let seed = UInt64(parts[1]) {
        switch parts[0] {
        case "format": runFormatCase(seed, detail: true)
        case "boxes": runBoxesCase(seed, detail: true)
        case "timeline": runTimelineCase(seed, detail: true)
        case "movie": runMovieCase(seed, detail: true)
        default: break
        }
    }
} else {
    let movieCount = args.count >= 2 ? (UInt64(args[1]) ?? 516) : 516
    for seed in UInt64(0)..<25 { runFormatCase(seed, detail: false) }
    for seed in UInt64(0)..<10 { runBoxesCase(seed, detail: false) }
    for seed in UInt64(0)..<2000 { runTimelineCase(seed, detail: false) }
    for seed in UInt64(0)..<movieCount { runMovieCase(seed, detail: false) }
}
"""


def scratch_root(repo: Path) -> Path:
    parent_out = repo.parent / "out"
    if parent_out.is_dir():
        return parent_out
    return Path(tempfile.gettempdir()) / "telegram-rust-compare"


def build_swift(repo: Path, scratch: Path) -> Path:
    pkg_dir = scratch / "compare-movie-file-pkg"
    src_dir = pkg_dir / "Sources" / "swift-compare"
    src_dir.mkdir(parents=True, exist_ok=True)
    platform_services = (repo / "packages" / "PlatformServices").resolve()
    manifest = f"""// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SwiftCompareMovie",
    platforms: [.macOS(.v10_13)],
    dependencies: [
        .package(path: "{platform_services}"),
    ],
    targets: [
        .executableTarget(
            name: "swift-compare",
            dependencies: [
                .product(name: "PlatformServices", package: "PlatformServices"),
            ]
        ),
    ]
)
"""
    manifest_path = pkg_dir / "Package.swift"
    if not manifest_path.exists() or manifest_path.read_text() != manifest:
        manifest_path.write_text(manifest)
    main_path = src_dir / "main.swift"
    if not main_path.exists() or main_path.read_text() != SWIFT_MAIN:
        main_path.write_text(SWIFT_MAIN)
    build_dir = scratch / "swift-compare-movie"
    subprocess.run(
        [
            "swift",
            "build",
            "--package-path",
            str(pkg_dir),
            "-c",
            "release",
            "-Xswiftc",
            "-enable-testing",
            "-j",
            "6",
            "--disable-sandbox",
            "--scratch-path",
            str(build_dir),
        ],
        check=True,
    )
    return build_dir / "release" / "swift-compare"


def build_rust(repo: Path, scratch: Path) -> Path:
    target_dir = Path(os.environ.get("CARGO_TARGET_DIR", str(scratch / "cargo-overflow")))
    env = os.environ.copy()
    env["CARGO_TARGET_DIR"] = str(target_dir)
    env["CARGO_BUILD_JOBS"] = "6"
    flags = env.get("RUSTFLAGS", "")
    env["RUSTFLAGS"] = (flags + " -C overflow-checks=on").strip()
    subprocess.run(
        [
            "cargo",
            "build",
            "--manifest-path",
            str(repo / "rust" / "Cargo.toml"),
            "-p",
            "movie-file",
            "--example",
            "movie_file_compare",
            "--release",
        ],
        env=env,
        check=True,
    )
    return target_dir / "release" / "examples" / "movie_file_compare"


def report_detail(swift_bin: Path, rust_bin: Path, case_id: str) -> None:
    s_out = subprocess.check_output([str(swift_bin), "--detail", case_id], text=True).splitlines()
    r_out = subprocess.check_output([str(rust_bin), "--detail", case_id], text=True).splitlines()
    for index in range(max(len(s_out), len(r_out))):
        sl = s_out[index] if index < len(s_out) else "<eof>"
        rl = r_out[index] if index < len(r_out) else "<eof>"
        if sl != rl:
            place = sl.split(" ", 1)[0] if sl != "<eof>" else rl.split(" ", 1)[0]
            if sl.startswith("moov[") and rl.startswith("moov["):
                sh = sl.split(" ", 1)[1]
                rh = rl.split(" ", 1)[1]
                base = int(sl[5:13], 16)
                for bi in range(0, max(len(sh), len(rh)), 2):
                    sb = sh[bi : bi + 2] or "<eof>"
                    rb = rh[bi : bi + 2] or "<eof>"
                    if sb != rb:
                        print(f"case: {case_id}")
                        print(f"place: moov byte {base + bi // 2}")
                        print(f"swift: 0x{sb}")
                        print(f"rust: 0x{rb}")
                        return
            print(f"case: {case_id}")
            print(f"place: {place} (line {index + 1})")
            print(f"swift: {sl}")
            print(f"rust: {rl}")
            return


def main() -> int:
    crate = Path(__file__).resolve().parent
    repo = crate.parent.parent
    scratch = scratch_root(repo)
    record_path = None
    movie_count = "516"
    args = sys.argv[1:]
    i = 0
    while i < len(args):
        if args[i] == "--record" and i + 1 < len(args):
            record_path = Path(args[i + 1])
            i += 2
        else:
            movie_count = args[i]
            i += 1
    swift_bin = build_swift(repo, scratch)
    rust_bin = build_rust(repo, scratch)
    s_proc = subprocess.Popen([str(swift_bin), movie_count], stdout=subprocess.PIPE, text=True)
    r_proc = subprocess.Popen([str(rust_bin), movie_count], stdout=subprocess.PIPE, text=True)
    assert s_proc.stdout is not None and r_proc.stdout is not None
    recorded = []
    compared = 0
    while True:
        sl = s_proc.stdout.readline()
        rl = r_proc.stdout.readline()
        if not sl and not rl:
            break
        sl_s = sl.rstrip("\n")
        rl_s = rl.rstrip("\n")
        if sl_s != rl_s:
            s_proc.kill()
            r_proc.kill()
            case_id = (sl_s or rl_s).split(" ", 1)[0]
            print(f"DIFF at summary line {compared + 1}")
            print(f"summary swift: {sl_s}")
            print(f"summary rust:  {rl_s}")
            report_detail(swift_bin, rust_bin, case_id)
            return 1
        if record_path is not None:
            recorded.append(sl_s)
        compared += 1
    s_rc = s_proc.wait()
    r_rc = r_proc.wait()
    if s_rc != 0 or r_rc != 0:
        print(f"exit codes differ or failed: swift={s_rc} rust={r_rc}")
        return 1
    if record_path is not None:
        record_path.parent.mkdir(parents=True, exist_ok=True)
        record_path.write_text("\n".join(recorded) + "\n")
    print(f"OK: compared {compared} movie-file cases with 0 differences")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
