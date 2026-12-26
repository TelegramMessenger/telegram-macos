import Foundation
import PathRaster

final class PortablePDFTypeface {
    struct Code: Hashable {
        let glyph: UInt16
        let text: String
    }

    typealias Shape = [(glyph: UInt16, text: String)]

    private static let maximumGlyphBytes = 1 << 20, maximumOutlineBytes = 1 << 24, maximumDepth = 8

    let name: String
    let font: OpenTypeFont
    let ascent: CGFloat
    let descent: CGFloat
    let leading: CGFloat
    let underlinePosition: CGFloat
    let underlineThickness: CGFloat
    let xHeight: CGFloat
    let capHeight: CGFloat
    let box: [CGFloat]
    let italicAngle: CGFloat
    let isSlanted: Bool
    private let face: OpenTypeFace
    private let glyphCount: Int
    private(set) var codes = [Code(glyph: 0, text: "")]
    private var numbers: [Code: UInt16] = [:]

    init?(_ face: OpenTypeFace) {
        guard face.has("glyf"), face.has("loca"), let head = face.table("head"), let hhea = face.table("hhea"),
              let count = face.table("maxp")?.uint(4, 2), count > 0, let units = head.uint(18, 2), (16...16384).contains(units),
              let font = OpenTypeFont(face) else { return nil }
        let metrics = face.table("OS/2")
        if let type = metrics?.uint(8, 2), type & 0x000F == 2 || type & 0x0300 != 0 { return nil }
        func em(_ table: FontBytes?, _ offset: Int) -> CGFloat? {
            table?.uint(offset, 2).map { CGFloat(Int16(bitPattern: UInt16($0))) / CGFloat(units) }
        }
        func bounded(_ value: CGFloat?, _ fallback: CGFloat) -> CGFloat {
            guard let value, value > 0, value <= 4 else { return fallback }
            return value
        }
        let post = face.table("post")
        let isExtended = (metrics?.uint(0, 2) ?? 0) >= 2
        let names = face.names
        let allowed = (names.postScript.first ?? names.family.first ?? "Font").unicodeScalars.filter { $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0) || $0 == "-") }
        name = String(String.UnicodeScalarView(allowed.prefix(63)))
        ascent = bounded(em(hhea, 4), 0.9)
        descent = bounded(em(hhea, 6).map { -$0 }, 0.25)
        leading = bounded(em(hhea, 8), 0)
        underlinePosition = em(post, 8).flatMap { (-1...0).contains($0) ? $0 : nil } ?? -0.1
        underlineThickness = bounded(em(post, 10), 0.05)
        xHeight = bounded(isExtended ? em(metrics, 86) : nil, 0.5)
        capHeight = bounded(isExtended ? em(metrics, 88) : nil, 0.7)
        box = [36, 38, 40, 42].map { (em(head, $0) ?? 0) * 1000 }
        let angle = post?.uint(4, 4).map { CGFloat(Int32(bitPattern: UInt32($0))) / 65536 } ?? 0
        italicAngle = angle
        isSlanted = angle != 0 || names.style.contains { $0.contains("Italic") || $0.contains("Oblique") }
        (self.face, self.font, glyphCount) = (face, font, count)
    }

    func shape(_ character: Character) -> Shape? {
        let text = String(character)
        let composed = text.precomposedStringWithCanonicalMapping
        let visible = composed.unicodeScalars.reduce(0) { $0 + ($1.properties.isDefaultIgnorableCodePoint ? 0 : 1) }
        guard visible > 0 else { return [] }
        if visible > 1, composed.count == 1, let joined = composed.first {
            if let glyphs = font.shape(joined)?.glyphs, glyphs.count == 1 { return [(glyphs[0], text)] }
        }
        var shape = Shape(), pending = String.UnicodeScalarView()
        for scalar in composed.unicodeScalars {
            if scalar.properties.isDefaultIgnorableCodePoint {
                pending.append(scalar)
                continue
            }
            guard let glyph = font.glyph(of: scalar), glyph != 0 else { return nil }
            pending.append(scalar)
            shape.append((glyph, String(pending)))
            pending = String.UnicodeScalarView()
        }
        if !pending.isEmpty, !shape.isEmpty { shape[shape.count - 1].text.unicodeScalars.append(contentsOf: pending) }
        if shape.count == 1 { shape[0].text = text }
        return shape
    }

    func code(glyph: UInt16, text: String) -> UInt16? {
        let code = Code(glyph: glyph, text: text)
        if let number = numbers[code] { return number }
        guard let number = UInt16(exactly: codes.count) else { return nil }
        codes.append(code)
        numbers[code] = number
        return number
    }

    func program() -> [UInt8]? {
        guard let head = face.table("head"), head.bytes.count >= 54, let hhea = face.table("hhea"), let widths = face.table("hmtx"),
              let maximums = face.table("maxp"), let locations = face.table("loca"), let format = head.uint(50, 2) else { return nil }
        func location(_ glyph: Int) -> Int? {
            format == 0 ? locations.uint(glyph * 2, 2).map { $0 * 2 } : locations.uint(glyph * 4, 4)
        }
        var pending = codes.map { (glyph: Int($0.glyph), depth: 0) }
        var seen = Set<Int>(), outlines: [Int: [UInt8]] = [:], total = 0
        while let (glyph, depth) = pending.popLast() {
            guard glyph < glyphCount, depth <= Self.maximumDepth, seen.insert(glyph).inserted,
                  let start = location(glyph), let end = location(glyph + 1), end > start else { continue }
            let count = end - start
            total += min(count, Self.maximumOutlineBytes)
            guard count <= Self.maximumGlyphBytes, total <= Self.maximumOutlineBytes, let outline = face.bytes(of: "glyf", at: start, count: count) else { return nil }
            outlines[glyph] = outline
            pending += Self.components(outline).map { (glyph: $0, depth: depth + 1) }
        }
        var glyphs = [UInt8](), places = [UInt8]()
        for glyph in 0 ..< glyphCount {
            places += Self.number(glyphs.count, 4)
            if let outline = outlines[glyph] {
                glyphs += outline
                glyphs += [UInt8](repeating: 0, count: (4 - outline.count % 4) % 4)
            }
        }
        places += Self.number(glyphs.count, 4)
        var header = Array(head.bytes)
        header.replaceSubrange(8 ..< 12, with: [0, 0, 0, 0])
        header.replaceSubrange(50 ..< 52, with: [0, 1])
        var tables: [(String, [UInt8])] = [("glyf", glyphs), ("head", header), ("hhea", Array(hhea.bytes)), ("hmtx", Array(widths.bytes)), ("loca", places), ("maxp", Array(maximums.bytes))]
        for tag in ["cvt ", "fpgm", "prep"] {
            if let table = face.table(tag) { tables.append((tag, Array(table.bytes))) }
        }
        return Self.assemble(tables.sorted { $0.0 < $1.0 })
    }

    private static func components(_ outline: [UInt8]) -> [Int] {
        let outline = FontBytes(outline)
        guard let contours = outline.uint(0, 2), contours >= 0x8000 else { return [] }
        var components: [Int] = [], at = 10
        while let flags = outline.uint(at, 2), let glyph = outline.uint(at + 2, 2), components.count < 256 {
            components.append(glyph)
            at += flags & 0x1 != 0 ? 8 : 6
            if flags & 0x8 != 0 { at += 2 } else if flags & 0x40 != 0 { at += 4 } else if flags & 0x80 != 0 { at += 8 }
            if flags & 0x20 == 0 { break }
        }
        return components
    }

    private static func number(_ value: Int, _ size: Int) -> [UInt8] {
        (0 ..< size).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
    }

    private static func checksum(_ bytes: [UInt8]) -> UInt32 {
        var sum: UInt32 = 0, word: UInt32 = 0
        for (index, byte) in bytes.enumerated() {
            word = word << 8 | UInt32(byte)
            if index % 4 == 3 { (sum, word) = (sum &+ word, 0) }
        }
        let rest = bytes.count % 4
        return rest == 0 ? sum : sum &+ (word << UInt32((4 - rest) * 8))
    }

    private static func assemble(_ tables: [(String, [UInt8])]) -> [UInt8] {
        let selector = Int.bitWidth - 1 - tables.count.leadingZeroBitCount
        let range = (1 << selector) * 16
        var font = number(0x10000, 4) + number(tables.count, 2) + number(range, 2)
        font += number(selector, 2) + number(tables.count * 16 - range, 2)
        var place = 12 + tables.count * 16, body = [UInt8](), header = 0
        for (tag, table) in tables {
            if tag == "head" { header = place }
            font += Array(tag.utf8) + number(Int(checksum(table)), 4)
            font += number(place, 4) + number(table.count, 4)
            let padded = table + [UInt8](repeating: 0, count: (4 - table.count % 4) % 4)
            body += padded
            place += padded.count
        }
        font += body
        if header > 0, header + 12 <= font.count {
            font.replaceSubrange(header + 8 ..< header + 12, with: number(Int(0xB1B0_AFBA &- checksum(font)), 4))
        }
        return font
    }
}
