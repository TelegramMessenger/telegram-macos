import Foundation
import PlatformServices

final class FakeFormulaFonts: PlatformFormulaFonts {
    func font(contentsOf url: URL) -> PlatformFormulaFont? { FakeFormulaFont() }
}

final class FakeFormulaFont: PlatformFormulaFont {
    private static let characters: [Character: String] = ["(": "parenleft", "\u{221A}": "radical", "\u{2211}": "summation"]
    private static let measured: [String: PlatformGlyphMetrics] = [
        "radical.v1": PlatformGlyphMetrics(advance: 800, bounds: CGRect(x: 0, y: -1160, width: 800, height: 1200)),
        "plus": PlatformGlyphMetrics(advance: 778, bounds: CGRect(x: 56, y: -83, width: 666, height: 666)),
        "arrowright": PlatformGlyphMetrics(advance: 500, bounds: CGRect(x: 0, y: 200, width: 500, height: 100)),
        "uni27F6": PlatformGlyphMetrics(advance: 1000, bounds: CGRect(x: 0, y: 200, width: 1000, height: 100)),
    ]
    private static let plain = PlatformGlyphMetrics(advance: 500, bounds: CGRect(x: 0, y: -200, width: 500, height: 900))

    let unitsPerEm = 1000
    private var names = [".notdef"]

    func glyph(named name: String) -> UInt16 {
        if let known = names.firstIndex(of: name) { return UInt16(known) }
        names.append(name)
        return UInt16(names.count - 1)
    }

    func name(of glyph: UInt16) -> String { names[Int(glyph)] }

    func glyph(for character: Character) -> UInt16 {
        Self.characters[character].map(glyph(named:)) ?? 0
    }

    func metrics(of glyph: UInt16, size: CGFloat) -> PlatformGlyphMetrics {
        scaled(Self.measured[name(of: glyph)] ?? Self.plain, repeated: 1, size: size)
    }

    func raster(_: PlatformFormulaDrawing, width _: Int, height _: Int, scale _: CGFloat, color _: PlatformColor) -> PlatformImage? { nil }

    func metrics(of text: String, size: CGFloat) -> PlatformGlyphMetrics {
        scaled(Self.plain, repeated: CGFloat(text.count), size: size)
    }

    private func scaled(_ metrics: PlatformGlyphMetrics, repeated: CGFloat, size: CGFloat) -> PlatformGlyphMetrics {
        let unit = size / CGFloat(unitsPerEm)
        let bounds = metrics.bounds
        return PlatformGlyphMetrics(
            advance: metrics.advance * repeated * unit,
            bounds: CGRect(x: bounds.minX * unit, y: bounds.minY * unit, width: bounds.width * repeated * unit, height: bounds.height * unit)
        )
    }
}
