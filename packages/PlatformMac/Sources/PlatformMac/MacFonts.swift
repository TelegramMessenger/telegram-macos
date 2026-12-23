import AppKit
import PlatformServices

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

    func nativeFont(named name: String?, size: CGFloat, bold: Bool, italic: Bool) -> AnyObject? {
        guard size.isFinite, size > 0 else { return nil }
        var font = name.flatMap { NSFont(name: $0, size: size) } ?? NSFont.systemFont(ofSize: size)
        if bold { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
        if italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        return font
    }
}

extension MacPlatform {
    public func pdf(of text: NSAttributedString, layout: PlatformPDFLayout) -> Data? {
        guard layout.isValid else { return nil }
        let data = NSMutableData()
        var page = CGRect(origin: .zero, size: layout.page)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &page, nil) else { return nil }
        let setter = CTFramesetterCreateWithAttributedString(text)
        let path = CGPath(rect: page.insetBy(dx: layout.margin, dy: layout.margin), transform: nil)
        var offset = 0
        var pages = 0
        repeat {
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: offset, length: 0), path, nil)
            let visible = CTFrameGetVisibleStringRange(frame)
            guard text.length == 0 || visible.length > 0, pages < layout.maximumPages else { context.closePDF(); return nil }
            context.beginPDFPage(nil)
            context.textMatrix = .identity
            CTFrameDraw(frame, context)
            context.endPDFPage()
            offset += visible.length
            pages += 1
            guard data.length <= layout.maximumBytes else { context.closePDF(); return nil }
        } while offset < text.length
        context.closePDF()
        return data.length <= layout.maximumBytes ? data as Data : nil
    }
}
