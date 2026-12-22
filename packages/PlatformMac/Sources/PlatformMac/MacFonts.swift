import AppKit

struct MacFonts: PlatformFonts {
    private final class Typeface: PlatformTypeface {
        private let font: CTFont, name: String

        init(_ font: CTFont) { (self.font, name) = (font, CTFontCopyPostScriptName(font) as String) }

        var glyphCount: Int { CTFontGetGlyphCount(font) }
        func glyphName(_ glyph: UInt16) -> String? { CTFontCopyNameForGlyph(font, glyph) as String? }
        func width(of text: String) -> CGFloat { CTLineGetTypographicBounds(line(text), nil, nil, nil) }

        func runs(in text: String) -> [(font: String, glyphs: [UInt16])] {
            (CTLineGetGlyphRuns(line(text)) as? [CTRun] ?? []).map { run in
                var glyphs = [CGGlyph](repeating: 0, count: CTRunGetGlyphCount(run))
                CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
                let used = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName].map { $0 as! CTFont } ?? font
                return (CFEqual(used, font) ? name : CTFontCopyPostScriptName(used) as String, glyphs)
            }
        }

        private func line(_ text: String) -> CTLine { CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font])) }
    }

    func typeface(named name: String?, size: CGFloat) -> PlatformTypeface {
        Typeface(name.map { CTFontCreateWithName($0 as CFString, size, nil) } ?? NSFont.systemFont(ofSize: size))
    }
}
