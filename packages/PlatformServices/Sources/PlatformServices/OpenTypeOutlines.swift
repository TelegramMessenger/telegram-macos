import Foundation
import PathRaster

public struct OpenTypeOutlines {
    public private(set) var ascent: Float = 0, descent: Float = 0, xHeight: Float = 0
    private let unitsPerEm: Float
    private let glyphs: Int, metrics: Int
    private let advances: FontBytes, characters: CharacterMap, kerning: FontBytes?
    private let outlines: TrueTypeOutlines

    public init?(_ face: OpenTypeFace) {
        guard let head = face.table("head"), let units = head.uint(18, 2), units > 0, let format = head.uint(50, 2), let glyphs = face.table("maxp")?.uint(4, 2), glyphs > 0,
              let line = face.table("hhea"), let ascent = line.uint(4, 2), let descent = line.uint(6, 2), let metrics = line.uint(34, 2), metrics > 0,
              let advances = face.table("hmtx"), let characters = face.table("cmap").flatMap(Self.map), let locations = face.table("loca") else { return nil }
        (self.glyphs, self.metrics, self.advances, self.characters, unitsPerEm, kerning) = (glyphs, metrics, advances, characters, Float(units), face.table("kern"))
        outlines = TrueTypeOutlines(locations: locations, hasLongLocations: format != 0, glyphs: glyphs, unitsPerEm: Double(units)) { face.part("glyf", at: $0, count: $1) }
        (self.ascent, self.descent) = (Self.signed(ascent) / unitsPerEm, -Self.signed(descent) / unitsPerEm)
        let traits = face.table("OS/2"), height = traits?.uint(0, 2).flatMap { $0 > 1 ? traits?.uint(86, 2) : nil } ?? 0
        xHeight = height > 0 ? Self.signed(height) / unitsPerEm : glyph(for: "x").map { outline(of: $0).joined().reduce(0) { max($0, $1.y) } } ?? 0
    }

    private static func signed(_ value: Int) -> Float { Float(Int16(truncatingIfNeeded: value)) }

    private static func map(_ file: FontBytes) -> CharacterMap? {
        let starts = (0 ..< (file.uint(2, 2) ?? 0)).compactMap { index -> Int? in
            let kind = file.uint(4 + index * 8, 4) ?? 0x1_0000
            return kind < 0x1_0000 || kind == 0x3_0001 || kind == 0x3_000A ? file.uint(8 + index * 8, 4) : nil
        }
        let start = [12, 4].lazy.compactMap { format in starts.first { file.uint($0, 2) == format } }.first
        return start.flatMap { file.part($0, file.count) }.map(CharacterMap.init)
    }

    public func glyph(for scalar: Unicode.Scalar) -> Int? { characters.glyph(Int(scalar.value)).flatMap { $0 < glyphs ? $0 : nil } }

    public func advance(of glyph: Int) -> Float { Float(advances.uint(min(glyph, metrics - 1) * 4, 2) ?? 0) / unitsPerEm }

    public func kerning(_ first: Int, _ second: Int) -> Float {
        guard let file = kerning, file.uint(0, 2) == 0, let count = file.uint(2, 2) else { return 0 }
        let pair = first << 16 | second
        var start = 4
        for _ in 0 ..< min(count, 8) {
            guard let size = file.uint(start + 2, 2), let kind = file.uint(start + 4, 2), let pairs = file.uint(start + 6, 2) else { break }
            if kind == 1 {
                let at = start + 14 + FontBytes.first(pairs) { (file.uint(start + 14 + $0 * 6, 4) ?? .max) >= pair } * 6
                if file.uint(at, 4) == pair, let value = file.uint(at + 4, 2) { return Self.signed(value) / unitsPerEm }
            }
            start += max(size, 6)
        }
        return 0
    }

    public func outline(of glyph: Int) -> [[SIMD2<Float>]] {
        var room = TrueTypeOutlines.mostSteps
        let (contours, isWhole) = outlines.outline(glyph, &room)
        return isWhole ? contours.map { $0.map { SIMD2<Float>($0) } } : []
    }
}
