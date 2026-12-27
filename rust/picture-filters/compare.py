#!/usr/bin/env python3
import argparse
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CRATE = Path(__file__).resolve().parent
SWIFT_SRC = ROOT / "packages/PlatformServices/Sources/PlatformServices"

SWIFT_FILES = [
    "PlatformColor.swift",
    "PlatformGeometry.swift",
    "PlatformPixelBuffer.swift",
    "PlatformImage.swift",
    "PlatformPictures.swift",
    "PictureAdjustments.swift",
    "PictureEnhancement.swift",
    "PictureFilters.swift",
    "PictureReduction.swift",
    "PictureVignetteAndGrain.swift",
    "PixelAverage.swift",
    "HeadlessPictures.swift",
]

SWIFT_HARNESS = r'''
import Foundation

public protocol PlatformServicing: AnyObject {}

struct Rng {
    var state: UInt64
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
    mutating func u8() -> UInt8 { UInt8(truncatingIfNeeded: next() >> 16) }
    mutating func unit() -> Float { Float(next() & 0xffff) / 65535.0 }
}

func fnv(_ bytes: [UInt8]) -> UInt64 {
    var h: UInt64 = 0xcbf29ce484222325
    for b in bytes { h = (h ^ UInt64(b)) &* 0x100000001b3 }
    return h
}

func fnvInks(_ inks: [SIMD4<Float>]) -> UInt64 {
    var h: UInt64 = 0xcbf29ce484222325
    for v in inks {
        for bits in [v.x.bitPattern, v.y.bitPattern, v.z.bitPattern, v.w.bitPattern] {
            h = (h ^ UInt64(bits & 0xff)) &* 0x100000001b3
            h = (h ^ UInt64((bits >> 8) & 0xff)) &* 0x100000001b3
            h = (h ^ UInt64((bits >> 16) & 0xff)) &* 0x100000001b3
            h = (h ^ UInt64((bits >> 24) & 0xff)) &* 0x100000001b3
        }
    }
    return h
}

func f32Hex(_ v: Float) -> String { String(format: "%08x", v.bitPattern) }
func inkHex(_ v: SIMD4<Float>) -> String { "\(f32Hex(v.x)),\(f32Hex(v.y)),\(f32Hex(v.z)),\(f32Hex(v.w))" }
func srgbDecode(_ c: Float) -> Float { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
func srgbEncode(_ c: Float) -> Float {
    if c <= 0 { return 0 }
    if c >= 1 { return 1 }
    return c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
}

func makePicture(width: Int, height: Int, rowBytes: Int, style: Int, seed: UInt64) -> [UInt8] {
    var out = [UInt8](repeating: 0xA5, count: height * rowBytes)
    var rng = Rng(state: seed | 1)
    for y in 0..<height {
        let base = y * rowBytes
        for x in 0..<width {
            let at = base + x * 4
            switch style {
            case 0:
                out[at] = 112; out[at + 1] = 168; out[at + 2] = 64; out[at + 3] = 255
            case 1:
                let r = width > 1 ? UInt8(x * 255 / (width - 1)) : 128
                let g = height > 1 ? UInt8(y * 255 / (height - 1)) : 128
                let b = UInt8((Int(r) + Int(g)) / 2)
                out[at] = r; out[at + 1] = g; out[at + 2] = b; out[at + 3] = 255
            case 2:
                let a = rng.u8()
                out[at] = min(rng.u8(), a); out[at + 1] = min(rng.u8(), a); out[at + 2] = min(rng.u8(), a); out[at + 3] = a
            default:
                let a: UInt8 = (x + y) % 3 == 0 ? 0 : UInt8((x * 13 + y * 29) % 256)
                out[at] = min(UInt8((x * 7) % 256), a)
                out[at + 1] = min(UInt8((y * 11) % 256), a)
                out[at + 2] = min(UInt8(((x ^ y) * 5) % 256), a)
                out[at + 3] = a
            }
        }
    }
    return out
}

func rgbaToInk(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8) -> SIMD4<Float> {
    if a == 0 { return .zero }
    return SIMD4(Float(min(r, a)), Float(min(g, a)), Float(min(b, a)), Float(a)) / 255
}

func inkToRgba(_ p: SIMD4<Float>) -> (UInt8, UInt8, UInt8, UInt8) {
    func ch(_ v: Float) -> UInt8 { UInt8(min(255, max(0, v * 255)).rounded()) }
    return (ch(p.x), ch(p.y), ch(p.z), ch(p.w))
}

func colored(_ p: SIMD4<Float>, _ f: (SIMD4<Float>) -> SIMD4<Float>) -> SIMD4<Float> {
    p.w > 0 ? f(p / p.w) * p.w : .zero
}

func stripPadding(_ pixels: [UInt8], width: Int, height: Int, rowBytes: Int) -> [UInt8] {
    if rowBytes == width * 4 { return pixels }
    var packed = [UInt8]()
    packed.reserveCapacity(width * height * 4)
    for y in 0..<height {
        packed.append(contentsOf: pixels[y * rowBytes ..< y * rowBytes + width * 4])
    }
    return packed
}

func restorePadding(_ packed: [UInt8], into template: [UInt8], width: Int, height: Int, rowBytes: Int) -> [UInt8] {
    if rowBytes == width * 4 { return packed }
    var out = template
    for y in 0..<height {
        let dst = y * rowBytes, src = y * width * 4
        for i in 0..<(width * 4) { out[dst + i] = packed[src + i] }
    }
    return out
}

func makeCube(dimension: Int, seed: UInt64) -> Data {
    var rng = Rng(state: seed | 1)
    var data = Data(capacity: dimension * dimension * dimension * 16)
    for _ in 0..<(dimension * dimension * dimension) {
        let a = rng.unit()
        for c in [rng.unit() * a, rng.unit() * a, rng.unit() * a, a] {
            let bits = c.bitPattern
            data.append(contentsOf: [UInt8(bits & 0xff), UInt8((bits >> 8) & 0xff), UInt8((bits >> 16) & 0xff), UInt8((bits >> 24) & 0xff)])
        }
    }
    return data
}

func emit(_ id: String, _ payload: String, dumpCase: String?, dumpPath: String?, dumpBytes: (() -> [UInt8])? = nil) {
    if let dc = dumpCase, dc == id, let dp = dumpPath, let make = dumpBytes {
        try? Data(make()).write(to: URL(fileURLWithPath: dp))
    }
    print("\(id) \(payload)")
    fflush(stdout)
}

@main enum Main {
    static func main() {
        let args = CommandLine.arguments
        let quick = args.contains("--quick")
        var dumpCase: String? = nil
        var dumpPath: String? = nil
        if let idx = args.firstIndex(of: "--dump"), idx + 2 < args.count {
            dumpCase = args[idx + 1]
            dumpPath = args[idx + 2]
        }
        let pictures = HeadlessPictures()
        let testPixels: [SIMD4<Float>] = [
            SIMD4(0, 0, 0, 0), SIMD4(0, 0, 0, 1), SIMD4(1, 1, 1, 1),
            SIMD4(40.0/255, 90.0/255, 200.0/255, 1), SIMD4(220.0/255, 180.0/255, 60.0/255, 1),
            SIMD4(15.0/255, 12.0/255, 30.0/255, 1), SIMD4(64.0/255, 32.0/255, 16.0/255, 128.0/255),
            SIMD4(-0.2, 0.5, 1.3, 0.8), SIMD4(0.5, 0.5, 0.5, -0.1),
            SIMD4(.nan, 0.3, 0.7, 1.0), SIMD4(0.3, 0.6, 0.9, .nan), SIMD4(0.8, 0.4, 0.2, 1.5),
        ]
        let levels: [Double] = [-2, -1, -0.5, -0.01, -0.005, 0, 0.005, 0.006, 0.01, 0.5, 1, 2, .nan, .infinity]
        let sliderNames = ["shadows", "highlights", "contrast", "fade", "saturation", "exposure", "warmth", "vignette", "shadowsTint", "highlightsTint", "all"]
        for (si, sname) in sliderNames.enumerated() {
            for (li, val) in levels.enumerated() {
                var adj = PlatformPictureAdjustments()
                adj.shadowsColor = SIMD3(0.2, 0.6, 0.8)
                adj.highlightsColor = SIMD3(0.9, 0.5, 0.3)
                switch si {
                case 0: adj.shadows = val
                case 1: adj.highlights = val
                case 2: adj.contrast = val
                case 3: adj.fade = val
                case 4: adj.saturation = val
                case 5: adj.exposure = val
                case 6: adj.warmth = val
                case 7: adj.vignette = val
                case 8: adj.shadowsTint = val
                case 9: adj.highlightsTint = val
                default:
                    adj.shadows = val; adj.highlights = -val * 0.5; adj.contrast = val; adj.fade = val
                    adj.saturation = val; adj.exposure = val; adj.warmth = val; adj.vignette = val
                    adj.shadowsTint = val; adj.highlightsTint = val
                }
                let ext = NSMakeRect(-5.5, 3.25, 12, 9)
                let id = "adj_\(sname)_\(li)"
                if let f = PictureAdjustmentFilter(extent: ext, adj) {
                    let vals = testPixels.enumerated().map { idx, px in
                        inkHex(f.apply(px, ext.origin.x + Double(idx) * 1.1 - 1.0, ext.origin.y + Double(idx) * 0.7 - 0.5))
                    }.joined(separator: ";")
                    emit(id, "ok \(adj.isNeutral) \(adj.isFinite) \(vals)", dumpCase: dumpCase, dumpPath: dumpPath)
                } else {
                    emit(id, "nil \(adj.isNeutral) \(adj.isFinite)", dumpCase: dumpCase, dumpPath: dumpPath)
                }
            }
        }

        let vgLevels: [Double] = [-2, -1, -0.5, -0.01, 0, 0.01, 0.5, 1, 2, .nan]
        for (vi, v) in vgLevels.enumerated() {
            for (gi, g) in [-1.0, 0.0, 0.01, 0.5, 1.0, 2.0, .nan].enumerated() {
                let ext = NSMakeRect(-4, 7, 17, 13)
                let id = "vg_\(vi)_\(gi)"
                if var f = PictureVignetteAndGrain(extent: ext, vignette: v, grain: g) {
                    let vals = testPixels.enumerated().map { idx, px in
                        inkHex(f.apply(px, ext.origin.x + Double(idx) * 1.5 + 0.5, ext.origin.y + Double(idx) * 1.1 + 0.5))
                    }.joined(separator: ";")
                    emit(id, "ok \(vals)", dumpCase: dumpCase, dumpPath: dumpPath)
                } else {
                    emit(id, "nil", dumpCase: dumpCase, dumpPath: dumpPath)
                }
            }
        }

        for (hi, h) in [-0.5, 0.0, 0.01, 0.5, 1.0, 1.5, .nan].enumerated() {
            for (si, s) in [-2.0, -1.0, -0.5, -0.01, 0.0, 0.01, 0.5, 1.0, 2.0, .nan].enumerated() {
                let id = "hs_\(hi)_\(si)"
                if h.isFinite && s.isFinite {
                    let f = PictureHighlightsAndShadows(highlights: Float(min(1, max(0, h))), shadows: Float(min(1, max(-1, s))))
                    let a = testPixels.map { inkHex(f.apply($0, linear: false)) }.joined(separator: ";")
                    let b = testPixels.map { inkHex(f.apply($0, linear: true)) }.joined(separator: ";")
                    emit(id, "ok \(a)|\(b)", dumpCase: dumpCase, dumpPath: dumpPath)
                } else {
                    emit(id, "nil", dumpCase: dumpCase, dumpPath: dumpPath)
                }
            }
        }

        for (ni, n) in [0.0, 1666.0, 1667.0, 2222.0, 4000.0, 6500.0, 25000.0, 25001.0, .nan, .infinity].enumerated() {
            for (ti, t) in [1666.0, 1667.0, 4200.0, 6500.0, 8800.0, 25000.0, 25001.0, .nan].enumerated() {
                let id = "wb_\(ni)_\(ti)"
                if let f = PictureWhiteBalance(neutral: n, target: t) {
                    let a = testPixels.map { inkHex(f.apply($0, linear: false)) }.joined(separator: ";")
                    let b = testPixels.map { inkHex(f.apply($0, linear: true)) }.joined(separator: ";")
                    emit(id, "ok \(a)|\(b)", dumpCase: dumpCase, dumpPath: dumpPath)
                } else {
                    emit(id, "nil", dumpCase: dumpCase, dumpPath: dumpPath)
                }
            }
        }

        let curveInputs: [Float] = [-1, -0.01, 0, 0.01, 0.25, 0.5, 0.75, 1, 1.5, .nan, .infinity, -.infinity]
        for (ki, k) in [[Float(0), 0.25, 0.5, 0.75, 1], [0.06, 0.17, 0.62, 0.92, 1], [0, 0.01, 0.5, 1, 1], [-0.2, 0.5, 1.2, 0.3, 0.9]].enumerated() {
            let c = PictureCurve(k[0], k[1], k[2], k[3], k[4])
            let vals = curveInputs.map { f32Hex(c.value($0)) }.joined(separator: ";")
            emit("curve_\(ki)", "ok \(vals)", dumpCase: dumpCase, dumpPath: dumpPath)
        }

        for (ci, dim) in [1, 2, 3, 16, 129].enumerated() {
            let id = "cube_\(ci)"
            let data = (2...128).contains(dim) ? makeCube(dimension: dim, seed: UInt64(dim) ^ 0x99) : Data(repeating: 0, count: 16)
            if let cube = PictureColorCube(data, dimension: dim) {
                let vals = testPixels.map { inkHex(cube.lookup($0)) }.joined(separator: ";")
                emit(id, "ok \(vals)", dumpCase: dumpCase, dumpPath: dumpPath)
            } else {
                emit(id, "nil", dumpCase: dumpCase, dumpPath: dumpPath)
            }
        }

        for (gi, (w, h, sigma, maxB, maxW)) in [
            (1, 1, 0.0, 1_000_000, 1_000_000), (1, 1, 0.01, 1_000_000, 1_000_000),
            (1, 1, 0.5, 1_000_000, 1_000_000), (1, 1, 1.0, 1_000_000, 1_000_000),
            (17, 13, 0.5, 1_000_000, 1_000_000), (17, 13, 3.5, 1_000_000, 1_000_000),
            (17, 13, 3.5, 3_000, 1_000_000), (23, 19, 15.0, 2_000, 1_000_000),
            (23, 19, 30.0, 1_200, 1_000_000), (23, 19, 64.0, 1_000, 1_000_000),
            (13, 11, 83.0, 1_000_000, 1_000_000), (13, 11, 128.0, 1_000_000, 1_000_000),
            (13, 11, 129.0, 1_000_000, 1_000_000), (13, 11, -1.0, 1_000_000, 1_000_000),
            (13, 11, Double.nan, 1_000_000, 1_000_000), (13, 11, Double.infinity, 1_000_000, 1_000_000),
        ].enumerated() {
            let id = "gauss_unit_\(gi)"
            var rng = Rng(state: UInt64(gi + 1) &* 0x517cc1b727220a95)
            let src = (0..<(w * h)).map { _ in SIMD4<Float>(rng.unit(), rng.unit(), rng.unit(), rng.unit()) }
            if let g = PictureGaussian(width: w, height: h, sigma: sigma, cost: 1, reserve: { $0 <= maxB && $1 <= maxW }) {
                let out = g.apply { x, y in src[max(0, min(h - 1, y)) * w + max(0, min(w - 1, x))] }
                emit(id, String(format: "ok %d %d %d %d %016llx", g.width, g.height, g.step, g.border, fnvInks(out)), dumpCase: dumpCase, dumpPath: dumpPath)
            } else {
                emit(id, "nil", dumpCase: dumpCase, dumpPath: dumpPath)
            }
        }

        let enhSample = makePicture(width: 64, height: 64, rowBytes: 64 * 4, style: 2, seed: 42)
        let enhImg = PlatformImage(width: 64, height: 64, pixels: PlatformPixels(premultipliedRGBA: Data(enhSample)))!
        let enh = PictureEnhancement(enhImg, encode: srgbEncode, decode: srgbDecode)!
        let cube16 = PictureColorCube(makeCube(dimension: 16, seed: 123), dimension: 16)!
        let curve = PictureCurve(0.06, 0.17, 0.62, 0.92, 1.0)
        let hs = PictureHighlightsAndShadows(highlights: 0.7, shadows: 0.4)
        let wb = PictureWhiteBalance(neutral: 6500, target: 4200)!
        var fullAdj = PlatformPictureAdjustments()
        fullAdj.shadows = 0.5; fullAdj.highlights = -0.3; fullAdj.contrast = 0.4; fullAdj.fade = 0.25
        fullAdj.saturation = 0.35; fullAdj.exposure = 0.2; fullAdj.warmth = 0.45; fullAdj.vignette = 0.6
        fullAdj.shadowsTint = 0.3; fullAdj.highlightsTint = 0.2
        fullAdj.shadowsColor = SIMD3(0.2, 0.5, 0.8); fullAdj.highlightsColor = SIMD3(0.9, 0.4, 0.3)

        let smallSizes: [(Int, Int, Int)] = [
            (1, 1, 4), (1, 7, 7), (7, 1, 31), (17, 13, 17 * 4 + 5), (64, 48, 64 * 4 + 13), (256, 128, 256 * 4 + 28),
        ]
        let largeSizes: [(Int, Int, Int)] = quick ? [] : [
            (1000, 1000, 1000 * 4 + 16), (4000, 3000, 4000 * 4 + 24),
        ]
        for (w, h, rb) in smallSizes + largeSizes {
            let styles = w >= 1000 ? [1, 2] : [0, 1, 2, 3]
            for style in styles {
                let seed = UInt64(w * 10007 + h * 131 + style * 17 + rb)
                let src = makePicture(width: w, height: h, rowBytes: rb, style: style, seed: seed)
                let srcHash = fnv(src)
                let ext = NSMakeRect(0, 0, CGFloat(w), CGFloat(h))

                do {
                    let id = "pic_adj_\(w)x\(h)_rb\(rb)_s\(style)"
                    if dumpCase == nil || dumpCase == id {
                        let f = PictureAdjustmentFilter(extent: ext, fullAdj)!
                        var out = src
                        for row in 0..<h {
                            let y = CGFloat(h - row) - 0.5
                            let base = row * rb
                            for col in 0..<w {
                                let at = base + col * 4
                                let c = inkToRgba(f.apply(rgbaToInk(out[at], out[at+1], out[at+2], out[at+3]), CGFloat(col) + 0.5, y))
                                out[at] = c.0; out[at+1] = c.1; out[at+2] = c.2; out[at+3] = c.3
                            }
                        }
                        emit(id, String(format: "%016llx %016llx", srcHash, fnv(out)), dumpCase: dumpCase, dumpPath: dumpPath, dumpBytes: { out })
                    }
                }

                do {
                    let id = "pic_vg_\(w)x\(h)_rb\(rb)_s\(style)"
                    if dumpCase == nil || dumpCase == id {
                        var f = PictureVignetteAndGrain(extent: ext, vignette: 0.7, grain: 0.6)!
                        var out = src
                        for row in 0..<h {
                            let y = CGFloat(h - row) - 0.5
                            let base = row * rb
                            for col in 0..<w {
                                let at = base + col * 4
                                let c = inkToRgba(f.apply(rgbaToInk(out[at], out[at+1], out[at+2], out[at+3]), CGFloat(col) + 0.5, y))
                                out[at] = c.0; out[at+1] = c.1; out[at+2] = c.2; out[at+3] = c.3
                            }
                        }
                        emit(id, String(format: "%016llx %016llx", srcHash, fnv(out)), dumpCase: dumpCase, dumpPath: dumpPath, dumpBytes: { out })
                    }
                }

                do {
                    let id = "pic_enh_\(w)x\(h)_rb\(rb)_s\(style)"
                    if dumpCase == nil || dumpCase == id {
                        var out = src
                        for row in 0..<h {
                            let base = row * rb
                            for col in 0..<w {
                                let at = base + col * 4
                                let c = inkToRgba(colored(rgbaToInk(out[at], out[at+1], out[at+2], out[at+3]), enh.apply))
                                out[at] = c.0; out[at+1] = c.1; out[at+2] = c.2; out[at+3] = c.3
                            }
                        }
                        emit(id, String(format: "%016llx %016llx", srcHash, fnv(out)), dumpCase: dumpCase, dumpPath: dumpPath, dumpBytes: { out })
                    }
                }

                do {
                    let id = "pic_cube_\(w)x\(h)_rb\(rb)_s\(style)"
                    if dumpCase == nil || dumpCase == id {
                        var out = src
                        for row in 0..<h {
                            let base = row * rb
                            for col in 0..<w {
                                let at = base + col * 4
                                let c = inkToRgba(colored(rgbaToInk(out[at], out[at+1], out[at+2], out[at+3]), cube16.lookup))
                                out[at] = c.0; out[at+1] = c.1; out[at+2] = c.2; out[at+3] = c.3
                            }
                        }
                        emit(id, String(format: "%016llx %016llx", srcHash, fnv(out)), dumpCase: dumpCase, dumpPath: dumpPath, dumpBytes: { out })
                    }
                }

                do {
                    let id = "pic_curve_\(w)x\(h)_rb\(rb)_s\(style)"
                    if dumpCase == nil || dumpCase == id {
                        var out = src
                        for row in 0..<h {
                            let base = row * rb
                            for col in 0..<w {
                                let at = base + col * 4
                                let c = inkToRgba(colored(rgbaToInk(out[at], out[at+1], out[at+2], out[at+3])) { p in SIMD4(curve.value(p.x), curve.value(p.y), curve.value(p.z), 1) })
                                out[at] = c.0; out[at+1] = c.1; out[at+2] = c.2; out[at+3] = c.3
                            }
                        }
                        emit(id, String(format: "%016llx %016llx", srcHash, fnv(out)), dumpCase: dumpCase, dumpPath: dumpPath, dumpBytes: { out })
                    }
                }

                do {
                    let id = "pic_hs_\(w)x\(h)_rb\(rb)_s\(style)"
                    if dumpCase == nil || dumpCase == id {
                        var out = src
                        for row in 0..<h {
                            let base = row * rb
                            for col in 0..<w {
                                let at = base + col * 4
                                let c = inkToRgba(colored(rgbaToInk(out[at], out[at+1], out[at+2], out[at+3])) { hs.apply($0, linear: false) })
                                out[at] = c.0; out[at+1] = c.1; out[at+2] = c.2; out[at+3] = c.3
                            }
                        }
                        emit(id, String(format: "%016llx %016llx", srcHash, fnv(out)), dumpCase: dumpCase, dumpPath: dumpPath, dumpBytes: { out })
                    }
                }

                do {
                    let id = "pic_wb_\(w)x\(h)_rb\(rb)_s\(style)"
                    if dumpCase == nil || dumpCase == id {
                        var out = src
                        for row in 0..<h {
                            let base = row * rb
                            for col in 0..<w {
                                let at = base + col * 4
                                let c = inkToRgba(colored(rgbaToInk(out[at], out[at+1], out[at+2], out[at+3])) { wb.apply($0, linear: false) })
                                out[at] = c.0; out[at+1] = c.1; out[at+2] = c.2; out[at+3] = c.3
                            }
                        }
                        emit(id, String(format: "%016llx %016llx", srcHash, fnv(out)), dumpCase: dumpCase, dumpPath: dumpPath, dumpBytes: { out })
                    }
                }

                if w <= 256 || (w == 1000 && style == 1) || (w == 4000 && style == 1) {
                    let sigma = w == 4000 ? 6.0 : 2.5
                    let id = "pic_gauss_\(w)x\(h)_rb\(rb)_s\(style)"
                    if dumpCase == nil || dumpCase == id {
                        let packed = stripPadding(src, width: w, height: h, rowBytes: rb)
                        let img = PlatformImage(width: w, height: h, pixels: PlatformPixels(premultipliedRGBA: Data(packed)))!
                        let pic = pictures.picture(img).applying(.blur(sigma: sigma))
                        let rendered = pictures.renderer(managesColor: false).image(pic, in: pic.extent)!
                        let out = restorePadding([UInt8](rendered.pixels!.premultipliedRGBA), into: src, width: w, height: h, rowBytes: rb)
                        emit(id, String(format: "%016llx %016llx", srcHash, fnv(out)), dumpCase: dumpCase, dumpPath: dumpPath, dumpBytes: { out })
                    }
                }

                if w >= 17 && h >= 13 && (w <= 256 || style == 1) {
                    let tw = max(1, w / 3), th = max(1, h / 3)
                    let id = "pic_reduce_\(w)x\(h)_to_\(tw)x\(th)_rb\(rb)_s\(style)"
                    if dumpCase == nil || dumpCase == id {
                        let packed = stripPadding(src, width: w, height: h, rowBytes: rb)
                        let img = PlatformImage(width: w, height: h, pixels: PlatformPixels(premultipliedRGBA: Data(packed)))!
                        let pic = pictures.picture(img).resized(to: NSMakeSize(CGFloat(tw), CGFloat(th)))
                        let rendered = pictures.renderer(managesColor: false).image(pic, in: pic.extent)!
                        let out = [UInt8](rendered.pixels!.premultipliedRGBA)
                        emit(id, String(format: "%016llx %016llx", srcHash, fnv(out)), dumpCase: dumpCase, dumpPath: dumpPath, dumpBytes: { out })
                    }
                }

                if w <= 256 || style == 1 {
                    let tw = max(1, w == 1 ? 3 : w / 2), th = max(1, h == 1 ? 3 : h / 2)
                    for rounded in [false, true] {
                        let id = "pic_avg_\(w)x\(h)_to_\(tw)x\(th)_r\(rounded ? 1 : 0)_s\(style)"
                        if dumpCase == nil || dumpCase == id {
                            let packed = stripPadding(src, width: w, height: h, rowBytes: rb)
                            let out = PlatformPixels.averaged(packed, from: (w, h), to: (tw, th), rounded: rounded)
                            emit(id, String(format: "%016llx %016llx", srcHash, fnv(out)), dumpCase: dumpCase, dumpPath: dumpPath, dumpBytes: { out })
                        }
                    }
                }
            }
        }
    }
}
'''

