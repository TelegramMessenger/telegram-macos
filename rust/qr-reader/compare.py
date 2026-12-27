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
SWIFT_DRAWING = ROOT / "packages/PlatformServices/Tests/PlatformServicesTests/QRCodeDrawing.swift"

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
    "PlatformQRCodeReading.swift",
    "PortableQRCodeReading.swift",
    "QRCodeCorrection.swift",
    "QRCodeFinderPatterns.swift",
    "QRCodeGrid.swift",
    "QRCodeMessage.swift",
    "QRCodePicture.swift",
    "QRCodeProjection.swift",
    "QRCodeVersion.swift",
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
    mutating func bound(_ limit: Int) -> Int { Int(next() >> 33) % limit }
    mutating func u8() -> UInt8 { UInt8(truncatingIfNeeded: next() >> 16) }
}

func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
func f64Hex(_ v: Double) -> String { String(format: "%016llx", v.bitPattern) }
func fnv(_ bytes: [UInt8]) -> UInt64 {
    var h: UInt64 = 0xcbf29ce484222325
    for b in bytes { h = (h ^ UInt64(b)) &* 0x100000001b3 }
    return h
}

func formatCodes(_ codes: [PlatformQRCode]) -> String {
    if codes.isEmpty { return "none" }
    return codes.map { c in
        "\(hex([UInt8](c.text.utf8))):\(hex([UInt8](c.bytes))):\(f64Hex(c.topLeft.x)),\(f64Hex(c.topLeft.y)),\(f64Hex(c.topRight.x)),\(f64Hex(c.topRight.y)),\(f64Hex(c.bottomLeft.x)),\(f64Hex(c.bottomLeft.y)),\(f64Hex(c.bottomRight.x)),\(f64Hex(c.bottomRight.y))"
    }.joined(separator: "|")
}

func formatMessageCompact(_ m: QRCodeMessage?) -> String {
    guard let m else { return "nil" }
    return String(format: "ok:%d:%016llx:%016llx", m.bytes.count, fnv([UInt8](m.text.utf8)), fnv(m.bytes))
}

func writeU32(_ handle: FileHandle, _ value: UInt32) {
    var v = value.littleEndian
    withUnsafeBytes(of: &v) { handle.write(Data($0)) }
}

func makeRandomOrDamaged(seed: Int, baseCodes: [[Bool]], baseSizes: [Int]) -> (Int, Int, [UInt8]) {
    var rng = Rng(state: (UInt64(seed) &+ 1) &* 0x9E3779B97F4A7C15 | 1)
    let kind = seed % 10
    if kind == 0 {
        let dims = [(1, 1), (20, 40), (40, 20), (21, 21), (25, 25), (32, 32), (48, 36)]
        let (w, h) = dims[rng.bound(dims.count)]
        let fill = rng.u8()
        return (w, h, [UInt8](repeating: fill, count: w * h * 4))
    }
    if kind == 1 || kind == 2 {
        let w = 21 + rng.bound(44), h = 21 + rng.bound(44)
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        for i in 0..<(w * h) {
            let v = rng.u8()
            rgba[i * 4] = v; rgba[i * 4 + 1] = v; rgba[i * 4 + 2] = v
        }
        return (w, h, rgba)
    }
    if kind == 3 || kind == 4 {
        let w = 28 + rng.bound(48), h = 28 + rng.bound(48)
        let block = 1 + rng.bound(6)
        let invert = rng.bound(2) == 0
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let dark = ((x / block) + (y / block)) % 2 == 0
                let v: UInt8 = (dark != invert) ? 20 : 235
                let at = (y * w + x) * 4
                rgba[at] = v; rgba[at + 1] = v; rgba[at + 2] = v
            }
        }
        return (w, h, rgba)
    }
    let idx = rng.bound(baseCodes.count)
    let size = baseSizes[idx]
    var mods = baseCodes[idx]
    let damageMode = rng.bound(6)
    if damageMode == 1 {
        let flips = 1 + rng.bound(size * 2)
        for _ in 0..<flips { mods[rng.bound(mods.count)].toggle() }
    } else if damageMode == 2 {
        let box = 1 + rng.bound(max(1, size / 2))
        let sx = rng.bound(max(1, size - box + 1)), sy = rng.bound(max(1, size - box + 1))
        let fill = rng.bound(2) == 0
        for dy in 0..<box { for dx in 0..<box { mods[(sy + dy) * size + sx + dx] = fill } }
    } else if damageMode == 3 {
        let flips = 1 + rng.bound(6)
        for _ in 0..<flips {
            let p = rng.bound(15)
            let x = p < 8 ? 8 : (p == 8 ? 7 : 14 - p)
            let y = p < 8 ? (p < 6 ? p : p + 1) : 8
            mods[y * size + x].toggle()
        }
    } else if damageMode == 4 {
        let box = 2 + rng.bound(5)
        for dy in 0..<box { for dx in 0..<box { mods[dy * size + dx] = false } }
    }
    let rot = rng.bound(4)
    let mirror = rng.bound(2) == 0
    let scale = 1 + rng.bound(3)
    let margin = rng.bound(5)
    let w = size * scale + margin * 2, h = w
    let inverted = rng.bound(4) == 0
    let dark: UInt8 = inverted ? UInt8(180 + rng.bound(76)) : UInt8(rng.bound(80))
    let light: UInt8 = inverted ? UInt8(rng.bound(80)) : UInt8(180 + rng.bound(76))
    let noise = rng.bound(3) == 0 ? rng.bound(90) : 0
    let transparent = rng.bound(8) == 0
    var rgba = [UInt8](repeating: 255, count: w * h * 4)
    for y in 0..<h {
        for x in 0..<w {
            var isDark = false
            if x >= margin && x < margin + size * scale && y >= margin && y < margin + size * scale {
                var mx = (x - margin) / scale
                var my = (y - margin) / scale
                if mirror { mx = size - 1 - mx }
                switch rot {
                case 1: (mx, my) = (my, size - 1 - mx)
                case 2: (mx, my) = (size - 1 - mx, size - 1 - my)
                case 3: (mx, my) = (size - 1 - my, mx)
                default: break
                }
                isDark = mods[my * size + mx]
            }
            var v = Int(isDark ? dark : light)
            if noise > 0 { v = min(255, max(0, v + rng.bound(2 * noise + 1) - noise)) }
            let at = (y * w + x) * 4
            if transparent {
                rgba[at] = 0; rgba[at + 1] = 0; rgba[at + 2] = 0; rgba[at + 3] = UInt8(255 - v)
            } else {
                let u = UInt8(v)
                rgba[at] = u; rgba[at + 1] = u; rgba[at + 2] = u; rgba[at + 3] = 255
            }
        }
    }
    return (w, h, rgba)
}

