import AppKit
import DocumentXPC
import LoomUI

public enum DocumentPreviewRenderer {
    public static func label(_ content: DocumentFilePreview.Text) -> LoomCoreTextBackend.Label? {
        typealias Label = LoomCoreTextBackend.Label
        var spans: [Label.Span] = []
        switch content {
        case let .rich(value):
            guard value.isSanitized, let rich = value.mapSpans({ run in
                var span = Label.Span(run.text, font: run.font, color: run.foreground)
                span.background = run.background
                span.underlineStyle = run.underline
                span.strikeStyle = run.strikethrough
                span.alignment = run.alignment
                span.link = run.link
                return span
            }) else { return nil }
            spans = rich
        case let .markdown(value):
            guard value.isValid else { return nil }
            let source = value.text as NSString
            let font = NSFont.systemFont(ofSize: 14)
            var start = 0
            for entity in value.entities {
                let range = entity.range
                if start < range.lowerBound {
                    spans.append(.init(source.substring(with: NSRange(start..<range.lowerBound)), font: font))
                }
                var span = Label.Span(source.substring(with: NSRange(range)), font: font)
                switch entity.type {
                case .Bold: span.font = .boldSystemFont(ofSize: 14)
                case .Italic: span.font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
                case .Code, .Pre: span.font = .userFixedPitchFont(ofSize: 14) ?? font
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
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(origin: .zero, size: size))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        text.draw(in: CGRect(x: 16, y: 16, width: max(1, size.width - 32), height: max(1, size.height - 32)), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }
}
