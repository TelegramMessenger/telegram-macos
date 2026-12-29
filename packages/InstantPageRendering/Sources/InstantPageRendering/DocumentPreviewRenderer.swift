import Colors
import DocumentXPC
import Foundation
import LoomCore; import LoomUI
import PlatformServices
#if canImport(CoreGraphics) && !LOOM_PORTABLE
import MacPixels
#else
import ThemeInk
#endif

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
                span.alignment = part.run?.alignment.map { [.left, .center, .right, .justified, .natural][$0] }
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
        let layout = PlatformPDFLayout(page: CGSize(width: 612, height: 792), margin: 36, maximumPages: 1024, maximumBytes: 32 * 1024 * 1024)
        return Platform.current.pdf(of: pageText(text), layout: layout)
    }

    static func pageText(_ label: LoomCoreTextBackend.Label) -> NSAttributedString {
        #if canImport(AppKit)
        return label.bridged
        #else
        let key = NSAttributedString.Key("LoomAlignment"), result = NSMutableAttributedString(attributedString: label.bridged)
        label.bridged.enumerateAttribute(key, in: NSRange(location: 0, length: label.length)) { value, range, _ in
            guard let alignment = (value as? Int).flatMap(LoomLabelAlignment.init) else { return }
            result.addAttribute(key, value: alignment == .center ? PlatformPDFAlignment.center : alignment == .right ? .trailing : .leading, range: range)
        }
        return result
        #endif
    }

    public static func raster(_ content: DocumentFilePreview.Text, size: CGSize) -> PlatformServices.PlatformImage? {
        guard let text = label(content), size.width >= 1, size.height >= 1, size.width <= DocumentFilePreview.maximumImageSide, size.height <= DocumentFilePreview.maximumImageSide else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: size.width.rounded(.down), height: size.height.rounded(.down))
        let page = CGRect(x: 16, y: 16, width: max(1, size.width - 32), height: max(1, size.height - 32))
        #if canImport(CoreGraphics) && !LOOM_PORTABLE
        return LoomRaster.image(in: bounds, scale: 1, flipped: false) { context in
            context.setFillColor(PlatformColor.white.cgColor)
            context.fill(bounds)
            text.draw(in: page, context: context, truncates: true)
        }.map { PlatformServices.PlatformImage($0) }
        #else
        var drawing = LoomPictureDrawing(size: bounds.size, isOpaque: true)
        drawing.fill(bounds, PlatformColor.white.cgColor)
        let state = ["width": Value.double(Double(page.width)), "height": .double(Double(page.height))]
        if let ink = ThemeInk.textPage.renderIfPossible(state: state, theme: .light, labels: ["page.text": text], size: page.size, { $0.renderedImage(scale: 1) }) {
            drawing.draw(ink, in: page)
        }
        return drawing.image().map { PlatformServices.PlatformImage($0) }
        #endif
    }
}

private func color(_ value: [Double]) -> LoomColor {
    PlatformColor(red: value[0], green: value[1], blue: value[2], alpha: value[3]).cgColor
}

extension DocumentTextRun {
    fileprivate var font: LoomFont? {
        guard fontName != nil || fontSize != nil || bold || italic else { return nil }
        #if canImport(AppKit)
        let font = Platform.current.fonts.nativeFont(named: fontName, size: CGFloat(fontSize ?? 12), bold: bold, italic: italic)
        return LoomFont.attribute(font)
        #else
        var face = LoomFontFace(name: fontName ?? LoomFontFace.systemName, weight: bold ? .bold : .regular)
        face.isItalic = italic
        face.isMonospaced = fontName.map { name in ["Courier", "Menlo", "Monaco", "Consolas", "Mono"].contains { name.contains($0) } } ?? false
        return LoomFont(face: face, size: CGFloat(fontSize ?? 12))
        #endif
    }
}

#if !canImport(AppKit)
extension LoomFont: @retroactive PlatformPDFFontValue {
    public var pdfFont: PlatformPDFFont {
        PlatformPDFFont(name: face.name == LoomFontFace.systemName ? nil : face.name, size: pointSize, isBold: isBold, isItalic: isItalic, isMonospaced: isMonospaced)
    }
}

extension LoomColor: @retroactive PlatformPDFColorValue {
    public var pdfColor: PlatformColor { PlatformColor(red: red, green: green, blue: blue, alpha: alpha) }
}
#endif