@main enum Main {
    static func main() throws {
        let args = CommandLine.arguments
        var randomCount = 100_000
        var paintPath: String? = nil
        if let idx = args.firstIndex(of: "--count"), idx + 1 < args.count {
            randomCount = Int(args[idx + 1]) ?? 100_000
        }
        if let idx = args.firstIndex(of: "--paint-out"), idx + 1 < args.count {
            paintPath = args[idx + 1]
        }
        let reader = PortableQRCodeReading.shared

        for number in 1...40 {
            let version = QRCodeVersion(number)!
            for level in 0..<4 {
                let blocks = version.blocks(level), across = version.centers.count
                let free = (16 * number + 128) * number + 64 - (number == 1 ? 0 : (25 * across - 10) * across - 55) - (number < 7 ? 0 : 36)
                let count = max(1, (free / 8 - blocks.count * blocks.checkLength - (number < 10 ? 2 : 3)) / 4)
                let payload = (0..<count).map { UInt8(truncatingIfNeeded: $0 * 7 + number + level * 13) }
                for mask in 0..<8 {
                    let drawing = QRCodeDrawing([.bytes(payload)], version: version, level: level, mask: mask)
                    let msg = version.message(in: drawing.modules)
                    print("vlm_\(number)_\(level)_\(mask) \(formatMessageCompact(msg))")
                }
            }
        }

        let modeCases: [(String, [QRCodeDrawing.Part], Int)] = [
            ("digits", [.digits("01234567890123456789")], 1),
            ("letters", [.letters("HELLO WORLD $%*+-./:123")], 2),
            ("bytes_utf8", [.bytes(Array("Hello Щ€😀 café".utf8))], 3),
            ("kanji", [.characters([0x0D9F, 0x1AAA, 0x0000, 0x0100])], 2),
            ("mixed_v9", [.digits("31415926535"), .letters("LOOM: $%*+-./9"), .characters([0x0D9F, 0x1AAA]), .bits(0x71A, count: 12), .bytes(Array("Щ€😀".utf8))], 9),
            ("mixed_v10", [.digits("31415926535"), .letters("LOOM: $%*+-./9"), .characters([0x0D9F, 0x1AAA]), .bits(0x71A, count: 12), .bytes(Array("Щ€😀".utf8))], 10),
            ("mixed_v27", [.digits("31415926535"), .letters("LOOM: $%*+-./9"), .characters([0x0D9F, 0x1AAA]), .bits(0x71A, count: 12), .bytes(Array("Щ€😀".utf8))], 27),
            ("bom_only", [.bytes([0xEF, 0xBB, 0xBF])], 1),
            ("bom_text", [.bytes([0xEF, 0xBB, 0xBF, 0x41, 0x42])], 1),
            ("bom_double", [.bytes([0xEF, 0xBB, 0xBF, 0xEF, 0xBB, 0xBF])], 1),
            ("eci_latin1", [.bits(0x703, count: 12), .bytes([0x63, 0x61, 0x66, 0xE9])], 2),
            ("eci_latin2", [.bits(0x704, count: 12), .bytes([0xA1, 0xB1, 0xC6, 0xE6])], 2),
            ("eci_sjis", [.bits(0x714, count: 12), .bytes([0x81, 0x7F, 0x93, 0x5F, 0xB1, 0x5C, 0x7E])], 2),
            ("eci_cp1250_ok", [.bits(0x715, count: 12), .bytes([0x80, 0xB9, 0x9C])], 2),
            ("eci_cp1250_bad", [.bits(0x715, count: 12), .bytes([0x81])], 2),
            ("eci_cp1251_ok", [.bits(0x716, count: 12), .bytes([0xCF, 0xF0, 0xA8])], 2),
            ("eci_cp1251_bad", [.bits(0x716, count: 12), .bytes([0x98])], 2),
            ("eci_cp1252_ok", [.bits(0x717, count: 12), .bytes([0x80, 0x99, 0xE9])], 2),
            ("eci_cp1252_bad", [.bits(0x717, count: 12), .bytes([0x8D])], 2),
            ("eci_ascii_bad", [.bits(0x71B, count: 12), .bytes([0x80])], 2),
            ("fnc1", [.bits(5, count: 4), .letters("10%%5%"), .bytes([0x25])], 2),
            ("bad_mode", [.bits(13, count: 4)], 1),
        ]
        for (name, parts, v) in modeCases {
            let data = QRCodeDrawing.codewords(QRCodeDrawing.content(parts, version: v), count: 40)
            print("msg_\(name) \(formatMessageCompact(QRCodeMessage(data, version: v)))")
        }

        var msgRng = Rng(state: 0xABCDEF0123456789)
        for i in 0..<2000 {
            let len = msgRng.bound(40)
            let v = [1, 9, 10, 26, 27, 40][msgRng.bound(6)]
            let bytes = (0..<len).map { _ in msgRng.u8() }
            print("rmsg_\(i) \(formatMessageCompact(QRCodeMessage(bytes, version: v)))")
        }

        let rsData: [UInt8] = [0x10, 0x20, 0x0C, 0x56, 0x61, 0x80, 0xEC, 0x11, 0xEC, 0x11, 0xEC, 0x11, 0xEC, 0x11, 0xEC, 0x11]
        for checkLen in [7, 10, 13, 17, 22, 30] {
            let maxErr = checkLen / 2 - (checkLen <= 10 ? 1 : 0)
            let base = rsData + QRCodeCorrection.remainder(rsData, QRCodeCorrection.divisor(checkLen))
            var damaged = base
            for err in 0...(maxErr + 3) {
                let res = QRCodeCorrection.corrected(damaged, checkLength: checkLen, maximumErrors: maxErr)
                print("rs_\(checkLen)_\(err) \(res.map(hex) ?? "nil")")
                if err < damaged.count { damaged[(err * 7 + 3) % damaged.count] ^= UInt8(truncatingIfNeeded: 0x31 + err * 17) }
            }
        }

        var paintHandle: FileHandle? = nil
        if let path = paintPath {
            FileManager.default.createFile(atPath: path, contents: nil)
            paintHandle = FileHandle(forWritingAtPath: path)
        }
        func runPaint(_ name: String, _ width: Int, _ height: Int, _ rgba: [UInt8]) {
            if let h = paintHandle {
                let nameBytes = [UInt8](name.utf8)
                writeU32(h, UInt32(nameBytes.count))
                h.write(Data(nameBytes))
                writeU32(h, UInt32(width))
                writeU32(h, UInt32(height))
                h.write(Data(rgba))
            }
            let img = QRCodePainting.image(width, height, rgba)!
            print("paint_\(name) \(String(format: "%016llx", fnv(rgba))) \(formatCodes(reader.codes(in: img)))")
        }

        let link = "https://t.me/telegram"
        for (label, ver, lvl, mask, parts, turn, tilt, module, mirror, bend, soft, noise, dark, light) in [
            ("v1_digits", 1, 1, 0, [QRCodeDrawing.Part.digits("0123456789")], 0.0, 0.0, 4.0, false, 0.0, 1.0, 0, 30.0, 220.0),
            ("v2_letters", 2, 0, 1, [.letters("TELEGRAM QR 2026")], 15.0, 0.0, 4.0, false, 0.0, 1.0, 0, 30.0, 220.0),
            ("v3_kanji", 3, 2, 4, [.characters([0x0D9F, 0x1AAA])], 33.0, 0.0, 4.0, false, 0.0, 1.0, 0, 30.0, 220.0),
            ("v3_turned90", 3, 0, 2, [.bytes(Array(link.utf8))], 90.0, 0.0, 3.0, false, 0.0, 1.0, 0, 30.0, 220.0),
            ("v3_mirrored", 3, 0, 2, [.bytes(Array(link.utf8))], 180.0, 0.0, 3.0, true, 0.0, 1.0, 0, 30.0, 220.0),
            ("v7_tilted", 7, 0, 5, [.bytes(Array(link.utf8))], 12.0, 40.0, 4.0, false, 0.0, 1.0, 0, 30.0, 220.0),
            ("v12_tilted_mirror", 12, 3, 7, [.bytes(Array(link.utf8))], 200.0, 30.0, 3.0, true, 0.0, 1.0, 0, 30.0, 220.0),
            ("v3_blurred", 3, 0, 2, [.bytes(Array(link.utf8))], 20.0, 0.0, 5.0, false, 0.0, 8.0, 0, 30.0, 220.0),
            ("v3_overblurred", 3, 0, 2, [.bytes(Array(link.utf8))], 20.0, 0.0, 3.0, false, 0.0, 24.0, 0, 30.0, 220.0),
            ("v3_noisy", 3, 0, 2, [.bytes(Array(link.utf8))], 20.0, 0.0, 5.0, false, 0.0, 1.0, 90, 30.0, 220.0),
            ("v3_inverted", 3, 0, 2, [.bytes(Array(link.utf8))], 20.0, 0.0, 4.0, false, 0.0, 1.0, 0, 220.0, 30.0),
            ("v7_bent", 7, 0, 2, [.bytes(Array(link.utf8))], 20.0, 0.0, 4.0, false, 0.6, 1.0, 0, 220.0, 30.0),
            ("v25_tilted", 25, 0, 3, [.bytes(Array(link.utf8))], 17.0, 35.0, 3.0, false, 0.0, 1.0, 0, 30.0, 220.0),
            ("v40_tilted", 40, 0, 6, [.bytes(Array(link.utf8))], 45.0, 40.0, 3.0, false, 0.0, 1.0, 0, 30.0, 220.0),
        ] as [(String, Int, Int, Int, [QRCodeDrawing.Part], Double, Double, Double, Bool, Double, Double, Int, Double, Double)] {
            let d = QRCodeDrawing(parts, version: QRCodeVersion(ver)!, level: lvl, mask: mask)
            let side = Int(Double(d.size) * module * 1.6)
            var p = QRCodePainting(width: side, height: side, ground: light)
            p.add(d, QRCodePose(center: SIMD2(Double(side), Double(side)) / 2, module: module, turn: turn, tilt: tilt, distance: Double(d.size) * 1.5, isMirrored: mirror), dark: dark, light: light, softness: soft, bend: bend)
            let img = p.image(noise: noise)!
            runPaint(label, img.width, img.height, [UInt8](img.pixels!.premultipliedRGBA))
        }

        for (shareIdx, share) in [0.02, 0.08, 0.14, 0.25, 0.40].enumerated() {
            var d = QRCodeDrawing([.bytes(Array(link.utf8))], version: QRCodeVersion(5)!, level: 2, mask: 3)
            let side = Int((Double(d.size * d.size) * share).squareRoot()), start = d.size / 2 + 1
            for i in 0..<(side * side) {
                let x = start + i % side, y = start + i / side
                if x < d.size && y < d.size { d.modules[y * d.size + x] = true }
            }
            var p = QRCodePainting(width: 240, height: 240)
            p.add(d, QRCodePose(center: SIMD2(120, 120), module: 4, turn: 5))
            let img = p.image()!
            runPaint("damaged_\(shareIdx)", img.width, img.height, [UInt8](img.pixels!.premultipliedRGBA))
        }

        do {
            var p = QRCodePainting(width: 360, height: 180)
            let d1 = QRCodeDrawing([.bytes(Array("first-code".utf8))], version: QRCodeVersion(2)!, level: 0, mask: 1)
            let d2 = QRCodeDrawing([.bytes(Array("second-code".utf8))], version: QRCodeVersion(3)!, level: 2, mask: 5)
            p.add(d1, QRCodePose(center: SIMD2(90, 90), module: 4, turn: 15))
            p.add(d2, QRCodePose(center: SIMD2(270, 90), module: 3.5, turn: -25))
            let img = p.image()!
            runPaint("two_codes", img.width, img.height, [UInt8](img.pixels!.premultipliedRGBA))
        }

        do {
            var p = QRCodePainting(width: 10 * 84, height: 7 * 84)
            for i in 0..<70 {
                let center = SIMD2(Double(i % 10), Double(i / 10)) * 84 + 42
                let d = QRCodeDrawing([.bytes(Array("c\(i)".utf8))], version: QRCodeVersion(1)!, level: 0, mask: i % 8)
                p.add(d, QRCodePose(center: center, module: 2.5, turn: Double(i * 13)))
            }
            let img = p.image()!
            runPaint("cap_64", img.width, img.height, [UInt8](img.pixels!.premultipliedRGBA))
        }

        if let h = paintHandle {
            writeU32(h, 0)
            try? h.close()
        }

        var baseCodes: [[Bool]] = []
        var baseSizes: [Int] = []
        for v in [1, 2, 3, 4, 5, 7, 10] {
            let ver = QRCodeVersion(v)!
            for lvl in 0..<4 {
                let d = QRCodeDrawing([.bytes(Array("v\(v)-\(lvl)".utf8))], version: ver, level: lvl, mask: (v + lvl) % 8)
                baseCodes.append(d.modules)
                baseSizes.append(d.size)
            }
        }
        let chunkSize = 1000
        let queue = DispatchQueue(label: "qr", attributes: .concurrent)
        let lock = NSLock()
        let totalChunks = (randomCount + chunkSize - 1) / chunkSize
        var results = [[String]](repeating: [], count: totalChunks)
        let sem = DispatchSemaphore(value: 6)
        let group = DispatchGroup()
        for ci in 0..<totalChunks {
            sem.wait()
            group.enter()
            queue.async {
                let start = ci * chunkSize
                let end = min(randomCount, start + chunkSize)
                var local = [String]()
                local.reserveCapacity(end - start)
                for seed in start..<end {
                    let (w, h, rgba) = makeRandomOrDamaged(seed: seed, baseCodes: baseCodes, baseSizes: baseSizes)
                    let codes = QRCodePainting.image(w, h, rgba).map { reader.codes(in: $0) } ?? []
                    local.append("rand_\(seed) \(w)x\(h) \(String(format: "%016llx", fnv(rgba))) \(formatCodes(codes))")
                }
                lock.lock()
                results[ci] = local
                lock.unlock()
                sem.signal()
                group.leave()
            }
        }
        group.wait()
        for chunk in results {
            for line in chunk { print(line) }
        }
        fflush(stdout)
    }
}
'''

RUST_HARNESS = r'''
use std::io::Read;
use telegram_qr_reader::{Correction, QrCode, QrMessage, QrVersion, codes_in_rgba};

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
    fn bound(&mut self, limit: usize) -> usize { ((self.next() >> 33) as usize) % limit }
    fn u8(&mut self) -> u8 { (self.next() >> 16) as u8 }
}