RUST_HARNESS = r'''
use telegram_picture_filters::*;

struct Rng {
    state: u64,
}

impl Rng {
    fn next(&mut self) -> u64 {
        self.state ^= self.state << 13;
        self.state ^= self.state >> 7;
        self.state ^= self.state << 17;
        self.state
    }
    fn u8(&mut self) -> u8 { (self.next() >> 16) as u8 }
    fn unit(&mut self) -> f32 { (self.next() & 0xffff) as f32 / 65535.0 }
}

fn fnv(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |h, &b| (h ^ u64::from(b)).wrapping_mul(0x100_0000_01b3))
}

fn fnv_inks(inks: &[Ink]) -> u64 {
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for v in inks {
        for &c in v {
            let bits = c.to_bits();
            for shift in [0, 8, 16, 24] {
                h = (h ^ u64::from((bits >> shift) & 0xff)).wrapping_mul(0x100_0000_01b3);
            }
        }
    }
    h
}

fn f32_hex(v: f32) -> String { format!("{:08x}", v.to_bits()) }
fn ink_hex(v: Ink) -> String { format!("{},{},{},{}", f32_hex(v[0]), f32_hex(v[1]), f32_hex(v[2]), f32_hex(v[3])) }

fn make_picture(width: usize, height: usize, row_bytes: usize, style: usize, seed: u64) -> Vec<u8> {
    let mut out = vec![0xA5u8; height * row_bytes];
    let mut rng = Rng { state: seed | 1 };
    for y in 0..height {
        let base = y * row_bytes;
        for x in 0..width {
            let at = base + x * 4;
            match style {
                0 => {
                    out[at] = 112; out[at + 1] = 168; out[at + 2] = 64; out[at + 3] = 255;
                }
                1 => {
                    let r = if width > 1 { (x * 255 / (width - 1)) as u8 } else { 128 };
                    let g = if height > 1 { (y * 255 / (height - 1)) as u8 } else { 128 };
                    let b = ((usize::from(r) + usize::from(g)) / 2) as u8;
                    out[at] = r; out[at + 1] = g; out[at + 2] = b; out[at + 3] = 255;
                }
                2 => {
                    let a = rng.u8();
                    out[at] = rng.u8().min(a); out[at + 1] = rng.u8().min(a); out[at + 2] = rng.u8().min(a); out[at + 3] = a;
                }
                _ => {
                    let a = if (x + y) % 3 == 0 { 0 } else { ((x * 13 + y * 29) % 256) as u8 };
                    out[at] = ((x * 7) % 256) as u8;
                    out[at] = out[at].min(a);
                    out[at + 1] = (((y * 11) % 256) as u8).min(a);
                    out[at + 2] = ((((x ^ y) * 5) % 256) as u8).min(a);
                    out[at + 3] = a;
                }
            }
        }
    }
    out
}

fn make_cube(dimension: usize, seed: u64) -> Vec<u8> {
    let mut rng = Rng { state: seed | 1 };
    let mut data = Vec::with_capacity(dimension * dimension * dimension * 16);
    for _ in 0..dimension * dimension * dimension {
        let a = rng.unit();
        for c in [rng.unit() * a, rng.unit() * a, rng.unit() * a, a] {
            data.extend_from_slice(&c.to_le_bytes());
        }
    }
    data
}

fn emit(id: &str, payload: String, dump_case: Option<&str>, dump_path: Option<&str>, dump_bytes: Option<&[u8]>) {
    if let (Some(dc), Some(dp), Some(bytes)) = (dump_case, dump_path, dump_bytes)
        && dc == id
    {
        let _ = std::fs::write(dp, bytes);
    }
    println!("{id} {payload}");
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let quick = args.iter().any(|a| a == "--quick");
    let mut dump_case: Option<String> = None;
    let mut dump_path: Option<String> = None;
    if let Some(pos) = args.iter().position(|a| a == "--dump")
        && pos + 2 < args.len()
    {
        dump_case = Some(args[pos + 1].clone());
        dump_path = Some(args[pos + 2].clone());
    }
    let dc = dump_case.as_deref();
    let dp = dump_path.as_deref();

    let test_pixels: [Ink; 12] = [
        [0.0, 0.0, 0.0, 0.0], [0.0, 0.0, 0.0, 1.0], [1.0, 1.0, 1.0, 1.0],
        [40.0/255.0, 90.0/255.0, 200.0/255.0, 1.0], [220.0/255.0, 180.0/255.0, 60.0/255.0, 1.0],
        [15.0/255.0, 12.0/255.0, 30.0/255.0, 1.0], [64.0/255.0, 32.0/255.0, 16.0/255.0, 128.0/255.0],
        [-0.2, 0.5, 1.3, 0.8], [0.5, 0.5, 0.5, -0.1],
        [f32::NAN, 0.3, 0.7, 1.0], [0.3, 0.6, 0.9, f32::NAN], [0.8, 0.4, 0.2, 1.5],
    ];
    let levels: [f64; 14] = [-2.0, -1.0, -0.5, -0.01, -0.005, 0.0, 0.005, 0.006, 0.01, 0.5, 1.0, 2.0, f64::NAN, f64::INFINITY];
    let slider_names = ["shadows", "highlights", "contrast", "fade", "saturation", "exposure", "warmth", "vignette", "shadowsTint", "highlightsTint", "all"];
    for (si, sname) in slider_names.iter().enumerate() {
        for (li, &val) in levels.iter().enumerate() {
            let mut adj = PictureAdjustments { shadows_color: [0.2, 0.6, 0.8], highlights_color: [0.9, 0.5, 0.3], ..Default::default() };
            match si {
                0 => adj.shadows = val,
                1 => adj.highlights = val,
                2 => adj.contrast = val,
                3 => adj.fade = val,
                4 => adj.saturation = val,
                5 => adj.exposure = val,
                6 => adj.warmth = val,
                7 => adj.vignette = val,
                8 => adj.shadows_tint = val,
                9 => adj.highlights_tint = val,
                _ => {
                    adj.shadows = val; adj.highlights = -val * 0.5; adj.contrast = val; adj.fade = val;
                    adj.saturation = val; adj.exposure = val; adj.warmth = val; adj.vignette = val;
                    adj.shadows_tint = val; adj.highlights_tint = val;
                }
            }
            let ext = Rect::new(-5.5, 3.25, 12.0, 9.0);
            let id = format!("adj_{sname}_{li}");
            if let Some(f) = AdjustmentFilter::new(ext, adj) {
                let vals: Vec<String> = test_pixels.iter().enumerate().map(|(idx, &px)| {
                    ink_hex(f.apply(px, ext.x + idx as f64 * 1.1 - 1.0, ext.y + idx as f64 * 0.7 - 0.5))
                }).collect();
                emit(&id, format!("ok {} {} {}", adj.is_neutral(), adj.is_finite(), vals.join(";")), dc, dp, None);
            } else {
                emit(&id, format!("nil {} {}", adj.is_neutral(), adj.is_finite()), dc, dp, None);
            }
        }
    }

    let vg_levels: [f64; 10] = [-2.0, -1.0, -0.5, -0.01, 0.0, 0.01, 0.5, 1.0, 2.0, f64::NAN];
    for (vi, &v) in vg_levels.iter().enumerate() {
        for (gi, &g) in [-1.0, 0.0, 0.01, 0.5, 1.0, 2.0, f64::NAN].iter().enumerate() {
            let ext = Rect::new(-4.0, 7.0, 17.0, 13.0);
            let id = format!("vg_{vi}_{gi}");
            if let Some(mut f) = VignetteAndGrain::new(ext, v, g) {
                let vals: Vec<String> = test_pixels.iter().enumerate().map(|(idx, &px)| {
                    ink_hex(f.apply(px, ext.x + idx as f64 * 1.5 + 0.5, ext.y + idx as f64 * 1.1 + 0.5))
                }).collect();
                emit(&id, format!("ok {}", vals.join(";")), dc, dp, None);
            } else {
                emit(&id, "nil".into(), dc, dp, None);
            }
        }
    }

    for (hi, &h) in [-0.5, 0.0, 0.01, 0.5, 1.0, 1.5, f64::NAN].iter().enumerate() {
        for (si, &s) in [-2.0, -1.0, -0.5, -0.01, 0.0, 0.01, 0.5, 1.0, 2.0, f64::NAN].iter().enumerate() {
            let id = format!("hs_{hi}_{si}");
            if let Some(f) = HighlightsAndShadows::new(h, s) {
                let a: Vec<String> = test_pixels.iter().map(|&px| ink_hex(f.apply(px, false))).collect();
                let b: Vec<String> = test_pixels.iter().map(|&px| ink_hex(f.apply(px, true))).collect();
                emit(&id, format!("ok {}|{}", a.join(";"), b.join(";")), dc, dp, None);
            } else {
                emit(&id, "nil".into(), dc, dp, None);
            }
        }
    }

    for (ni, &n) in [0.0, 1666.0, 1667.0, 2222.0, 4000.0, 6500.0, 25000.0, 25001.0, f64::NAN, f64::INFINITY].iter().enumerate() {
        for (ti, &t) in [1666.0, 1667.0, 4200.0, 6500.0, 8800.0, 25000.0, 25001.0, f64::NAN].iter().enumerate() {
            let id = format!("wb_{ni}_{ti}");
            if let Some(f) = WhiteBalance::new(n, t) {
                let a: Vec<String> = test_pixels.iter().map(|&px| ink_hex(f.apply(px, false))).collect();
                let b: Vec<String> = test_pixels.iter().map(|&px| ink_hex(f.apply(px, true))).collect();
                emit(&id, format!("ok {}|{}", a.join(";"), b.join(";")), dc, dp, None);
            } else {
                emit(&id, "nil".into(), dc, dp, None);
            }
        }
    }

    let curve_inputs: [f32; 12] = [-1.0, -0.01, 0.0, 0.01, 0.25, 0.5, 0.75, 1.0, 1.5, f32::NAN, f32::INFINITY, f32::NEG_INFINITY];
    for (ki, k) in [[0.0, 0.25, 0.5, 0.75, 1.0], [0.06, 0.17, 0.62, 0.92, 1.0], [0.0, 0.01, 0.5, 1.0, 1.0], [-0.2, 0.5, 1.2, 0.3, 0.9]].iter().enumerate() {
        let c = Curve::new(k[0], k[1], k[2], k[3], k[4]);
        let vals: Vec<String> = curve_inputs.iter().map(|&v| f32_hex(c.value(v))).collect();
        emit(&format!("curve_{ki}"), format!("ok {}", vals.join(";")), dc, dp, None);
    }

    for (ci, dim) in [1usize, 2, 3, 16, 129].into_iter().enumerate() {
        let id = format!("cube_{ci}");
        let data = if (2..=128).contains(&dim) { make_cube(dim, dim as u64 ^ 0x99) } else { vec![0u8; 16] };
        if let Some(cube) = ColorCube::new(&data, dim) {
            let vals: Vec<String> = test_pixels.iter().map(|&px| ink_hex(cube.lookup(px))).collect();
            emit(&id, format!("ok {}", vals.join(";")), dc, dp, None);
        } else {
            emit(&id, "nil".into(), dc, dp, None);
        }
    }

    let gauss_cases: [(usize, usize, f64, usize, usize); 16] = [
        (1, 1, 0.0, 1_000_000, 1_000_000), (1, 1, 0.01, 1_000_000, 1_000_000),
        (1, 1, 0.5, 1_000_000, 1_000_000), (1, 1, 1.0, 1_000_000, 1_000_000),
        (17, 13, 0.5, 1_000_000, 1_000_000), (17, 13, 3.5, 1_000_000, 1_000_000),
        (17, 13, 3.5, 3_000, 1_000_000), (23, 19, 15.0, 2_000, 1_000_000),
        (23, 19, 30.0, 1_200, 1_000_000), (23, 19, 64.0, 1_000, 1_000_000),
        (13, 11, 83.0, 1_000_000, 1_000_000), (13, 11, 128.0, 1_000_000, 1_000_000),
        (13, 11, 129.0, 1_000_000, 1_000_000), (13, 11, -1.0, 1_000_000, 1_000_000),
        (13, 11, f64::NAN, 1_000_000, 1_000_000), (13, 11, f64::INFINITY, 1_000_000, 1_000_000),
    ];
    for (gi, (w, h, sigma, max_b, max_w)) in gauss_cases.into_iter().enumerate() {
        let id = format!("gauss_unit_{gi}");
        let mut rng = Rng { state: (gi as u64 + 1).wrapping_mul(0x517cc1b727220a95) };
        let src: Vec<Ink> = (0..w * h).map(|_| [rng.unit(), rng.unit(), rng.unit(), rng.unit()]).collect();
        if let Some(g) = Gaussian::new(w, h, sigma, 1, |b, wk| b <= max_b && wk <= max_w) {
            let out = g.apply_slice(&src, w, h).unwrap();
            emit(&id, format!("ok {} {} {} {} {:016x}", g.width(), g.height(), g.step(), g.border(), fnv_inks(&out)), dc, dp, None);
        } else {
            emit(&id, "nil".into(), dc, dp, None);
        }
    }

    let enh_sample = make_picture(64, 64, 64 * 4, 2, 42);
    let enh = Enhancement::new(&enh_sample, 64, 64, srgb_encode, srgb_decode).unwrap();
    let cube16 = ColorCube::new(&make_cube(16, 123), 16).unwrap();
    let curve = Curve::new(0.06, 0.17, 0.62, 0.92, 1.0);
    let hs = HighlightsAndShadows::new(0.7, 0.4).unwrap();
    let wb = WhiteBalance::new(6500.0, 4200.0).unwrap();
    let full_adj = PictureAdjustments {
        shadows: 0.5, highlights: -0.3, contrast: 0.4, fade: 0.25, saturation: 0.35,
        exposure: 0.2, warmth: 0.45, vignette: 0.6, shadows_tint: 0.3, highlights_tint: 0.2,
        shadows_color: [0.2, 0.5, 0.8], highlights_color: [0.9, 0.4, 0.3],
    };

    let mut sizes: Vec<(usize, usize, usize)> = vec![
        (1, 1, 4), (1, 7, 7), (7, 1, 31), (17, 13, 17 * 4 + 5), (64, 48, 64 * 4 + 13), (256, 128, 256 * 4 + 28),
    ];
    if !quick {
        sizes.push((1000, 1000, 1000 * 4 + 16));
        sizes.push((4000, 3000, 4000 * 4 + 24));
    }
    for (w, h, rb) in sizes {
        let styles: &[usize] = if w >= 1000 { &[1, 2] } else { &[0, 1, 2, 3] };
        for &style in styles {
            let seed = (w * 10007 + h * 131 + style * 17 + rb) as u64;
            let src = make_picture(w, h, rb, style, seed);
            let src_hash = fnv(&src);
            let ext = Rect::new(0.0, 0.0, w as f64, h as f64);

            {
                let id = format!("pic_adj_{w}x{h}_rb{rb}_s{style}");
                if dc.is_none() || dc == Some(id.as_str()) {
                    let f = AdjustmentFilter::new(ext, full_adj).unwrap();
                    let mut out = src.clone();
                    assert!(f.apply_rgba(&mut out, w, h, rb));
                    emit(&id, format!("{src_hash:016x} {:016x}", fnv(&out)), dc, dp, Some(&out));
                }
            }

            {
                let id = format!("pic_vg_{w}x{h}_rb{rb}_s{style}");
                if dc.is_none() || dc == Some(id.as_str()) {
                    let f = VignetteAndGrain::new(ext, 0.7, 0.6).unwrap();
                    let mut out = src.clone();
                    assert!(f.apply_rgba(&mut out, w, h, rb));
                    emit(&id, format!("{src_hash:016x} {:016x}", fnv(&out)), dc, dp, Some(&out));
                }
            }

            {
                let id = format!("pic_enh_{w}x{h}_rb{rb}_s{style}");
                if dc.is_none() || dc == Some(id.as_str()) {
                    let mut out = src.clone();
                    assert!(enh.apply_rgba(&mut out, w, h, rb));
                    emit(&id, format!("{src_hash:016x} {:016x}", fnv(&out)), dc, dp, Some(&out));
                }
            }

            {
                let id = format!("pic_cube_{w}x{h}_rb{rb}_s{style}");
                if dc.is_none() || dc == Some(id.as_str()) {
                    let mut out = src.clone();
                    assert!(cube16.apply_rgba(&mut out, w, h, rb));
                    emit(&id, format!("{src_hash:016x} {:016x}", fnv(&out)), dc, dp, Some(&out));
                }
            }

            {
                let id = format!("pic_curve_{w}x{h}_rb{rb}_s{style}");
                if dc.is_none() || dc == Some(id.as_str()) {
                    let mut out = src.clone();
                    assert!(curve.apply_rgba(&mut out, w, h, rb));
                    emit(&id, format!("{src_hash:016x} {:016x}", fnv(&out)), dc, dp, Some(&out));
                }
            }

            {
                let id = format!("pic_hs_{w}x{h}_rb{rb}_s{style}");
                if dc.is_none() || dc == Some(id.as_str()) {
                    let mut out = src.clone();
                    assert!(hs.apply_rgba(&mut out, w, h, rb, false));
                    emit(&id, format!("{src_hash:016x} {:016x}", fnv(&out)), dc, dp, Some(&out));
                }
            }

            {
                let id = format!("pic_wb_{w}x{h}_rb{rb}_s{style}");
                if dc.is_none() || dc == Some(id.as_str()) {
                    let mut out = src.clone();
                    assert!(wb.apply_rgba(&mut out, w, h, rb, false));
                    emit(&id, format!("{src_hash:016x} {:016x}", fnv(&out)), dc, dp, Some(&out));
                }
            }

            if w <= 256 || (w == 1000 && style == 1) || (w == 4000 && style == 1) {
                let sigma = if w == 4000 { 6.0 } else { 2.5 };
                let id = format!("pic_gauss_{w}x{h}_rb{rb}_s{style}");
                if dc.is_none() || dc == Some(id.as_str()) {
                    let g = Gaussian::new(w, h, sigma, 1, |b, s| b <= 64 * 1024 * 1024 && s <= 512 * 1024 * 1024).unwrap();
                    let mut out = src.clone();
                    assert!(g.blur_rgba_into(&src, &mut out, w, h, rb));
                    let mut in_place = src.clone();
                    assert!(g.blur_rgba(&mut in_place, w, h, rb));
                    assert_eq!(in_place, out);
                    emit(&id, format!("{src_hash:016x} {:016x}", fnv(&out)), dc, dp, Some(&out));
                }
            }

            if w >= 17 && h >= 13 && (w <= 256 || style == 1) {
                let tw = (w / 3).max(1);
                let th = (h / 3).max(1);
                let id = format!("pic_reduce_{w}x{h}_to_{tw}x{th}_rb{rb}_s{style}");
                if dc.is_none() || dc == Some(id.as_str()) {
                    let mut out = vec![0u8; tw * th * 4];
                    assert!(Reduction::reduce_rgba_into(&src, w, h, rb, &mut out, tw, th, tw * 4));
                    emit(&id, format!("{src_hash:016x} {:016x}", fnv(&out)), dc, dp, Some(&out));
                }
            }

            if w <= 256 || style == 1 {
                let tw = if w == 1 { 3 } else { (w / 2).max(1) };
                let th = if h == 1 { 3 } else { (h / 2).max(1) };
                for rounded in [false, true] {
                    let id = format!("pic_avg_{w}x{h}_to_{tw}x{th}_r{}_s{style}", usize::from(rounded));
                    if dc.is_none() || dc == Some(id.as_str()) {
                        let out = averaged_strided(&src, (w, h), rb, (tw, th), tw * 4, rounded).unwrap();
                        emit(&id, format!("{src_hash:016x} {:016x}", fnv(&out)), dc, dp, Some(&out));
                    }
                }
            }
        }
    }
}
'''


