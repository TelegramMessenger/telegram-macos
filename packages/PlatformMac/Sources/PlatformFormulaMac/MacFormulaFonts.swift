import CoreText
import Foundation
import MacPixels
import PlatformServices

public final class MacFormulaFonts: PlatformFormulaFonts {
    public static let shared = MacFormulaFonts()
    private let lock = NSLock()
    private var fonts: [URL: MacFormulaFont] = [:]

    public init() {}

    public func font(contentsOf url: URL) -> PlatformFormulaFont? {
        lock.withLock {
            if let font = fonts[url] { return font }
            let font = MacFormulaFont(contentsOf: url)
            fonts[url] = font
            return font
        }
    }
}

final class MacFormulaFont: PlatformFormulaFont {
    private let outlines: CGFont
    private let sizes = NSCache<NSNumber, CTFont>()

    init?(contentsOf url: URL) {
        guard let file = CGDataProvider(filename: url.path), let outlines = CGFont(file) else { return nil }
        self.outlines = outlines
        sizes.countLimit = 32
    }

    var unitsPerEm: Int { Int(outlines.unitsPerEm) }
    let measuresControlPoints = true

    func glyph(named name: String) -> UInt16 { outlines.getGlyphWithGlyphName(name: name as CFString) }

    func name(of glyph: UInt16) -> String { outlines.name(for: glyph) as String? ?? "" }

    func glyph(for character: Character) -> UInt16 {
        let units = Array(character.utf16)
        var glyphs = [UInt16](repeating: 0, count: units.count)
        return CTFontGetGlyphsForCharacters(sized(CGFloat(unitsPerEm)), units, &glyphs, units.count) ? glyphs[0] : 0
    }

    func metrics(of glyph: UInt16, size: CGFloat) -> PlatformGlyphMetrics {
        let font = sized(size)
        return PlatformGlyphMetrics(advance: CGFloat(CTFontGetAdvancesForGlyphs(font, .horizontal, [glyph], nil, 1)),
                                    bounds: CTFontGetBoundingRectsForGlyphs(font, .horizontal, [glyph], nil, 1))
    }

    func metrics(of text: String, size: CGFloat) -> PlatformGlyphMetrics {
        let line = line(text, size: size)
        return PlatformGlyphMetrics(advance: CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)),
                                    bounds: CTLineGetBoundsWithOptions(line, .useGlyphPathBounds))
    }

    func raster(_ drawing: PlatformFormulaDrawing, width: Int, height: Int, scale: CGFloat, color: PlatformColor) -> PlatformImage? {
        drawing.bitmap(width: width, height: height, scale: scale, color: color.cgColor).map { PlatformImage($0, scale: scale) }
    }

    func line(_ text: String, size: CGFloat, color: CGColor? = nil) -> CTLine {
        var attributes: [CFString: Any] = [kCTFontAttributeName: sized(size)]
        attributes[kCTForegroundColorAttributeName] = color
        return CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary))
    }

    func sized(_ size: CGFloat) -> CTFont {
        let key = NSNumber(value: Double(size))
        if let font = sizes.object(forKey: key) { return font }
        let font = CTFontCreateWithGraphicsFont(outlines, size, nil, nil)
        sizes.setObject(font, forKey: key)
        return font
    }
}
