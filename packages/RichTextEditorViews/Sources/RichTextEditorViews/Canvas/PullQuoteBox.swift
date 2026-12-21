import AppKit
import LoomUI
import RichTextEditorCore

@available(macOS 12, *)
final class PullQuoteBox {
    static let horizontalPadding: CGFloat = 12
    static let verticalPadding: CGFloat = 8
    static let authorSpacing: CGFloat = 2

    let id: BlockID
    let layout: BlockLayout
    let mapper: AttributedStringMapper

    var frame: CGRect = .zero
    var nodeStart: Int = 0

    let authorLayout: BlockLayout
    private static let authorParagraph = ParagraphAttributes(alignment: .center)

    init(pullQuote: PullQuote, mapper: AttributedStringMapper, width: CGFloat) {
        self.id = pullQuote.id
        self.mapper = mapper
        let inner = Self.innerWidth(width)
        self.layout = BlockLayout(
            attributedString: mapper.attributedString(for: ParagraphBlock(id: pullQuote.id, style: .pullQuote, runs: pullQuote.runs)),
            width: inner)
        self.authorLayout = BlockLayout(
            attributedString: mapper.attributedString(for: ParagraphBlock(
                id: pullQuote.id, style: .caption, paragraph: PullQuoteBox.authorParagraph,
                runs: quoteAuthorRenderRuns(pullQuote.author, textColor: PullQuoteBox.authorColor(mapper)))),
            width: inner)
    }

    private static func authorColor(_ mapper: AttributedStringMapper) -> RGBAColor? {
        mapper.appearance.linkColor.rgba
    }

    var textOrigin: CGPoint { CGPoint(x: frame.minX + Self.horizontalPadding, y: frame.minY + Self.verticalPadding) }

    var authorLength: Int { authorLayout.length }
    var authorOrigin: CGPoint {
        CGPoint(x: textOrigin.x, y: textOrigin.y + quoteTextHeight + Self.authorSpacing)
    }

    private var quoteTextHeight: CGFloat {
        let height = layout.boundingHeight
        guard textLength == 0 else { return height }
        let font = mapper.styleSheet.font(for: .pullQuote, attributes: CharacterAttributes())
        return max(height, font.ascender - font.descender + font.leading)
    }

    private var authorFont: NSFont {
        mapper.styleSheet.font(for: .caption, attributes: CharacterAttributes(bold: true, italic: true))
    }

    private var authorEmptyLineHeight: CGFloat {
        guard authorLayout.length == 0 else { return 0 }
        let font = authorFont
        return font.ascender - font.descender + font.leading
    }

    func authorTypingAttributes() -> [NSAttributedString.Key: Any] {
        var ca = CharacterAttributes(); ca.bold = true; ca.italic = true
        ca.foreground = PullQuoteBox.authorColor(mapper)
        var attrs = mapper.attributes(for: ca, style: .caption)
        attrs[.paragraphStyle] = mapper.styleSheet.paragraphStyle(for: .caption, attributes: PullQuoteBox.authorParagraph)
        return attrs
    }

    var pillContentWidth: CGFloat {
        guard shouldShowAuthor else { return 0 }
        let width = layout.maxSelectionWidth
        if authorLength > 0 { return max(width, authorLayout.maxSelectionWidth) }
        let placeholderWidth = authorPlaceholder.size.width
        return max(width, placeholderWidth)
    }

    static func pullQuoteTypingAttributes(_ mapper: AttributedStringMapper) -> [NSAttributedString.Key: Any] {
        let probe = mapper.attributedString(for: ParagraphBlock(id: BlockID("pq-typing"), style: .pullQuote,
                                                                runs: [TextRun(text: " ")]))
        return probe.attributes(at: 0, effectiveRange: nil)
    }
}

@available(macOS 12, *)
extension PullQuoteBox: CanvasBlock {
    var shouldShowAuthor: Bool { authorLength > 0 || textLength > 0 }
    var nodeSize: Int { textLength + 2 + (shouldShowAuthor ? authorLength + 2 : 0) }
    var textLayout: BlockLayout { layout }
    var textStart: Int { nodeStart }
    var textLength: Int { layout.length }
    var authorRegionStart: Int { nodeStart + textLength + 2 }
    var height: CGFloat {
        shouldShowAuthor
            ? quoteOnlyHeight + PullQuoteBox.authorSpacing + max(authorLayout.boundingHeight, authorEmptyLineHeight)
            : quoteOnlyHeight
    }
    var quoteOnlyHeight: CGFloat {
        Self.verticalPadding + quoteTextHeight + Self.verticalPadding
    }
    private static func innerWidth(_ width: CGFloat) -> CGFloat {
        max(width - horizontalPadding - horizontalPadding, 1)
    }
    func setWidth(_ width: CGFloat) {
        let inner = Self.innerWidth(width)
        layout.setWidth(inner)
        authorLayout.setWidth(inner)
    }
    func currentBlock() -> Block {
        .pullQuote(PullQuote(id: id,
                             runs: mapper.runs(from: layout.attributedString),
                             author: quoteAuthorStripAmbientStyle(mapper.runs(from: authorLayout.attributedString),
                                                                  textColor: PullQuoteBox.authorColor(mapper))))
    }
    func closestPosition(toCanvasPoint point: CGPoint) -> Int {
        if shouldShowAuthor, point.y >= authorOrigin.y {
            return authorRegionStart
                + authorLayout.closestOffset(toPoint: CGPoint(x: point.x - authorOrigin.x, y: point.y - authorOrigin.y))
        }
        return textStart + layout.closestOffset(toPoint: CGPoint(x: point.x - textOrigin.x, y: point.y - textOrigin.y))
    }
    func leafRegions() -> [LeafTextRegion] {
        var regions = [LeafTextRegion(layout: layout, globalStart: nodeStart, length: textLength,
                                      ref: .pullQuote(id), canvasOrigin: textOrigin)]
        if shouldShowAuthor {
            regions.append(LeafTextRegion(layout: authorLayout, globalStart: authorRegionStart, length: authorLength,
                                          ref: .quoteAuthor(id), canvasOrigin: authorOrigin))
        }
        return regions
    }
    func contextualPaint() -> [LoomContextPaint] {
        let quote = layout.textPaint(at: textOrigin)
        guard shouldShowAuthor else { return [quote] }
        let origin = authorOrigin
        let author = authorLayout.textPaint(at: origin)
        guard authorLength == 0 else { return [quote, author] }
        let rect = CGRect(origin: origin, size: CGSize(width: Self.innerWidth(frame.width), height: authorEmptyLineHeight))
        return [quote, author, .text(LoomContextText(authorPlaceholder, in: rect))]
    }

    private var authorPlaceholder: LoomCoreTextBackend.Label {
        LoomCoreTextBackend.Label(quoteAuthorPlaceholderText, font: authorFont, color: .placeholderTextColor, alignment: .center)
    }
}