def find_first_token_diff(a: str, b: str):
    ta = a.replace(";", " ").replace("|", " ").split()
    tb = b.replace(";", " ").replace("|", " ").split()
    for i, (va, vb) in enumerate(zip(ta, tb)):
        if va != vb:
            return f"token {i}", va, vb
    if len(ta) != len(tb):
        return f"length", str(len(ta)), str(len(tb))
    return "payload", a, b


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--quick", action="store_true")
    parser.add_argument("--record", type=Path)
    args = parser.parse_args()

    with tempfile.TemporaryDirectory(prefix="compare-filters-") as tmp:
        tmp_dir = Path(tmp)
        swift_main = tmp_dir / "harness.swift"
        swift_main.write_text(SWIFT_HARNESS)
        swift_bin = tmp_dir / "swift_filters"
        swift_cmd = ["swiftc", "-O", "-j", "6", *[str(SWIFT_SRC / f) for f in SWIFT_FILES], str(swift_main), "-o", str(swift_bin)]
        subprocess.run(swift_cmd, check=True)

        target_dir = Path(os.environ.get("CARGO_TARGET_DIR", str(tmp_dir / "rust-target")))
        env = dict(os.environ, RUSTFLAGS="-C overflow-checks=on", CARGO_TARGET_DIR=str(target_dir))
        subprocess.run(["cargo", "build", "--release", "-j", "6", "--manifest-path", str(CRATE / "Cargo.toml")], check=True, env=env)
        rlib = target_dir / "release/libtelegram_picture_filters.rlib"
        rust_main = tmp_dir / "main.rs"
        rust_main.write_text(RUST_HARNESS)
        rust_bin = tmp_dir / "rust_filters"
        subprocess.run(
            ["rustc", "-O", "-C", "overflow-checks=on", "--edition", "2024", "--extern", f"telegram_picture_filters={rlib}", str(rust_main), "-o", str(rust_bin)],
            check=True,
            env=env,
        )

        run_flags = ["--quick"] if args.quick else []
        swift_proc = subprocess.Popen([str(swift_bin), *run_flags], stdout=subprocess.PIPE, text=True)
        rust_proc = subprocess.Popen([str(rust_bin), *run_flags], stdout=subprocess.PIPE, text=True)
        recorded = []
        count = 0
        assert swift_proc.stdout is not None and rust_proc.stdout is not None
        while True:
            s_line = swift_proc.stdout.readline()
            r_line = rust_proc.stdout.readline()
            if not s_line and not r_line:
                break
            if not s_line or not r_line:
                print(f"case: stream_end\nplace: line {count}\nSwift value: {s_line.strip()!r}\nRust value: {r_line.strip()!r}", file=sys.stderr)
                swift_proc.kill()
                rust_proc.kill()
                sys.exit(1)
            s_line = s_line.rstrip("\n")
            r_line = r_line.rstrip("\n")
            if s_line != r_line:
                s_id, _, s_val = s_line.partition(" ")
                r_id, _, r_val = r_line.partition(" ")
                swift_proc.kill()
                rust_proc.kill()
                if s_id == r_id and s_id.startswith("pic_"):
                    s_dump = tmp_dir / "swift.bin"
                    r_dump = tmp_dir / "rust.bin"
                    subprocess.run([str(swift_bin), *run_flags, "--dump", s_id, str(s_dump)], stdout=subprocess.DEVNULL, check=True)
                    subprocess.run([str(rust_bin), *run_flags, "--dump", r_id, str(r_dump)], stdout=subprocess.DEVNULL, check=True)
                    sb = s_dump.read_bytes()
                    rb = r_dump.read_bytes()
                    for idx, (a, b) in enumerate(zip(sb, rb)):
                        if a != b:
                            print(f"case: {s_id}\nplace: byte {idx}\nSwift value: {a}\nRust value: {b}", file=sys.stderr)
                            sys.exit(1)
                    print(f"case: {s_id}\nplace: byte_len\nSwift value: {len(sb)}\nRust value: {len(rb)}", file=sys.stderr)
                    sys.exit(1)
                place, sv, rv = find_first_token_diff(s_val, r_val)
                print(f"case: {s_id}\nplace: {place}\nSwift value: {sv}\nRust value: {rv}", file=sys.stderr)
                sys.exit(1)
            recorded.append(s_line)
            count += 1
        s_code = swift_proc.wait()
        r_code = rust_proc.wait()
        if s_code != 0 or r_code != 0:
            print(f"process failed: swift={s_code} rust={r_code}", file=sys.stderr)
            sys.exit(1)
        if args.record:
            args.record.write_text("\n".join(recorded) + "\n")
        print(f"picture-filters compare: {count} cases matched bit-for-bit")


if __name__ == "__main__":
    main()