fn hex(bytes: &[u8]) -> String { bytes.iter().map(|b| format!("{b:02x}")).collect() }
fn f64_hex(v: f64) -> String { format!("{:016x}", v.to_bits()) }
fn fnv(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |h, &b| (h ^ u64::from(b)).wrapping_mul(0x100_0000_01b3))
}

fn format_codes(codes: &[QrCode]) -> String {
    if codes.is_empty() {
        return "none".into();
    }
    codes
        .iter()
        .map(|c| {
            format!(
                "{}:{}:{},{},{},{},{},{},{},{}",
                hex(c.text.as_bytes()),
                hex(&c.bytes),
                f64_hex(c.top_left.x),
                f64_hex(c.top_left.y),
                f64_hex(c.top_right.x),
                f64_hex(c.top_right.y),
                f64_hex(c.bottom_left.x),
                f64_hex(c.bottom_left.y),
                f64_hex(c.bottom_right.x),
                f64_hex(c.bottom_right.y),
            )
        })
        .collect::<Vec<_>>()
        .join("|")
}

fn format_message_compact(m: Option<QrMessage>) -> String {
    match m {
        None => "nil".into(),
        Some(m) => format!("ok:{}:{:016x}:{:016x}", m.bytes.len(), fnv(m.text.as_bytes()), fnv(&m.bytes)),
    }
}

