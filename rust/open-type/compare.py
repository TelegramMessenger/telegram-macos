from __future__ import annotations

import os
import subprocess
import sys
import tempfile
from pathlib import Path

SWIFT_MAIN = r"""import Foundation
import PathRaster
@testable import PlatformServices

let REPO_FONTS: [String] = [
    "skins/OfficialSkins/Fonts/OpenSans-Regular.ttf",
    "skins/OfficialSkins/Fonts/OpenSans-Italic.ttf",
    "skins/OfficialSkins/Fonts/OpenSans-SemiBold.ttf",
    "skins/OfficialSkins/Fonts/OpenSans-SemiBoldItalic.ttf",
    "Resources/fonts/SFCompactRounded-Semibold.otf",
    "packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf",
]

let SHAPE_PROBES: [Character] = [
    "a",
    "x",
    " ",
    "\u{200D}",
    "\u{FE0F}",
    "a\u{301}",
    "a\u{FE0F}",
    "a\u{301}\u{302}\u{303}\u{304}",
    "a\u{FE0F}\u{301}\u{FE0F}\u{302}\u{FE0F}\u{303}\u{FE0F}\u{304}",
    "😀",
    "👩‍❤️‍👨",
    "👨‍❤‍👩",
    "👩‍❤️",
    "👩‍👨",
    "👍🏽",
    "🇦🇺",
    "🇺🇳",
]

let FORMULA_TEXT_PROBES: [String] = ["", " ", "((", " 1( ", "x+1 \u{6F22}", "\u{2211}\u{1D465}"]
let FORMULA_CHAR_PROBES: [Character] = ["A", "(", "x\u{301}", "x\u{20E3}", "\u{2211}", "\u{6F22}"]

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
    mutating func byte() -> UInt8 { UInt8(truncatingIfNeeded: next()) }
}

struct Digest {
    var a: UInt64 = 0xcbf29ce484222325
    var b: UInt64 = 0x84222325cbf29ce4
    mutating func addU64(_ value: UInt64) {
        a = (a ^ value) &* 0x00000100000001b3
        b = ((b << 13) | (b >> 51)) ^ (value &* 0x9e3779b97f4a7c15)
    }
    mutating func addF32(_ value: Float) { addU64(UInt64(value.bitPattern)) }
    mutating func addF64(_ value: Double) { addU64(value.bitPattern) }
    mutating func addStr(_ text: String) { addBytes(Array(text.utf8)) }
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

func escape(_ text: String) -> String {
    var out = ""
    for b in text.utf8 {
        if b >= 0x21 && b < 0x7f && b != 0x5c && b != 0x22 {
            out.append(Character(UnicodeScalar(b)))
        } else {
            out += String(format: "\\x%02x", b)
        }
    }
    return out
}

func pushU16(_ out: inout [UInt8], _ v: UInt16) {
    out.append(UInt8(v >> 8))
    out.append(UInt8(v & 0xff))
}

func pushU32(_ out: inout [UInt8], _ v: UInt32) {
    out.append(UInt8((v >> 24) & 0xff))
    out.append(UInt8((v >> 16) & 0xff))
    out.append(UInt8((v >> 8) & 0xff))
    out.append(UInt8(v & 0xff))
}

func words(_ vals: [Int32]) -> [UInt8] {
    var out = [UInt8]()
    out.reserveCapacity(vals.count * 2)
    for v in vals { pushU16(&out, UInt16(truncatingIfNeeded: v)) }
    return out
}

func longs(_ vals: [UInt32]) -> [UInt8] {
    var out = [UInt8]()
    out.reserveCapacity(vals.count * 4)
    for v in vals { pushU32(&out, v) }
    return out
}

func sfnt(_ magic: UInt32, _ tables: [(String, [UInt8])]) -> [UInt8] {
    var out = [UInt8]()
    pushU32(&out, magic)
    pushU16(&out, UInt16(tables.count))
    pushU16(&out, 0)
    pushU16(&out, 0)
    pushU16(&out, 0)
    var offset = 12 + tables.count * 16
    for (tag, data) in tables {
        out.append(contentsOf: tag.utf8)
        pushU32(&out, 0)
        pushU32(&out, UInt32(offset))
        pushU32(&out, UInt32(data.count))
        offset += data.count
    }
    for (_, data) in tables { out.append(contentsOf: data) }
    return out
}

func damage(_ rng: inout Rng, _ bytes: inout [UInt8]) {
    if bytes.isEmpty { return }
    switch rng.below(5) {
    case 0: break
    case 1:
        let cut = Int(rng.below(UInt64(bytes.count)))
        bytes.removeSubrange(cut...)
    case 2:
        let flips = 1 + Int(rng.below(6))
        for _ in 0..<flips {
            let at = Int(rng.below(UInt64(bytes.count)))
            switch rng.below(4) {
            case 0: bytes[at] = 0
            case 1: bytes[at] = 0xff
            case 2: bytes[at] ^= UInt8(1 << rng.below(8))
            default: bytes[at] = rng.byte()
            }
        }
    case 3:
        let head = min(bytes.count, 256)
        let flips = 1 + Int(rng.below(4))
        for _ in 0..<flips {
            let at = Int(rng.below(UInt64(head)))
            bytes[at] = rng.byte()
        }
    default:
        let flips = 1 + Int(rng.below(3))
        for _ in 0..<flips {
            let at = Int(rng.below(UInt64(bytes.count)))
            bytes[at] = rng.byte()
        }
        let cut = Int(rng.below(UInt64(bytes.count)))
        bytes.removeSubrange(cut...)
    }
}

func genFaceNames(_ rng: inout Rng) -> [UInt8] {
    let recordCount = Int(rng.below(10))
    var records = [UInt8]()
    var storage = [UInt8]()
    let encodings: [(UInt16, UInt16)] = [
        (0, 0), (0, 3), (0, 4), (1, 0), (1, 1), (2, 0), (3, 0), (3, 1), (3, 2), (3, 10),
    ]
    let idChoices: [UInt16] = [0, 1, 2, 4, 6, 7]
    for _ in 0..<recordCount {
        let (plat, enc) = encodings[Int(rng.below(UInt64(encodings.count)))]
        let id = idChoices[Int(rng.below(6))]
        let start = storage.count
        let len: Int
        switch rng.below(6) {
        case 0: len = 0
        case 1: len = 1
        case 2: len = 3
        case 3: len = 2 + Int(rng.below(12))
        case 4: len = 1000
        default: len = 4 + Int(rng.below(16))
        }
        if len == 1000 {
            storage.append(contentsOf: repeatElement(UInt8(0x61), count: 1000))
        } else {
            for _ in 0..<len {
                let b: UInt8
                switch rng.below(5) {
                case 0: b = 0
                case 1: b = 0xd8 + UInt8(rng.below(8))
                case 2: b = 0x41 + UInt8(rng.below(26))
                case 3: b = 0xc0 + UInt8(rng.below(64))
                default: b = rng.byte()
                }
                storage.append(b)
            }
        }
        pushU16(&records, plat)
        pushU16(&records, enc)
        pushU16(&records, 0x409)
        pushU16(&records, id)
        pushU16(&records, UInt16(truncatingIfNeeded: len))
        pushU16(&records, UInt16(truncatingIfNeeded: start))
    }
    var nameTable = words([0, Int32(recordCount), Int32(6 + records.count)])
    nameTable.append(contentsOf: records)
    nameTable.append(contentsOf: storage)
    var tables: [(String, [UInt8])] = [("name", nameTable)]
    if rng.below(4) == 0 {
        tables.append(("name", words([0, 1, 18, 1, 0, 0, 1, 2, 0, 0x4f, 0x4b])))
    }
    let font = sfnt(0x00010000, tables)
    var out: [UInt8]
    if rng.below(3) == 0 {
        let faces: Int
        switch rng.below(5) {
        case 0: faces = 0
        case 1: faces = 1
        case 2: faces = 2
        case 3: faces = 3
        default: faces = 65
        }
        var ttc = Array("ttcf".utf8)
        pushU32(&ttc, 0x00010000)
        pushU32(&ttc, UInt32(faces))
        let kept = min(faces, 3)
        let headerEnd = 12 + min(faces, 70) * 4
        for i in 0..<min(faces, 70) {
            var off = headerEnd + (i % max(kept, 1)) * font.count
            if rng.below(8) == 0 { off += 9999 }
            pushU32(&ttc, UInt32(truncatingIfNeeded: off))
        }
        for i in 0..<kept {
            let shift = UInt32(headerEnd + i * font.count)
            var moved = font
            let count = Int(UInt16(moved[4]) << 8 | UInt16(moved[5]))
            for r in 0..<count {
                let at = 12 + r * 16 + 8
                let cur = UInt32(moved[at]) << 24 | UInt32(moved[at + 1]) << 16 | UInt32(moved[at + 2]) << 8 | UInt32(moved[at + 3])
                let next = cur &+ shift
                moved[at] = UInt8((next >> 24) & 0xff)
                moved[at + 1] = UInt8((next >> 16) & 0xff)
                moved[at + 2] = UInt8((next >> 8) & 0xff)
                moved[at + 3] = UInt8(next & 0xff)
            }
            ttc.append(contentsOf: moved)
        }
        out = ttc
    } else {
        out = font
    }
    damage(&rng, &out)
    return out
}

func makeLayout(_ feature: String, _ used: [Int32], _ lookups: [[Int32]]) -> [UInt8] {
    var offsets = [Int32]()
    var body = [Int32]()
    for lookup in lookups {
        offsets.append(Int32(2 + lookups.count * 2 + body.count * 2))
        body.append(contentsOf: lookup)
    }
    var out = words([1, 0, 0, 10, Int32(22 + used.count * 2), 1])
    out.append(contentsOf: feature.utf8)
    var tail: [Int32] = [8, 0, Int32(used.count)]
    tail.append(contentsOf: used)
    tail.append(Int32(lookups.count))
    tail.append(contentsOf: offsets)
    tail.append(contentsOf: body)
    out.append(contentsOf: words(tail))
    return out
}

func genOtFont(_ rng: inout Rng) -> [UInt8] {
    let glyphs = 8 + Int(rng.below(12))
    let units = [0, 1, 256, 1000, 2048][Int(rng.below(5))]
    let metrics = [0, 1, 2, glyphs][Int(rng.below(4))]
    var head = [UInt8](repeating: 0, count: 54)
    head[18] = UInt8((units >> 8) & 0xff)
    head[19] = UInt8(units & 0xff)
    var hhea = [UInt8](repeating: 0, count: 36)
    hhea[34] = UInt8((metrics >> 8) & 0xff)
    hhea[35] = UInt8(metrics & 0xff)
    let maxp = words([0, 0x5000, Int32(glyphs)])
    var hmtx = [UInt8]()
    for _ in 0..<glyphs {
        pushU16(&hmtx, UInt16(100 + rng.below(1200)))
        pushU16(&hmtx, 0)
    }
    let cmap: [UInt8]
    if rng.below(2) == 0 {
        let scalars: [UInt32] = [
            0x0020, 0x0061, 0x0078, 0x0301, 0x0302, 0x0303, 0x0304, 0x200D, 0x2620, 0x2764, 0xFE0F, 0x1F1E6, 0x1F1FA,
            0x1F3FB, 0x1F468, 0x1F469,
        ]
        var groups = [UInt8]()
        let take = min(glyphs - 1, scalars.count)
        for i in 0..<take {
            let g: UInt32 = (i == 0 && rng.below(5) == 0) ? 0 : UInt32(i + 1)
            groups.append(contentsOf: longs([scalars[i], scalars[i], g]))
        }
        var t = words([0, 1, 3, 10])
        t.append(contentsOf: longs([12]))
        t.append(contentsOf: words([12, 0]))
        t.append(contentsOf: longs([UInt32(16 + groups.count), 0, UInt32(take)]))
        t.append(contentsOf: groups)
        cmap = t
    } else {
        var ends: [Int32] = [0x0020, 0x0061, 0x0078, 0x0304, 0x200D, 0x2764, 0xFFFF]
        var starts: [Int32] = [0x0020, 0x0061, 0x0078, 0x0301, 0x200D, 0x2764, 0xFFFF]
        let deltas: [Int32] = [1 - 0x20, 2 - 0x61, 3 - 0x78, 4 - 0x301, 8 - 0x200D, 9 - 0x2764, 1]
        let offsets = [Int32](repeating: 0, count: ends.count)
        if rng.below(6) == 0 {
            starts[0] = 0
            ends[0] = 0x20
        }
        let segX2 = Int32(ends.count * 2) + (rng.below(10) == 0 ? 1 : 0)
        var body = [Int32]()
        body.append(contentsOf: ends)
        body.append(0)
        body.append(contentsOf: starts)
        body.append(contentsOf: deltas)
        body.append(contentsOf: offsets)
        var t = words([0, 1, 3, rng.below(10) == 0 ? 0 : 1])
        t.append(contentsOf: longs([12]))
        t.append(contentsOf: words([4, Int32(14 + body.count * 2), 0, segX2, 0, 0, 0]))
        t.append(contentsOf: words(body))
        cmap = t
    }
    var gsubLookups: [[Int32]] = []
    var usedSub: [Int32] = []
    switch rng.below(5) {
    case 0:
        gsubLookups.append([1, 0, 1, 8, 1, 6, 2, 1, 2, 2, 3])
        usedSub.append(0)
    case 1:
        gsubLookups.append([1, 0, 1, 8, 2, 8, 2, 5, 6, 1, 2, 2, 3])
        usedSub.append(0)
    case 2:
        let lig: [Int32] = [1, 8, 1, 12, 1, 2, 4, 1, 1, 4, 7, 2, 4]
        if rng.below(2) == 0 {
            gsubLookups.append([7, 0, 1, 8, 1, 4, 0, 8] + lig)
        } else {
            gsubLookups.append([4, 0, 1, 8] + lig)
        }
        usedSub.append(0)
    case 3:
        gsubLookups.append([1, 0, 1, 8, 2, 6, 1, 7, 1, 1, 5])
        gsubLookups.append([6, 0, 1, 8, 3, 1, 18, 1, 24, 1, 30, 1, 0, 0, 1, 1, 4, 1, 1, 5, 1, 1, 6])
        usedSub.append(1)
    default:
        gsubLookups.append([4, 0, 1, 8, 1, 10, 1, 16, 2, 1, 14, 15, 0, 1, 2, 4, 7, 2, 15, 6, 2, 8, 14])
        usedSub.append(0)
    }
    let gsub = makeLayout("ccmp", usedSub, gsubLookups)
    var gposLookups: [[Int32]] = []
    var usedPos: [Int32] = []
    let fields: Int32 = [0, 4, 5, 7, 0x104][Int(rng.below(5))]
    if rng.below(2) == 0 {
        gposLookups.append([1, 0, 1, 8, 1, 10, fields, 10, -200, 1, 2, 2, 3])
        usedPos.append(0)
    } else {
        gposLookups.append([1, 0, 1, 8, 2, 12, fields, 2, -150, 80, 1, 2, 2, 3])
        usedPos.append(0)
    }
    let gpos = makeLayout("dist", usedPos, gposLookups)
    var out = sfnt(0x00010000, [
        ("GPOS", gpos), ("GSUB", gsub), ("cmap", cmap), ("head", head), ("hhea", hhea), ("hmtx", hmtx), ("maxp", maxp),
    ])
    damage(&rng, &out)
    return out
}

func genSimpleGlyph(_ rng: inout Rng) -> [UInt8] {
    let contours = 1 + Int(rng.below(3))
    var ends = [Int32]()
    var total = 0
    for _ in 0..<contours {
        total += 2 + Int(rng.below(5))
        ends.append(Int32(total - 1))
    }
    var out = words([Int32(contours), 0, 0, 0, 0])
    out.append(contentsOf: words(ends))
    out.append(contentsOf: words([0]))
    var flags = [UInt8]()
    for _ in 0..<total {
        let f = UInt8(rng.below(64)) & ~8
        flags.append(f)
        out.append(f)
    }
    for axis in 0..<2 {
        for f in flags {
            if f & UInt8(2 << axis) != 0 {
                out.append(rng.byte())
            } else if f & UInt8(16 << axis) == 0 {
                pushU16(&out, UInt16(truncatingIfNeeded: Int32(rng.below(1000)) - 500))
            }
        }
    }
    return out
}

func genCompositeGlyph(_ rng: inout Rng, _ glyphCount: Int) -> [UInt8] {
    let parts = 1 + Int(rng.below(3))
    var out = words([-1, 0, 0, 0, 0])
    for p in 0..<parts {
        let scaleFlag: Int32 = [0, 8, 0x40, 0x80][Int(rng.below(4))]
        let flags = scaleFlag | (rng.below(2) == 0 ? 3 : 2) | (p + 1 < parts ? 0x20 : 0)
        let g = Int32(rng.below(UInt64(glyphCount + 2)))
        out.append(contentsOf: words([flags, g]))
        if flags & 1 != 0 {
            out.append(contentsOf: words([Int32(rng.below(200)) - 100, Int32(rng.below(200)) - 100]))
        } else {
            out.append(rng.byte())
            out.append(rng.byte())
        }
        let n = scaleFlag == 8 ? 1 : scaleFlag == 0x40 ? 2 : scaleFlag == 0x80 ? 4 : 0
        for _ in 0..<n {
            out.append(contentsOf: words([Int32(rng.below(0x8000)) - 0x4000]))
        }
    }
    return out
}

func genOutlines(_ rng: inout Rng) -> [UInt8] {
    let isLong = rng.below(2) == 0
    let glyphCount = 4 + Int(rng.below(5))
    var glyf = [UInt8]()
    var places: [UInt32] = [0]
    for i in 0..<glyphCount {
        let g: [UInt8]
        if i == 0 { g = [] }
        else if rng.below(3) == 0 { g = genCompositeGlyph(&rng, glyphCount) }
        else { g = genSimpleGlyph(&rng) }
        glyf.append(contentsOf: g)
        if glyf.count % 2 != 0 { glyf.append(0) }
        places.append(UInt32(glyf.count))
    }
    let loca = isLong ? longs(places) : words(places.map { Int32($0 / 2) })
    let os2Ver = Int32(rng.below(4))
    let xh: Int32 = [0, 500, -100, 700][Int(rng.below(4))]
    let os2: [Int32] = [os2Ver] + [Int32](repeating: 0, count: 42) + [xh, 700]
    let cmap: [UInt8]
    if isLong {
        var t = words([0, 1, 3, 10])
        t.append(contentsOf: longs([12]))
        t.append(contentsOf: words([12, 0]))
        t.append(contentsOf: longs([28, 0, 2, 0x61, 0x62, 1, 0x78, 0x78, 3]))
        cmap = t
    } else {
        var t = words([0, 1, 3, 1])
        t.append(contentsOf: longs([12]))
        t.append(contentsOf: words([
            4, 38, 0, 6, 0, 0, 0, 0x63, 0x78, 0xFFFF, 0, 0x61, 0x78, 0xFFFF, 1 - 0x61, 3 - 0x78, 1, 0, 0, 0,
        ]))
        cmap = t
    }
    let head = words([Int32](repeating: 0, count: 9) + [1000] + [Int32](repeating: 0, count: 15) + [isLong ? 1 : 0, 0])
    let hhea = words([1, 0, 800, -200] + [Int32](repeating: 0, count: 13) + [2])
    let hmtx = words([600, 0, 250, 0, 0, 0])
    let kern = words([0, 1, 0, 26, 1, 2, 0, 0, 0, 1, 2, -80, 1, 3, 40])
    let maxp = words([1, 0, Int32(glyphCount)])
    var out = sfnt(0x00010000, [
        ("OS/2", words(os2)), ("cmap", cmap), ("glyf", glyf), ("head", head), ("hhea", hhea),
        ("hmtx", hmtx), ("kern", kern), ("loca", loca), ("maxp", maxp),
    ])
    damage(&rng, &out)
    return out
}

func cffIndexBytes(_ items: [[UInt8]]) -> [UInt8] {
    if items.isEmpty { return [0, 0] }
    var out = words([Int32(items.count)])
    out.append(2)
    var end = 1
    pushU16(&out, UInt16(end))
    for item in items {
        end += item.count
        pushU16(&out, UInt16(end))
    }
    for item in items { out.append(contentsOf: item) }
    return out
}

func cffOff(_ v: Int32) -> [UInt8] {
    var out: [UInt8] = [29]
    pushU32(&out, UInt32(bitPattern: v))
    return out
}

func genCharstring(_ rng: inout Rng, _ subCount: Int) -> [UInt8] {
    var out = [UInt8]()
    let ops = 1 + Int(rng.below(5))
    for _ in 0..<ops {
        switch rng.below(10) {
        case 0:
            out.append(UInt8(139 + Int(rng.below(40)) - 20))
            out.append(UInt8(139 + Int(rng.below(40)) - 20))
            out.append(21)
        case 1:
            out.append(UInt8(139 + Int(rng.below(40)) - 20))
            out.append(rng.below(2) == 0 ? 4 : 22)
        case 2:
            let n = 2 * (1 + Int(rng.below(3)))
            for _ in 0..<n { out.append(UInt8(32 + rng.below(215))) }
            out.append(5)
        case 3:
            let n = 1 + Int(rng.below(4))
            for _ in 0..<n { out.append(UInt8(32 + rng.below(215))) }
            out.append(rng.below(2) == 0 ? 6 : 7)
        case 4:
            for _ in 0..<6 { out.append(UInt8(32 + rng.below(215))) }
            out.append(8)
        case 5:
            let n = 4 + (rng.below(2) == 0 ? 0 : 1)
            for _ in 0..<n { out.append(UInt8(32 + rng.below(215))) }
            out.append(rng.below(2) == 0 ? 30 : 31)
        case 6:
            out.append(28)
            pushU16(&out, UInt16(truncatingIfNeeded: Int32(rng.below(2000)) - 1000))
            out.append(247 + UInt8(rng.below(8)))
            out.append(rng.byte())
            out.append(5)
        case 7 where subCount > 0:
            let sub = Int(rng.below(UInt64(subCount)))
            out.append(UInt8(32 + sub))
            out.append(10)
        case 8:
            out.append(contentsOf: [139, 139, 8])
        default:
            out.append(contentsOf: [139, 139, 21])
        }
    }
    out.append(rng.below(10) == 0 ? 11 : 14)
    return out
}

func genFormula(_ rng: inout Rng) -> [UInt8] {
    let glyphs = 1 + Int(rng.below(4))
    let subCount = Int(rng.below(3))
    let subs: [[UInt8]] = (0..<subCount).map { _ in
        var s = genCharstring(&rng, 0)
        if !s.isEmpty { s[s.count - 1] = 11 }
        return s
    }
    let programs: [[UInt8]] = (0..<glyphs).map { _ in genCharstring(&rng, subCount) }
    let programsIdx = cffIndexBytes(programs)
    let body = 38
    var charset: [UInt8] = [2]
    if glyphs > 1 {
        let firstSid: UInt16 = rng.below(4) == 0 ? 391 : UInt16(1 + rng.below(380))
        pushU16(&charset, firstSid)
        pushU16(&charset, UInt16(glyphs - 2))
    }
    let strings: [[UInt8]] = [Array("custom0".utf8), Array("custom1".utf8), Array("custom2".utf8)]
    let sIdx = cffIndexBytes(strings)
    let extra = sIdx.count - 2
    let realBody = body + extra
    var top2 = [UInt8]()
    top2.append(contentsOf: cffOff(Int32(realBody)))
    top2.append(15)
    top2.append(contentsOf: cffOff(Int32(realBody + charset.count)))
    top2.append(17)
    top2.append(contentsOf: cffOff(2))
    top2.append(contentsOf: cffOff(Int32(realBody + charset.count + programsIdx.count)))
    top2.append(18)
    var cff: [UInt8] = [1, 0, 4, 4]
    cff.append(contentsOf: cffIndexBytes([]))
    cff.append(contentsOf: cffIndexBytes([top2]))
    cff.append(contentsOf: sIdx)
    cff.append(contentsOf: charset)
    cff.append(contentsOf: programsIdx)
    cff.append(contentsOf: [141, 19])
    cff.append(contentsOf: cffIndexBytes(subs))
    var head = [UInt8](repeating: 0, count: 20)
    head[18] = UInt8((1000 >> 8) & 0xff)
    head[19] = UInt8(1000 & 0xff)
    var hhea = [UInt8](repeating: 0, count: 36)
    hhea[35] = 1
    let hmtx = words([500, 0])
    let maxp = words([0, 0, Int32(glyphs)])
    var groups = longs([0x41, 0x41, 0])
    if glyphs > 1 { groups.append(contentsOf: longs([0x78, 0x78, 1])) }
    let groupCount = groups.count / 12
    var cmap = words([0, 1, 3, 10])
    cmap.append(contentsOf: longs([12]))
    cmap.append(contentsOf: words([12, 0]))
    cmap.append(contentsOf: longs([UInt32(16 + groups.count), 0, UInt32(groupCount)]))
    cmap.append(contentsOf: groups)
    var out = sfnt(0x4f54544f, [
        ("head", head), ("hhea", hhea), ("hmtx", hmtx), ("maxp", maxp), ("cmap", cmap), ("CFF ", cff),
    ])
    damage(&rng, &out)
    return out
}

func generateCrafted(_ seed: UInt64, _ repoFonts: [[UInt8]]) -> [UInt8] {
    var rng = Rng(seed &+ 0x9000)
    if seed < 2_000 {
        var bytes = repoFonts[Int(seed) % repoFonts.count]
        damage(&rng, &bytes)
        return bytes
    } else if seed < 52_000 {
        return genFaceNames(&rng)
    } else if seed < 102_000 {
        return genOtFont(&rng)
    } else if seed < 152_000 {
        return genOutlines(&rng)
    } else {
        return genFormula(&rng)
    }
}

func checkFont(_ label: String, _ bytes: [UInt8], exhaustive: Bool, detail: Bool) {
    let faces = OpenTypeFace.faces { offset, count in
        offset >= 0 && count >= 0 && offset <= bytes.count - count ? Array(bytes[offset..<offset + count]) : nil
    }
    var digest = Digest()
    digest.addU64(UInt64(faces.count))
    if detail { print("faces \(faces.count)") }
    for (fi, face) in faces.enumerated() {
        let names = face.names
        digest.addU64(UInt64(names.family.count))
        for s in names.family { digest.addStr(s) }
        digest.addU64(UInt64(names.style.count))
        for s in names.style { digest.addStr(s) }
        digest.addU64(UInt64(names.postScript.count))
        for s in names.postScript { digest.addStr(s) }
        if detail {
            print("face[\(fi)].names fam=[\(names.family.map(escape).joined(separator: ","))] sty=[\(names.style.map(escape).joined(separator: ","))] ps=[\(names.postScript.map(escape).joined(separator: ","))]")
        }
        let cov = OpenTypeFont.coverage(of: face).sorted { $0.key < $1.key }
        digest.addU64(UInt64(cov.count))
        for (sc, g) in cov { digest.addU64((UInt64(sc) << 16) | UInt64(g)) }
        if detail {
            print("face[\(fi)].cov_len \(cov.count)")
            for (sc, g) in cov { print(String(format: "face[%d].cov[%x] %u", fi, sc, g)) }
        }
        if let font = OpenTypeFont(face) {
            digest.addU64(1)
            let gnames = font.glyphNames
            digest.addU64(UInt64(gnames.count))
            for (idx, name) in gnames.enumerated() where !name.isEmpty {
                digest.addU64(UInt64(idx))
                digest.addStr(name)
            }
            if detail {
                print("face[\(fi)].otfont.names_len \(gnames.count)")
                for (idx, name) in gnames.enumerated() where !name.isEmpty {
                    print("face[\(fi)].otfont.name[\(idx)] \(escape(name))")
                }
            }
            let advLimit = exhaustive ? min(gnames.count, 65536) : min(gnames.count, 64)
            for g in 0..<advLimit {
                let adv = Double(font.advance(of: UInt16(g)))
                digest.addF64(adv)
                if detail { print(String(format: "face[%d].otfont.adv[%d] %016llx", fi, g, adv.bitPattern)) }
            }
            let shapeLimit = exhaustive ? cov.count : min(cov.count, 64)
            for (sc, _) in cov.prefix(shapeLimit) {
                if let scalar = Unicode.Scalar(sc) {
                    if let sh = font.shape(Character(scalar)) {
                        digest.addU64(1)
                        digest.addU64(UInt64(sh.glyphs.count))
                        for g in sh.glyphs { digest.addU64(UInt64(g)) }
                        let w = Double(sh.width)
                        digest.addF64(w)
                        if detail { print(String(format: "face[%d].otfont.shape_sc[%x] %@ %016llx", fi, sc, "\(sh.glyphs)", w.bitPattern)) }
                    } else {
                        digest.addU64(0)
                        if detail { print(String(format: "face[%d].otfont.shape_sc[%x] nil", fi, sc)) }
                    }
                }
            }
            for (pi, probe) in SHAPE_PROBES.enumerated() {
                if let sh = font.shape(probe) {
                    digest.addU64(1)
                    digest.addU64(UInt64(sh.glyphs.count))
                    for g in sh.glyphs { digest.addU64(UInt64(g)) }
                    let w = Double(sh.width)
                    digest.addF64(w)
                    if detail { print(String(format: "face[%d].otfont.shape_probe[%d] %@ %016llx", fi, pi, "\(sh.glyphs)", w.bitPattern)) }
                } else {
                    digest.addU64(0)
                    if detail { print("face[\(fi)].otfont.shape_probe[\(pi)] nil") }
                }
            }
        } else {
            digest.addU64(0)
            if detail { print("face[\(fi)].otfont nil") }
        }
        if let outlines = OpenTypeOutlines(face) {
            digest.addU64(1)
            digest.addF32(outlines.ascent)
            digest.addF32(outlines.descent)
            digest.addF32(outlines.xHeight)
            if detail {
                print(String(format: "face[%d].outlines asc=%08x desc=%08x xh=%08x", fi, outlines.ascent.bitPattern, outlines.descent.bitPattern, outlines.xHeight.bitPattern))
            }
            if exhaustive {
                for code in UInt32(0)...UInt32(0x10FFFF) {
                    if let sc = Unicode.Scalar(code) {
                        let g = outlines.glyph(for: sc).map(UInt64.init) ?? UInt64.max
                        digest.addU64(g)
                        if detail && g != UInt64.max { print(String(format: "face[%d].outlines.char[%x] %llu", fi, code, g)) }
                    }
                }
            } else {
                var probeCodes = Array(UInt32(0)..<128)
                probeCodes.append(contentsOf: UInt32(0x301)..<0x305)
                probeCodes.append(contentsOf: [0xFFFF, 0x1F600, 0x1F601, 0x1F602])
                for code in probeCodes {
                    if let sc = Unicode.Scalar(code) {
                        let g = outlines.glyph(for: sc).map(UInt64.init) ?? UInt64.max
                        digest.addU64(g)
                        if detail && g != UInt64.max { print(String(format: "face[%d].outlines.char[%x] %llu", fi, code, g)) }
                    }
                }
            }
            let glyphTotal = face.table("maxp")?.uint(4, 2) ?? 0
            let gLimit = exhaustive ? glyphTotal : min(glyphTotal, 32)
            for g in 0..<gLimit {
                let adv = outlines.advance(of: g)
                digest.addF32(adv)
                let contours = outlines.outline(of: g)
                digest.addU64(UInt64(contours.count))
                for contour in contours {
                    digest.addU64(UInt64(contour.count))
                    for p in contour {
                        digest.addF32(p.x)
                        digest.addF32(p.y)
                    }
                }
                if detail {
                    print(String(format: "face[%d].outlines.glyph[%d] adv=%08x contours=%d", fi, g, adv.bitPattern, contours.count))
                    for (ci, contour) in contours.enumerated() {
                        for (pi, p) in contour.enumerated() {
                            print(String(format: "face[%d].outlines.glyph[%d].c[%d].p[%d] %08x %08x", fi, g, ci, pi, p.x.bitPattern, p.y.bitPattern))
                        }
                    }
                }
            }
            let kLimit = exhaustive ? min(glyphTotal, 128) : min(glyphTotal, 8)
            for a in 0..<kLimit {
                for b in 0..<kLimit {
                    let k = outlines.kerning(a, b)
                    digest.addF32(k)
                    if detail && k != 0 { print(String(format: "face[%d].outlines.kern[%d,%d] %08x", fi, a, b, k.bitPattern)) }
                }
            }
        } else {
            digest.addU64(0)
            if detail { print("face[\(fi)].outlines nil") }
        }
    }
    if let ff = OpenTypeFormulaFont(bytes) {
        digest.addU64(1)
        var glyphCount = 0
        while glyphCount < 65536 && ff.advance(of: UInt16(glyphCount)) != nil { glyphCount += 1 }
        digest.addU64(UInt64(ff.unitsPerEm))
        digest.addU64(UInt64(glyphCount))
        if detail { print("formula units=\(ff.unitsPerEm) glyphs=\(glyphCount)") }
        let gLimit = exhaustive ? glyphCount : min(glyphCount, 64)
        for g in 0..<gLimit {
            let gid = UInt16(g)
            let name = ff.name(of: gid)
            let rev = ff.glyph(named: name)
            let adv = ff.advance(of: gid).map(UInt64.init) ?? UInt64.max
            let m10 = ff.metrics(of: gid, size: 10)
            let m1000 = ff.metrics(of: gid, size: 1000)
            var steps = 0
            let outline = ff.outline(of: gid, steps: &steps)
            digest.addStr(name)
            digest.addU64(UInt64(rev))
            digest.addU64(adv)
            for m in [m10, m1000] {
                digest.addF64(Double(m.advance))
                digest.addF64(Double(m.bounds.origin.x))
                digest.addF64(Double(m.bounds.origin.y))
                digest.addF64(Double(m.bounds.size.width))
                digest.addF64(Double(m.bounds.size.height))
            }
            if let elems = outline {
                digest.addU64(1)
                digest.addU64(UInt64(steps))
                digest.addU64(UInt64(elems.count))
                for e in elems {
                    switch e {
                    case let .move(p):
                        digest.addU64(1)
                        digest.addF64(Double(p.x))
                        digest.addF64(Double(p.y))
                    case let .line(p):
                        digest.addU64(2)
                        digest.addF64(Double(p.x))
                        digest.addF64(Double(p.y))
                    case let .curve(a, b, c):
                        digest.addU64(3)
                        digest.addF64(Double(a.x))
                        digest.addF64(Double(a.y))
                        digest.addF64(Double(b.x))
                        digest.addF64(Double(b.y))
                        digest.addF64(Double(c.x))
                        digest.addF64(Double(c.y))
                    }
                }
            } else {
                digest.addU64(0)
            }
            if detail {
                let ec = outline?.count ?? -1
                print(String(
                    format: "formula.g[%d] name=%@ rev=%u adv=%llu m10=%016llx,%016llx,%016llx,%016llx,%016llx m1000=%016llx,%016llx,%016llx,%016llx,%016llx steps=%d elems=%d",
                    g, escape(name), rev, adv,
                    Double(m10.advance).bitPattern, Double(m10.bounds.origin.x).bitPattern, Double(m10.bounds.origin.y).bitPattern, Double(m10.bounds.size.width).bitPattern, Double(m10.bounds.size.height).bitPattern,
                    Double(m1000.advance).bitPattern, Double(m1000.bounds.origin.x).bitPattern, Double(m1000.bounds.origin.y).bitPattern, Double(m1000.bounds.size.width).bitPattern, Double(m1000.bounds.size.height).bitPattern,
                    steps, ec
                ))
                if let elems = outline {
                    for (ei, e) in elems.enumerated() {
                        switch e {
                        case let .move(p):
                            print(String(format: "formula.g[%d].e[%d] M %016llx %016llx", g, ei, Double(p.x).bitPattern, Double(p.y).bitPattern))
                        case let .line(p):
                            print(String(format: "formula.g[%d].e[%d] L %016llx %016llx", g, ei, Double(p.x).bitPattern, Double(p.y).bitPattern))
                        case let .curve(a, b, c):
                            print(String(format: "formula.g[%d].e[%d] C %016llx %016llx %016llx %016llx %016llx %016llx", g, ei, Double(a.x).bitPattern, Double(a.y).bitPattern, Double(b.x).bitPattern, Double(b.y).bitPattern, Double(c.x).bitPattern, Double(c.y).bitPattern))
                        }
                    }
                }
            }
        }
        if exhaustive {
            for code in UInt32(0)...UInt32(0x10FFFF) {
                if let sc = Unicode.Scalar(code) {
                    let gi = ff.glyphIndex(for: sc)
                    digest.addU64(UInt64(gi))
                    if detail && gi != 0 { print(String(format: "formula.char[%x] %u", code, gi)) }
                }
            }
        } else {
            var probeCodes = Array(UInt32(0)..<128)
            probeCodes.append(contentsOf: [0x2211, 0x6F22, 0x1D465, 0x1F600])
            for code in probeCodes {
                if let sc = Unicode.Scalar(code) {
                    let gi = ff.glyphIndex(for: sc)
                    digest.addU64(UInt64(gi))
                    if detail && gi != 0 { print(String(format: "formula.char[%x] %u", code, gi)) }
                }
            }
        }
        for (ci, probe) in FORMULA_CHAR_PROBES.enumerated() {
            let g = ff.glyph(for: probe)
            digest.addU64(UInt64(g))
            if detail { print("formula.cprobe[\(ci)] \(g)") }
        }
        for (ti, text) in FORMULA_TEXT_PROBES.enumerated() {
            let m = ff.metrics(of: text, size: 20)
            digest.addF64(Double(m.advance))
            digest.addF64(Double(m.bounds.origin.x))
            digest.addF64(Double(m.bounds.origin.y))
            digest.addF64(Double(m.bounds.size.width))
            digest.addF64(Double(m.bounds.size.height))
            if detail {
                print(String(
                    format: "formula.tprobe[%d] %016llx,%016llx,%016llx,%016llx,%016llx",
                    ti, Double(m.advance).bitPattern, Double(m.bounds.origin.x).bitPattern, Double(m.bounds.origin.y).bitPattern, Double(m.bounds.size.width).bitPattern, Double(m.bounds.size.height).bitPattern
                ))
            }
        }
    } else {
        digest.addU64(0)
        if detail { print("formula nil") }
    }
    if !detail {
        print("\(label) \(digest.hex)")
        fflush(stdout)
    }
}

func loadRepoFonts(_ repo: String) -> [[UInt8]] {
    REPO_FONTS.map { rel in
        let data = try! Data(contentsOf: URL(fileURLWithPath: repo + "/" + rel))
        return [UInt8](data)
    }
}

let args = CommandLine.arguments
let repo = args.count > 1 ? args[1] : "."
let mode = args.count > 2 ? args[2] : "all"

switch mode {
case "files":
    while let path = readLine() {
        if path.isEmpty { continue }
        let data = try! Data(contentsOf: URL(fileURLWithPath: path))
        checkFont("file:\(path)", [UInt8](data), exhaustive: true, detail: false)
    }
case "crafted":
    let start = args.count > 3 ? (UInt64(args[3]) ?? 0) : 0
    let end = args.count > 4 ? (UInt64(args[4]) ?? 200_000) : 200_000
    let repoFonts = loadRepoFonts(repo)
    for seed in start..<end {
        let bytes = generateCrafted(seed, repoFonts)
        checkFont("crafted:\(seed)", bytes, exhaustive: false, detail: false)
    }
case "detail":
    let caseId = args.count > 3 ? args[3] : ""
    if caseId.hasPrefix("file:") {
        let path = String(caseId.dropFirst(5))
        let data = try! Data(contentsOf: URL(fileURLWithPath: path))
        checkFont(caseId, [UInt8](data), exhaustive: true, detail: true)
    } else if caseId.hasPrefix("crafted:"), let seed = UInt64(caseId.dropFirst(8)) {
        let repoFonts = loadRepoFonts(repo)
        let bytes = generateCrafted(seed, repoFonts)
        checkFont(caseId, bytes, exhaustive: false, detail: true)
    }
default:
    let repoFonts = loadRepoFonts(repo)
    for (rel, bytes) in zip(REPO_FONTS, repoFonts) {
        checkFont("repo:\(rel)", bytes, exhaustive: true, detail: false)
    }
    for seed in UInt64(0)..<200_000 {
        let bytes = generateCrafted(seed, repoFonts)
        checkFont("crafted:\(seed)", bytes, exhaustive: false, detail: false)
    }
}
"""


