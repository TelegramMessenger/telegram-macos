import Colors; import AppKit
import DocumentXPC
import LoomCore; import LoomUI

public enum DocumentPreviewRenderer {
    public static func label(_ content: DocumentFilePreview.Text) -> LoomCoreTextBackend.Label? {
        typealias Label = LoomCoreTextBackend.Label
        var spans: [Label.Span] = []
        switch content {
        case let .rich(value):
            guard value.isSanitized, let rich = value.spans else { return nil }
            spans = rich.map { part in
                var span = Label.Span(part.text, font: part.run?.font, color: part.run?.foreground.map(color))
                span.background = part.run?.background.map(color)
                span.underlineStyle = part.run?.underline
                span.strikeStyle = part.run?.strikethrough
                span.alignment = part.run?.alignment.flatMap(NSTextAlignment.init(rawValue:))
                span.link = part.run?.link
                return span
            }
        case let .markdown(value):
            guard value.isValid else { return nil }
            let source = value.text as NSString
            let font = LoomFont.systemFont(ofSize: 14)
            var start = 0
            for entity in value.entities {
                let range = entity.range
                if start < range.lowerBound {
                    spans.append(.init(source.substring(with: NSRange(start..<range.lowerBound)), font: font))
                }
                var span = Label.Span(source.substring(with: NSRange(range)), font: font)
                switch entity.type {
                case .Bold: span.font = .boldSystemFont(ofSize: 14)
                case .Italic: span.font = font.italicized()
                case .Code, .Pre: span.font = .fixedPitch(ofSize: 14) ?? font
                case .Strikethrough: span.strikethrough = true
                case let .TextUrl(url): span.link = url
                case .Spoiler, .BlockQuote: break
                }
                spans.append(span)
                start = range.upperBound
            }
            if start < source.length { spans.append(.init(source.substring(from: start), font: font)) }
        }
        return Label(spans: spans, color: nil)
    }

    public static func pdf(_ content: DocumentFilePreview.Text) -> Data? {
        guard let text = label(content) else { return nil }
        guard text.length <= DocumentTextPolicy.maximumTextUnits, text.string.utf8.count <= DocumentTextPolicy.maximumInputBytes else { return nil }
        let data = NSMutableData()
        var page = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &page, nil) else { return nil }
        let setter = text.framesetter
        let path = CGPath(rect: page.insetBy(dx: 36, dy: 36), transform: nil)
        var offset = 0
        var pages = 0
        repeat {
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: offset, length: 0), path, nil)
            let visible = CTFrameGetVisibleStringRange(frame)
            guard text.length == 0 || visible.length > 0, pages < 1024 else { context.closePDF(); return nil }
            context.beginPDFPage(nil)
            context.textMatrix = .identity
            CTFrameDraw(frame, context)
            context.endPDFPage()
            offset += visible.length
            pages += 1
            guard data.length <= 32 * 1024 * 1024 else { context.closePDF(); return nil }
        } while offset < text.length
        context.closePDF()
        return data.length <= 32 * 1024 * 1024 ? data as Data : nil
    }

    public static func raster(_ content: DocumentFilePreview.Text, size: CGSize) -> CGImage? {
        guard let text = label(content), size.width >= 1, size.height >= 1, size.width <= DocumentFilePreview.maximumImageSide, size.height <= DocumentFilePreview.maximumImageSide else { return nil }
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: Int(size.width) * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(PlatformColor.white.cgColor)
        context.fill(CGRect(origin: .zero, size: size))
        text.draw(in: CGRect(x: 16, y: 16, width: max(1, size.width - 32), height: max(1, size.height - 32)), context: context, truncates: true)
        return context.makeImage()
    }
}

private func color(_ value: [Double]) -> CGColor {
    NSColor(deviceRed: value[0], green: value[1], blue: value[2], alpha: value[3]).cgColor
}

extension DocumentTextRun {
    fileprivate var font: NSFont? {
        guard fontName != nil || fontSize != nil || bold || italic else { return nil }
        let size = CGFloat(fontSize ?? 12)
        var font = fontName.flatMap { NSFont(name: $0, size: size) } ?? NSFont.systemFont(ofSize: size)
        if bold { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
        if italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        return font
    }
}
