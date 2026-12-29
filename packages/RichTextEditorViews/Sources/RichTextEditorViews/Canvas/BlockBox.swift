import Foundation
import RichTextEditorCore

@available(macOS 12, *)
final class BlockBox {
    let id: BlockID
    var style: ParagraphStyleName
    var listMembership: ListMembership?
    var paragraphAttributes: ParagraphAttributes
    let layout: BlockLayout
    let mapper: AttributedStringMapper

    var frame: CGRect = .zero
    var globalStart: Int = 0
    static let defaultVerticalInset: CGFloat = 8
    var topInset: CGFloat = BlockBox.defaultVerticalInset
    var bottomInset: CGFloat = BlockBox.defaultVerticalInset

    var isTextParagraph: Bool { listMembership == nil && (style == .body || style.editorHeadingSize != nil) }

    init(paragraph: ParagraphBlock, mapper: AttributedStringMapper, width: CGFloat) {
        id = paragraph.id
        style = paragraph.style
        listMembership = paragraph.list
        paragraphAttributes = paragraph.paragraph
        self.mapper = mapper
        layout = BlockLayout(attributedString: mapper.attributedString(for: paragraph),
                             width: max(width, 1))
    }

    var length: Int { layout.length }
    var height: CGFloat { max(layout.boundingHeight, emptyLineHeight) + topInset + bottomInset }
    var textOrigin: CGPoint { CGPoint(x: frame.minX, y: frame.minY + topInset) }

    private struct EmptyLineKey: Hashable {
        let style: ParagraphStyleName
        let lineHeightMultiple: Double
        let paragraphSpacingBefore: Double
        let paragraphSpacingAfter: Double
    }

    private static var measuredLineHeights: [EmptyLineKey: CGFloat] = [:]

    private var emptyLineHeight: CGFloat {
        guard layout.length == 0 else { return 0 }
        let pa = paragraphAttributes
        let key = EmptyLineKey(
            style: style,
            lineHeightMultiple: pa.lineHeightMultiple,
            paragraphSpacingBefore: pa.paragraphSpacingBefore,
            paragraphSpacingAfter: pa.paragraphSpacingAfter
        )
        if let cached = BlockBox.measuredLineHeights[key] { return cached }
        let probe = ParagraphBlock(id: BlockID.generate(), style: style, paragraph: pa, list: listMembership, runs: [TextRun(text: "x")])
        let measured = BlockLayout(attributedString: mapper.attributedString(for: probe), width: 100_000).boundingHeight
        BlockBox.measuredLineHeights[key] = measured
        return measured
    }

    func setWidth(_ width: CGFloat) { layout.setWidth(max(width, 1)) }

    var lineHeightMultiple: CGFloat {
        mapper.styleSheet.paragraphStyle(for: style, attributes: paragraphAttributes, list: listMembership).lineHeightMultiple
    }

    private struct DisplayOverrideKey: Equatable {
        var version: UInt64
        let alignment: TextAlignment
        let extraIndent: Double
        let forceBold: Bool
        let style: ParagraphStyleName
        let list: ListMembership?
        let paragraph: ParagraphAttributes
    }

    private var appliedDisplayOverride: DisplayOverrideKey?

    var displayParagraphAttributes: ParagraphAttributes {
        var attributes = paragraphAttributes
        if let override = appliedDisplayOverride {
            attributes.alignment = override.alignment
            attributes.firstLineIndent += override.extraIndent
            attributes.headIndent += override.extraIndent
        }
        return attributes
    }

    func emptyLineCaretOffset(width: CGFloat) -> CGFloat {
        let paragraph = mapper.styleSheet.paragraphStyle(for: style, attributes: displayParagraphAttributes, list: listMembership)
        let indent = min(max(paragraph.firstIndent, 0), width)
        switch paragraph.alignment {
        case .center: return (indent + width) / 2
        case .right: return width
        case .left, .natural, .justified: return indent
        }
    }

    func setExtraIndent(_ extraIndent: CGFloat) {
        guard extraIndent > 0 || appliedDisplayOverride != nil else { return }
        applyDisplayOverride(alignment: paragraphAttributes.alignment, extraIndent: Double(extraIndent), forceBold: false, mapper: mapper)
    }

    func applyDisplayOverride(alignment: TextAlignment, extraIndent: Double = 0, forceBold: Bool, mapper: AttributedStringMapper) {
        let key = DisplayOverrideKey(
            version: layout.contentVersion,
            alignment: alignment,
            extraIndent: extraIndent,
            forceBold: forceBold,
            style: style,
            list: listMembership,
            paragraph: paragraphAttributes
        )
        if appliedDisplayOverride == key {
            return
        }
        appliedDisplayOverride = key
        guard layout.length > 0 else { return }
        layout.setParagraphStyle(mapper.styleSheet.paragraphStyle(for: style, attributes: displayParagraphAttributes, list: listMembership),
                                 forceBold: forceBold)
        appliedDisplayOverride?.version = layout.contentVersion
    }

    struct LayoutKey: Equatable {
        let objectID: ObjectIdentifier
        let contentVersion: UInt64
        let style: ParagraphStyleName
        let list: ListMembership?
        let paragraph: ParagraphAttributes
        let topInset: CGFloat
        let bottomInset: CGFloat
    }

    var layoutKey: LayoutKey {
        LayoutKey(
            objectID: ObjectIdentifier(self),
            contentVersion: layout.contentVersion,
            style: style,
            list: listMembership,
            paragraph: paragraphAttributes,
            topInset: topInset,
            bottomInset: bottomInset
        )
    }

    private var cachedRuns: (version: UInt64, runs: [TextRun])?

    func currentParagraph() -> ParagraphBlock {
        let version = layout.contentVersion
        let runs: [TextRun]
        if let cached = cachedRuns, cached.version == version {
            runs = cached.runs
        } else {
            runs = mapper.runs(from: layout.attributedString)
            cachedRuns = (version, runs)
        }
        return ParagraphBlock(id: id, style: style, paragraph: paragraphAttributes, list: listMembership, runs: runs)
    }
}

@available(macOS 12, *)
extension BlockBox: CanvasBlock {
    var nodeStart: Int { get { globalStart } set { globalStart = newValue } }
    var nodeSize: Int { length + 2 }
    var textLayout: BlockLayout { layout }
    func currentBlock() -> Block { .paragraph(currentParagraph()) }
    func closestPosition(toCanvasPoint point: CGPoint) -> Int {
        textStart + layout.closestOffset(toPoint: CGPoint(x: point.x - textOrigin.x, y: point.y - textOrigin.y))
    }
    func leafRegions() -> [LeafTextRegion] {
        [LeafTextRegion(layout: layout, globalStart: globalStart, length: length,
                        ref: .paragraph(id), canvasOrigin: textOrigin)]
    }
}