def scratch_root(repo: Path) -> Path:
    parent_out = repo.parent / "out"
    if parent_out.is_dir():
        return parent_out
    return Path(tempfile.gettempdir()) / "telegram-rust-compare"


def build_swift(repo: Path, scratch: Path) -> Path:
    pkg_dir = scratch / "compare-open-type-pkg"
    src_dir = pkg_dir / "Sources" / "swift-compare"
    src_dir.mkdir(parents=True, exist_ok=True)
    platform_services = (repo / "packages" / "PlatformServices").resolve()
    manifest = f"""// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SwiftCompareOpenType",
    platforms: [.macOS(.v10_13)],
    dependencies: [
        .package(path: "{platform_services}"),
    ],
    targets: [
        .executableTarget(
            name: "swift-compare",
            dependencies: [
                .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "PathRaster", package: "PlatformServices"),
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
    build_dir = scratch / "swift-compare-open-type"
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
            "open-type",
            "--example",
            "open_type_compare",
            "--release",
        ],
        env=env,
        check=True,
    )
    return target_dir / "release" / "examples" / "open_type_compare"


def list_real_fonts(repo: Path) -> list[str]:
    paths: list[str] = []
    repo_rels = [
        "skins/OfficialSkins/Fonts/OpenSans-Regular.ttf",
        "skins/OfficialSkins/Fonts/OpenSans-Italic.ttf",
        "skins/OfficialSkins/Fonts/OpenSans-SemiBold.ttf",
        "skins/OfficialSkins/Fonts/OpenSans-SemiBoldItalic.ttf",
        "Resources/fonts/SFCompactRounded-Semibold.otf",
        "packages/SwiftMath/Sources/SwiftMath/Resources/latinmodern-math.otf",
    ]
    for rel in repo_rels:
        full = repo / rel
        if full.is_file():
            paths.append(str(full.resolve()))
    for root_dir in [Path("/System/Library/Fonts"), Path("/Library/Fonts")]:
        if not root_dir.exists():
            continue
        for dirpath, dirnames, filenames in os.walk(root_dir):
            dirnames.sort()
            for name in sorted(filenames):
                full = Path(dirpath) / name
                if full.is_file() and os.access(full, os.R_OK):
                    paths.append(str(full))
    return paths


def report_detail(swift_bin: Path, rust_bin: Path, repo: Path, case_id: str) -> None:
    s_proc = subprocess.Popen([str(swift_bin), str(repo), "detail", case_id], stdout=subprocess.PIPE, text=True)
    r_proc = subprocess.Popen([str(rust_bin), str(repo), "detail", case_id], stdout=subprocess.PIPE, text=True)
    assert s_proc.stdout is not None and r_proc.stdout is not None
    line_no = 0
    while True:
        sl = s_proc.stdout.readline()
        rl = r_proc.stdout.readline()
        if not sl and not rl:
            break
        line_no += 1
        sl_s = sl.rstrip("\n")
        rl_s = rl.rstrip("\n")
        if sl_s != rl_s:
            s_proc.kill()
            r_proc.kill()
            place = (sl_s or rl_s).split(" ", 1)[0]
            print(f"case: {case_id}")
            print(f"place: {place} (line {line_no})")
            print(f"swift: {sl_s}")
            print(f"rust: {rl_s}")
            return
    s_proc.wait()
    r_proc.wait()


def compare_stream(
    swift_bin: Path,
    rust_bin: Path,
    repo: Path,
    cmd_args: list[str],
    stdin_lines: list[str] | None = None,
    record_into: list[str] | None = None,
    record_stride: int = 1,
) -> int:
    s_proc = subprocess.Popen(
        [str(swift_bin), str(repo)] + cmd_args,
        stdin=subprocess.PIPE if stdin_lines is not None else None,
        stdout=subprocess.PIPE,
        text=True,
    )
    r_proc = subprocess.Popen(
        [str(rust_bin), str(repo)] + cmd_args,
        stdin=subprocess.PIPE if stdin_lines is not None else None,
        stdout=subprocess.PIPE,
        text=True,
    )
    assert s_proc.stdout is not None and r_proc.stdout is not None
    if stdin_lines is not None:
        assert s_proc.stdin is not None and r_proc.stdin is not None
        payload = "\n".join(stdin_lines) + "\n"
        s_proc.stdin.write(payload)
        s_proc.stdin.close()
        r_proc.stdin.write(payload)
        r_proc.stdin.close()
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
            case_id = (sl_s or rl_s).rsplit(" ", 1)[0]
            print(f"DIFF at summary line {compared + 1}")
            print(f"summary swift: {sl_s}")
            print(f"summary rust:  {rl_s}")
            report_detail(swift_bin, rust_bin, repo, case_id)
            raise SystemExit(1)
        if record_into is not None and compared % record_stride == 0:
            record_into.append(sl_s)
        compared += 1
        if compared % 10_000 == 0:
            print(f"  ... {compared} cases matched", flush=True)
    s_rc = s_proc.wait()
    r_rc = r_proc.wait()
    if s_rc != 0 or r_rc != 0:
        print(f"exit codes failed: swift={s_rc} rust={r_rc}")
        raise SystemExit(1)
    return compared


def main() -> int:
    crate = Path(__file__).resolve().parent
    repo = crate.parent.parent
    scratch = scratch_root(repo)
    record_path = None
    crafted_count = 200_000
    skip_system = False
    args = sys.argv[1:]
    i = 0
    while i < len(args):
        if args[i] == "--record" and i + 1 < len(args):
            record_path = Path(args[i + 1])
            i += 2
        elif args[i] == "--crafted" and i + 1 < len(args):
            crafted_count = int(args[i + 1])
            i += 2
        elif args[i] == "--skip-system":
            skip_system = True
            i += 1
        else:
            i += 1
    swift_bin = build_swift(repo, scratch)
    rust_bin = build_rust(repo, scratch)
    recorded: list[str] = []
    real_paths = list_real_fonts(repo)
    if skip_system:
        real_paths = [p for p in real_paths if str(repo.resolve()) in p]
    print(f"Comparing {len(real_paths)} real font files (all glyphs, all characters, formula tables)...", flush=True)
    real_recorded: list[str] = []
    real_count = compare_stream(
        swift_bin,
        rust_bin,
        repo,
        ["files"],
        stdin_lines=real_paths,
        record_into=real_recorded if record_path is not None else None,
        record_stride=1,
    )
    if record_path is not None:
        repo_prefix = "file:" + str(repo.resolve()) + "/"
        for line in real_recorded:
            if line.startswith(repo_prefix):
                recorded.append("repo:" + line[len(repo_prefix) :])
    print(f"OK: {real_count} real font files matched with 0 differences", flush=True)
    print(f"Comparing {crafted_count} cut, damaged and crafted fonts...", flush=True)
    stride = max(1, crafted_count // 12_000)
    crafted_recorded: list[str] = []
    done = compare_stream(
        swift_bin,
        rust_bin,
        repo,
        ["crafted", "0", str(crafted_count)],
        record_into=crafted_recorded if record_path is not None else None,
        record_stride=stride,
    )
    if record_path is not None:
        recorded.extend(crafted_recorded)
        record_path.parent.mkdir(parents=True, exist_ok=True)
        record_path.write_text("\n".join(recorded) + "\n")
    print(f"OK: {done} cut, damaged and crafted fonts matched with 0 differences", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
