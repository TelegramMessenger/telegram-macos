import Foundation

final class SvgTypeCase {
    private let source: SvgFonts
    private var known: [SvgFontStyle: Range<Int>] = [:], outlines: [Int: [SvgPath]] = [:]
    private(set) var fonts: [SvgFont] = []

    init(_ source: @escaping SvgFonts) { self.source = source }

    func font(_ style: SvgFontStyle, with scalar: Unicode.Scalar) -> (font: Int, glyph: Int)? {
        let choice = fonts(style)
        return choice.lazy.compactMap { index in self.fonts[index].glyph(for: scalar).map { (index, $0) } }.first
    }

    func fonts(_ style: SvgFontStyle) -> Range<Int> {
        if let range = known[style] { return range }
        let start = fonts.count
        fonts += source(style)
        let range = start ..< fonts.count
        known[style] = range
        return range
    }

    func outline(_ font: Int, _ glyph: Int, isItalic: Bool) -> [SvgPath] {
        let key = font << 32 | glyph
        if let paths = outlines[key] { return paths }
        let slant: Float = isItalic && !fonts[font].isItalic ? 0.25 : 0
        let paths = fonts[font].outline(of: glyph).filter { $0.count > 3 && $0.count % 3 == 1 }.map { SvgPath(points: $0.flatMap { [$0.x + $0.y * slant, $0.y] }, isClosed: true) }
        if outlines.count >= 4096 { outlines = [:] }
        outlines[key] = paths
        return paths
    }
}

struct SvgLetter {
    var scalar: Unicode.Scalar
    let look: Int
    var place = SIMD2<Float>(repeating: .nan), move = SIMD2<Float>.zero, turn = Float.nan
    var font = -1, glyph = -1
    var advance: Float = 0, gap: Float = 0, stretch: Float = 1
    var isMark: Bool { scalar.properties.canonicalCombiningClass != .notReordered }
}

struct SvgLine {
    var letters: [SvgLetter] = [], looks: [SvgLook] = [], drops: [Float] = [], fades: [Float] = []
    var lengths: [(letters: Range<Int>, size: Float, scales: Bool)] = []
    var isAfterSpace = true, isLeftOut = false
    var box = SvgPath(points: [], isClosed: true)
}