enum Part<'a> {
    Digits(&'a str),
    Letters(&'a str),
    Bytes(&'a [u8]),
    Characters(&'a [u32]),
    Bits(u32, usize),
}

const LETTERS: &[u8; 45] = b"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:";

fn checked_bch(value: usize, generator: usize, length: usize) -> usize {
    let mut rest = value;
    for _ in 0..length {
        rest = (rest << 1) ^ ((rest >> (length - 1)) * generator);
    }
    (value << length) | rest
}

fn encode_content(parts: &[Part<'_>], version: usize) -> Vec<bool> {
    let lengths = if version < 10 { [10, 9, 8, 8] } else if version < 27 { [12, 11, 16, 10] } else { [14, 13, 16, 12] };
    let mut bits = Vec::new();
    let put = |bits: &mut Vec<bool>, value: u32, count: usize| {
        for shift in (0..count).rev() {
            bits.push(((value >> shift) & 1) == 1);
        }
    };
    let put_group = |bits: &mut Vec<bool>, values: &[u32], kind: usize, base: u32, widths: &[usize]| {
        put(bits, 1 << kind, 4);
        put(bits, values.len() as u32, lengths[kind]);
        for chunk in values.chunks(widths.len()) {
            let v = chunk.iter().fold(0u32, |acc, &x| acc * base + x);
            put(bits, v, widths[chunk.len() - 1]);
        }
    };
    for part in parts {
        match *part {
            Part::Digits(s) => {
                let vals: Vec<u32> = s.bytes().map(|b| u32::from(b - b'0')).collect();
                put_group(&mut bits, &vals, 0, 10, &[4, 7, 10]);
            }
            Part::Letters(s) => {
                let vals: Vec<u32> = s.bytes().filter_map(|b| LETTERS.iter().position(|&c| c == b).map(|i| i as u32)).collect();
                put_group(&mut bits, &vals, 1, 45, &[6, 11]);
            }
            Part::Bytes(bs) => {
                let vals: Vec<u32> = bs.iter().map(|&b| u32::from(b)).collect();
                put_group(&mut bits, &vals, 2, 0, &[8]);
            }
            Part::Characters(cs) => {
                put_group(&mut bits, cs, 3, 0, &[13]);
            }
            Part::Bits(v, c) => put(&mut bits, v, c),
        }
    }
    bits
}

fn codewords_plain(content: &[bool], count: usize) -> Vec<u8> {
    let mut bits = content.to_vec();
    let term = (count * 8 - content.len()).min(4);
    bits.resize(bits.len() + term, false);
    let pad = (8 - bits.len() % 8) % 8;
    bits.resize(bits.len() + pad, false);
    let mut data: Vec<u8> = bits.chunks_exact(8).map(|c| c.iter().fold(0u8, |a, &b| (a << 1) | u8::from(b))).collect();
    let rem = count - data.len();
    for i in 0..rem {
        data.push(if i % 2 == 0 { 0xEC } else { 0x11 });
    }
    data
}

fn codewords_interleaved(content: &[bool], count: usize, blocks: (usize, usize)) -> Vec<u8> {
    let plain = codewords_plain(content, count - blocks.0 * blocks.1);
    let mut rest = &plain[..];
    let mut data_blocks = Vec::with_capacity(blocks.0);
    for index in 0..blocks.0 {
        let take = (count + index) / blocks.0 - blocks.1;
        data_blocks.push(rest[..take].to_vec());
        rest = &rest[take..];
    }
    let div = Correction::divisor(blocks.1).unwrap();
    let check_blocks: Vec<Vec<u8>> = data_blocks.iter().map(|b| Correction::remainder(b, &div)).collect();
    let mut result = Vec::with_capacity(count);
    for parts in [&data_blocks, &check_blocks] {
        let max_len = parts.iter().map(|p| p.len()).max().unwrap_or(0);
        for index in 0..max_len {
            for p in parts {
                if index < p.len() {
                    result.push(p[index]);
                }
            }
        }
    }
    result
}

fn draw_qr(parts: &[Part<'_>], version: &QrVersion, level: usize, mask: usize) -> Vec<bool> {
    let size = version.size();
    let last = version.centers().last().copied().unwrap_or(0);
    let mut modules = vec![false; size * size];
    let mut is_fixed = vec![false; size * size];
    let mut put = |x: isize, y: isize, is_dark: bool| {
        if x >= 0 && y >= 0 && (x as usize) < size && (y as usize) < size {
            modules[y as usize * size + x as usize] = is_dark;
            is_fixed[y as usize * size + x as usize] = true;
        }
    };
    for place in 0..size as isize {
        put(6, place, place % 2 == 0);
        put(place, 6, place % 2 == 0);
    }
    {
        let mut square = |x: isize, y: isize, rings: &[bool]| {
            let r = rings.len() as isize;
            for row in 1 - r..r {
                for col in 1 - r..r {
                    put(x + col, y + row, rings[row.abs().max(col.abs()) as usize]);
                }
            }
        };
        for (x, y) in [(3, 3), (size as isize - 4, 3), (3, size as isize - 4)] {
            square(x, y, &[true, true, false, true, false]);
        }
        for &y in version.centers() {
            for &x in version.centers() {
                if ![(6, 6), (6, last), (last, 6)].contains(&(x, y)) {
                    square(x as isize, y as isize, &[true, false, true]);
                }
            }
        }
    }
    let format = checked_bch((level << 3) | mask, 0x537, 10) ^ 0x5412;
    let number = checked_bch(version.number(), 0x1F25, 12);
    for place in 0..15 {
        let bit = ((format >> place) & 1) == 1;
        if place < 8 {
            put(8, if place < 6 { place } else { place + 1 } as isize, bit);
            put((size - 1 - place) as isize, 8, bit);
        } else {
            put(if place == 8 { 7 } else { 14 - place } as isize, 8, bit);
            put(8, (size - 15 + place) as isize, bit);
        }
    }
    put(8, (size - 8) as isize, true);
    if version.number() >= 7 {
        for place in 0..18 {
            let bit = ((number >> place) & 1) == 1;
            put((place / 3) as isize, (size - 11 + place % 3) as isize, bit);
            put((size - 11 + place % 3) as isize, (place / 3) as isize, bit);
        }
    }
    let free_bytes = is_fixed.iter().filter(|&&f| !f).count() / 8;
    let codewords = codewords_interleaved(&encode_content(parts, version.number()), free_bytes, version.blocks(level).unwrap());
    let mut place = 0usize;
    let mut pair = size - 1;
    while pair > 0 {
        let right = if pair > 6 { pair } else { pair - 1 };
        for step in 0..size {
            let y = if (right + 1) % 4 < 2 { size - 1 - step } else { step };
            for x in [right, right - 1] {
                if !is_fixed[y * size + x] {
                    let is_set = place / 8 < codewords.len() && ((codewords[place / 8] >> (7 - place % 8)) & 1) == 1;
                    modules[y * size + x] = is_set != QrVersion::is_masked(x, y, mask);
                    place += 1;
                }
            }
        }
        if pair < 2 { break; }
        pair -= 2;
    }
    modules
}

fn make_random_or_damaged(seed: usize, base_codes: &[Vec<bool>], base_sizes: &[usize]) -> (usize, usize, Vec<u8>) {
    let mut rng = Rng { state: (seed as u64).wrapping_add(1).wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1 };
    let kind = seed % 10;
    if kind == 0 {
        let dims = [(1, 1), (20, 40), (40, 20), (21, 21), (25, 25), (32, 32), (48, 36)];
        let (w, h) = dims[rng.bound(dims.len())];
        let fill = rng.u8();
        return (w, h, vec![fill; w * h * 4]);
    }
    if kind == 1 || kind == 2 {
        let w = 21 + rng.bound(44);
        let h = 21 + rng.bound(44);
        let mut rgba = vec![255u8; w * h * 4];
        for i in 0..w * h {
            let v = rng.u8();
            rgba[i * 4] = v; rgba[i * 4 + 1] = v; rgba[i * 4 + 2] = v;
        }
        return (w, h, rgba);
    }
    if kind == 3 || kind == 4 {
        let w = 28 + rng.bound(48);
        let h = 28 + rng.bound(48);
        let block = 1 + rng.bound(6);
        let invert = rng.bound(2) == 0;
        let mut rgba = vec![255u8; w * h * 4];
        for y in 0..h {
            for x in 0..w {
                let dark = ((x / block) + (y / block)) % 2 == 0;
                let v = if dark != invert { 20 } else { 235 };
                let at = (y * w + x) * 4;
                rgba[at] = v; rgba[at + 1] = v; rgba[at + 2] = v;
            }
        }
        return (w, h, rgba);
    }
    let idx = rng.bound(base_codes.len());
    let size = base_sizes[idx];
    let mut mods = base_codes[idx].clone();
    let damage_mode = rng.bound(6);
    if damage_mode == 1 {
        let flips = 1 + rng.bound(size * 2);
        for _ in 0..flips {
            let p = rng.bound(mods.len());
            mods[p] = !mods[p];
        }
    } else if damage_mode == 2 {
        let box_s = 1 + rng.bound((size / 2).max(1));
        let sx = rng.bound((size + 1 - box_s).max(1));
        let sy = rng.bound((size + 1 - box_s).max(1));
        let fill = rng.bound(2) == 0;
        for dy in 0..box_s {
            for dx in 0..box_s {
                mods[(sy + dy) * size + sx + dx] = fill;
            }
        }
    } else if damage_mode == 3 {
        let flips = 1 + rng.bound(6);
        for _ in 0..flips {
            let p = rng.bound(15);
            let x = if p < 8 { 8 } else if p == 8 { 7 } else { 14 - p };
            let y = if p < 8 { if p < 6 { p } else { p + 1 } } else { 8 };
            mods[y * size + x] = !mods[y * size + x];
        }
    } else if damage_mode == 4 {
        let box_s = 2 + rng.bound(5);
        for dy in 0..box_s {
            for dx in 0..box_s {
                mods[dy * size + dx] = false;
            }
        }
    }
    let rot = rng.bound(4);
    let mirror = rng.bound(2) == 0;
    let scale = 1 + rng.bound(3);
    let margin = rng.bound(5);
    let w = size * scale + margin * 2;
    let h = w;
    let inverted = rng.bound(4) == 0;
    let dark = if inverted { (180 + rng.bound(76)) as i32 } else { rng.bound(80) as i32 };
    let light = if inverted { rng.bound(80) as i32 } else { (180 + rng.bound(76)) as i32 };
    let noise = if rng.bound(3) == 0 { rng.bound(90) as i32 } else { 0 };
    let transparent = rng.bound(8) == 0;
    let mut rgba = vec![255u8; w * h * 4];
    for y in 0..h {
        for x in 0..w {
            let mut is_dark = false;
            if x >= margin && x < margin + size * scale && y >= margin && y < margin + size * scale {
                let mut mx = (x - margin) / scale;
                let mut my = (y - margin) / scale;
                if mirror { mx = size - 1 - mx; }
                match rot {
                    1 => { let t = mx; mx = my; my = size - 1 - t; }
                    2 => { mx = size - 1 - mx; my = size - 1 - my; }
                    3 => { let t = mx; mx = size - 1 - my; my = t; }
                    _ => {}
                }
                is_dark = mods[my * size + mx];
            }
            let mut v = if is_dark { dark } else { light };
            if noise > 0 {
                let d = rng.bound((2 * noise + 1) as usize) as i32 - noise;
                v = (v + d).clamp(0, 255);
            }
            let at = (y * w + x) * 4;
            if transparent {
                rgba[at] = 0; rgba[at + 1] = 0; rgba[at + 2] = 0; rgba[at + 3] = (255 - v) as u8;
            } else {
                let u = v as u8;
                rgba[at] = u; rgba[at + 1] = u; rgba[at + 2] = u; rgba[at + 3] = 255;
            }
        }
    }
    (w, h, rgba)
}

fn read_u32(r: &mut impl Read) -> u32 {
    let mut buf = [0u8; 4];
    r.read_exact(&mut buf).unwrap();
    u32::from_le_bytes(buf)
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let mut random_count = 100_000usize;
    let mut paint_path: Option<String> = None;
    if let Some(i) = args.iter().position(|a| a == "--count") && i + 1 < args.len() {
        random_count = args[i + 1].parse().unwrap_or(100_000);
    }
    if let Some(i) = args.iter().position(|a| a == "--paint-in") && i + 1 < args.len() {
        paint_path = Some(args[i + 1].clone());
    }

    for number in 1..=40 {
        let version = QrVersion::new(number).unwrap();
        for level in 0..4 {
            let blocks = version.blocks(level).unwrap();
            let across = version.centers().len();
            let free = (16 * number + 128) * number + 64
                - if number == 1 { 0 } else { (25 * across - 10) * across - 55 }
                - if number < 7 { 0 } else { 36 };
            let count = ((free / 8 - blocks.0 * blocks.1 - if number < 10 { 2 } else { 3 }) / 4).max(1);
            let payload: Vec<u8> = (0..count).map(|i| (i * 7 + number + level * 13) as u8).collect();
            for mask in 0..8 {
                let modules = draw_qr(&[Part::Bytes(&payload)], &version, level, mask);
                println!("vlm_{number}_{level}_{mask} {}", format_message_compact(version.message(&modules)));
            }
        }
    }

    let utf8_mixed = "Hello Щ€😀 café".as_bytes();
    let utf8_short = "Щ€😀".as_bytes();
    let mode_cases: [(&str, &[Part<'_>], usize); 22] = [
        ("digits", &[Part::Digits("01234567890123456789")], 1),
        ("letters", &[Part::Letters("HELLO WORLD $%*+-./:123")], 2),
        ("bytes_utf8", &[Part::Bytes(utf8_mixed)], 3),
        ("kanji", &[Part::Characters(&[0x0D9F, 0x1AAA, 0x0000, 0x0100])], 2),
        ("mixed_v9", &[Part::Digits("31415926535"), Part::Letters("LOOM: $%*+-./9"), Part::Characters(&[0x0D9F, 0x1AAA]), Part::Bits(0x71A, 12), Part::Bytes(utf8_short)], 9),
        ("mixed_v10", &[Part::Digits("31415926535"), Part::Letters("LOOM: $%*+-./9"), Part::Characters(&[0x0D9F, 0x1AAA]), Part::Bits(0x71A, 12), Part::Bytes(utf8_short)], 10),
        ("mixed_v27", &[Part::Digits("31415926535"), Part::Letters("LOOM: $%*+-./9"), Part::Characters(&[0x0D9F, 0x1AAA]), Part::Bits(0x71A, 12), Part::Bytes(utf8_short)], 27),
        ("bom_only", &[Part::Bytes(&[0xEF, 0xBB, 0xBF])], 1),
        ("bom_text", &[Part::Bytes(&[0xEF, 0xBB, 0xBF, 0x41, 0x42])], 1),
        ("bom_double", &[Part::Bytes(&[0xEF, 0xBB, 0xBF, 0xEF, 0xBB, 0xBF])], 1),
        ("eci_latin1", &[Part::Bits(0x703, 12), Part::Bytes(&[0x63, 0x61, 0x66, 0xE9])], 2),
        ("eci_latin2", &[Part::Bits(0x704, 12), Part::Bytes(&[0xA1, 0xB1, 0xC6, 0xE6])], 2),
        ("eci_sjis", &[Part::Bits(0x714, 12), Part::Bytes(&[0x81, 0x7F, 0x93, 0x5F, 0xB1, 0x5C, 0x7E])], 2),
        ("eci_cp1250_ok", &[Part::Bits(0x715, 12), Part::Bytes(&[0x80, 0xB9, 0x9C])], 2),
        ("eci_cp1250_bad", &[Part::Bits(0x715, 12), Part::Bytes(&[0x81])], 2),
        ("eci_cp1251_ok", &[Part::Bits(0x716, 12), Part::Bytes(&[0xCF, 0xF0, 0xA8])], 2),
        ("eci_cp1251_bad", &[Part::Bits(0x716, 12), Part::Bytes(&[0x98])], 2),
        ("eci_cp1252_ok", &[Part::Bits(0x717, 12), Part::Bytes(&[0x80, 0x99, 0xE9])], 2),
        ("eci_cp1252_bad", &[Part::Bits(0x717, 12), Part::Bytes(&[0x8D])], 2),
        ("eci_ascii_bad", &[Part::Bits(0x71B, 12), Part::Bytes(&[0x80])], 2),
        ("fnc1", &[Part::Bits(5, 4), Part::Letters("10%%5%"), Part::Bytes(&[0x25])], 2),
        ("bad_mode", &[Part::Bits(13, 4)], 1),
    ];
    for (name, parts, v) in mode_cases {
        let data = codewords_plain(&encode_content(parts, v), 40);
        println!("msg_{name} {}", format_message_compact(QrMessage::decode(&data, v)));
    }

    let mut msg_rng = Rng { state: 0xABCD_EF01_2345_6789 };
    let vs = [1usize, 9, 10, 26, 27, 40];
    for i in 0..2000 {
        let len = msg_rng.bound(40);
        let v = vs[msg_rng.bound(6)];
        let bytes: Vec<u8> = (0..len).map(|_| msg_rng.u8()).collect();
        println!("rmsg_{i} {}", format_message_compact(QrMessage::decode(&bytes, v)));
    }

    let rs_data: [u8; 16] = [0x10, 0x20, 0x0C, 0x56, 0x61, 0x80, 0xEC, 0x11, 0xEC, 0x11, 0xEC, 0x11, 0xEC, 0x11, 0xEC, 0x11];
    for check_len in [7usize, 10, 13, 17, 22, 30] {
        let max_err = check_len / 2 - usize::from(check_len <= 10);
        let mut damaged = rs_data.to_vec();
        damaged.extend_from_slice(&Correction::remainder(&rs_data, &Correction::divisor(check_len).unwrap()));
        for err in 0..=max_err + 3 {
            let res = Correction::corrected(&damaged, check_len, max_err);
            println!("rs_{check_len}_{err} {}", res.map(|v| hex(&v)).unwrap_or_else(|| "nil".into()));
            if err < damaged.len() {
                let p = (err * 7 + 3) % damaged.len();
                damaged[p] ^= (0x31 + err * 17) as u8;
            }
        }
    }

    if let Some(path) = paint_path {
        let mut f = std::io::BufReader::new(std::fs::File::open(path).unwrap());
        loop {
            let name_len = read_u32(&mut f) as usize;
            if name_len == 0 {
                break;
            }
            let mut name_buf = vec![0u8; name_len];
            f.read_exact(&mut name_buf).unwrap();
            let name = String::from_utf8(name_buf).unwrap();
            let width = read_u32(&mut f) as usize;
            let height = read_u32(&mut f) as usize;
            let mut rgba = vec![0u8; width * height * 4];
            f.read_exact(&mut rgba).unwrap();
            let codes = codes_in_rgba(&rgba, width, height);
            println!("paint_{name} {:016x} {}", fnv(&rgba), format_codes(&codes));
        }
    }

    let mut base_codes: Vec<Vec<bool>> = Vec::new();
    let mut base_sizes: Vec<usize> = Vec::new();
    for v in [1usize, 2, 3, 4, 5, 7, 10] {
        let ver = QrVersion::new(v).unwrap();
        for lvl in 0..4 {
            let text = format!("v{v}-{lvl}");
            let mods = draw_qr(&[Part::Bytes(text.as_bytes())], &ver, lvl, (v + lvl) % 8);
            base_codes.push(mods);
            base_sizes.push(ver.size());
        }
    }
    let threads = 6usize;
    let chunk_size = random_count.div_ceil(threads).max(1);
    let mut chunks: Vec<Vec<String>> = vec![Vec::new(); threads];
    std::thread::scope(|scope| {
        for (ti, slot) in chunks.iter_mut().enumerate() {
            let start = ti * chunk_size;
            let end = random_count.min(start + chunk_size);
            let bc = &base_codes;
            let bs = &base_sizes;
            scope.spawn(move || {
                slot.reserve(end.saturating_sub(start));
                for seed in start..end {
                    let (w, h, rgba) = make_random_or_damaged(seed, bc, bs);
                    let codes = codes_in_rgba(&rgba, w, h);
                    slot.push(format!("rand_{seed} {w}x{h} {:016x} {}", fnv(&rgba), format_codes(&codes)));
                }
            });
        }
    });
    for chunk in chunks {
        for line in chunk {
            println!("{line}");
        }
    }
}
'''


def find_first_diff(s_val: str, r_val: str):
    if s_val == r_val:
        return "none", s_val, r_val
    st = s_val.replace("|", " ").replace(":", " ").replace(",", " ").split()
    rt = r_val.replace("|", " ").replace(":", " ").replace(",", " ").split()
    for i, (a, b) in enumerate(zip(st, rt)):
        if a != b:
            return f"field {i}", a, b
    return "length", str(len(st)), str(len(rt))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--count", type=int, default=100_000)
    parser.add_argument("--record", type=Path)
    args = parser.parse_args()

    with tempfile.TemporaryDirectory(prefix="compare-qr-") as tmp:
        tmp_dir = Path(tmp)
        drawing_src = "\n".join(
            line for line in SWIFT_DRAWING.read_text().splitlines() if "import PlatformServices" not in line
        )
        drawing_file = tmp_dir / "QRCodeDrawing.swift"
        drawing_file.write_text(drawing_src)
        swift_main = tmp_dir / "harness.swift"
        swift_main.write_text(SWIFT_HARNESS)
        swift_bin = tmp_dir / "swift_qr"
        subprocess.run(
            ["swiftc", "-O", "-j", "6", *[str(SWIFT_SRC / f) for f in SWIFT_FILES], str(drawing_file), str(swift_main), "-o", str(swift_bin)],
            check=True,
        )

        target_dir = Path(os.environ.get("CARGO_TARGET_DIR", str(tmp_dir / "rust-target")))
        env = dict(os.environ, RUSTFLAGS="-C overflow-checks=on", CARGO_TARGET_DIR=str(target_dir))
        subprocess.run(["cargo", "build", "--release", "-j", "6", "--manifest-path", str(CRATE / "Cargo.toml")], check=True, env=env)
        rlib = target_dir / "release/libtelegram_qr_reader.rlib"
        rust_main = tmp_dir / "main.rs"
        rust_main.write_text(RUST_HARNESS)
        rust_bin = tmp_dir / "rust_qr"
        subprocess.run(
            ["rustc", "-O", "-C", "overflow-checks=on", "--edition", "2024", "--extern", f"telegram_qr_reader={rlib}", str(rust_main), "-o", str(rust_bin)],
            check=True,
            env=env,
        )

        paint_bin = tmp_dir / "paints.bin"
        swift_out = tmp_dir / "swift.out"
        rust_out = tmp_dir / "rust.out"
        with open(swift_out, "w") as f:
            subprocess.run([str(swift_bin), "--count", str(args.count), "--paint-out", str(paint_bin)], stdout=f, check=True)
        with open(rust_out, "w") as f:
            subprocess.run([str(rust_bin), "--count", str(args.count), "--paint-in", str(paint_bin)], stdout=f, check=True)

        count = 0
        recorded = []
        with open(swift_out) as sf, open(rust_out) as rf:
            while True:
                sl = sf.readline()
                rl = rf.readline()
                if not sl and not rl:
                    break
                if not sl or not rl:
                    print(f"case: stream_end\nplace: line {count}\nSwift value: {sl.strip()!r}\nRust value: {rl.strip()!r}", file=sys.stderr)
                    sys.exit(1)
                sl = sl.rstrip("\n")
                rl = rl.rstrip("\n")
                if sl != rl:
                    sid, _, sval = sl.partition(" ")
                    rid, _, rval = rl.partition(" ")
                    if sid != rid:
                        print(f"case: {sid}\nplace: case_id\nSwift value: {sid}\nRust value: {rid}", file=sys.stderr)
                    else:
                        place, sv, rv = find_first_diff(sval, rval)
                        print(f"case: {sid}\nplace: {place}\nSwift value: {sv}\nRust value: {rv}", file=sys.stderr)
                    sys.exit(1)
                if args.record and not sl.startswith("paint_") and (not sl.startswith("rand_") or int(sl.split("_")[1].split()[0]) < 1500):
                    recorded.append(sl)
                count += 1
        if args.record:
            args.record.write_text("\n".join(recorded) + "\n")
        print(f"qr-reader compare: {count} cases matched bit-for-bit")


if __name__ == "__main__":
    main()
