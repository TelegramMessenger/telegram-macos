import Colors; import AppKit
import DocumentXPC
import LoomCore; import LoomUI
import PlatformServices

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
        let layout = PlatformPDFLayout(page: CGSize(width: 612, height: 792), margin: 36, maximumPages: 1024, maximumBytes: 32 * 1024 * 1024)
        return Platform.current.pdf(of: text.bridged, layout: layout)
    }

    public static func raster(_ content: DocumentFilePreview.Text, size: CGSize) -> LoomPixelImage? {
        guard let text = label(content), size.width >= 1, size.height >= 1, size.width <= DocumentFilePreview.maximumImageSide, size.height <= DocumentFilePreview.maximumImageSide else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: size.width.rounded(.down), height: size.height.rounded(.down))
        return LoomRaster.image(in: bounds, scale: 1, flipped: false) { context in
            context.setFillColor(PlatformColor.white.cgColor)
            context.fill(bounds)
            text.draw(in: CGRect(x: 16, y: 16, width: max(1, size.width - 32), height: max(1, size.height - 32)), context: context, truncates: true)
        }
    }
}
