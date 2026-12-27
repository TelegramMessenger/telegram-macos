import LoomCore; import Foundation
import TelegramCore
import Postbox
import LoomUI; import PlatformServices; import FoundationUtils
import Colors

public struct InstantPageV2Layout {
    public let contentSize: CGSize
    public let items: [InstantPageV2LaidOutItem]
    public let detailsIndices: [Int]
    let draftGroupItems: [(group: TypingDraftBlockGroup, items: Range<Int>)]

    public init(contentSize: CGSize, items: [InstantPageV2LaidOutItem], detailsIndices: [Int]) {
        self.init(contentSize: contentSize, items: items, detailsIndices: detailsIndices, draftGroupItems: [])
    }

    fileprivate init(contentSize: CGSize, items: [InstantPageV2LaidOutItem], detailsIndices: [Int], draftGroupItems: [(TypingDraftBlockGroup, Range<Int>)]) {
        self.contentSize = contentSize
        self.items = items
        self.detailsIndices = detailsIndices
        self.draftGroupItems = draftGroupItems
    }

    public var codeHighlights: [InstantPageCodeHighlight<LoomShapedLine>] {
        var result: [InstantPageCodeHighlight<LoomShapedLine>] = []
        self.visitItems { item in
            if case let .codeBlock(block) = item, let highlight = block.textItem.codeHighlight {
                result.append(highlight)
            }
        }
        return result
    }

    public func allMedias() -> [InstantPageMedia] {
        var result: [InstantPageMedia] = []
        self.visitItems { item in
            switch item {
            case let .mediaImage(item): result.append(item.media)
            case let .mediaVideo(item): result.append(item.media)
            case let .mediaMap(item): result.append(item.media)
            case let .mediaPlaceholder(item): result.append(contentsOf: item.slideshowMedias)
            default: break
            }
        }
        return result
    }

    private func visitItems(_ visit: (InstantPageV2LaidOutItem) -> Void) {
        for item in items {
            visit(item)
            switch item {
            case let .details(details):
                details.innerLayout?.visitItems(visit)
            case let .table(table):
                table.titleSubLayout?.visitItems(visit)
                for cell in table.cells {
                    cell.subLayout?.visitItems(visit)
                }
            default:
                break
            }
        }
    }
}

public enum InstantPageV2LaidOutItem {
    case text(InstantPageV2TextItem)
    case codeBlock(InstantPageV2CodeBlockItem)
    case divider(InstantPageV2DividerItem)
    case listMarker(InstantPageV2ListMarkerItem)
    case blockQuoteBar(InstantPageV2BarItem)
    case blockQuoteDecoration(InstantPageV2BlockQuoteDecorationItem)
    case shape(InstantPageV2ShapeItem)
    case pullQuoteMark(InstantPageV2PullQuoteMarkItem)
    case mediaPlaceholder(InstantPageV2MediaPlaceholderItem)
    case details(InstantPageV2DetailsItem)
    case table(InstantPageV2TableItem)
    case anchor(InstantPageV2AnchorItem)
    case mediaImage(InstantPageV2MediaImageItem)
    case mediaVideo(InstantPageV2MediaVideoItem)
    case mediaMap(InstantPageV2MediaMapItem)
    case formula(InstantPageV2FormulaItem)
    case buttonRow(InstantPageV2ButtonRowItem)
    case unsupported(InstantPageV2UnsupportedItem)

    fileprivate var text: InstantPageV2TextItem? {
        guard case let .text(item) = self else { return nil }
        return item
    }

    public var frame: CGRect {
        switch self {
        case let .text(item):                   return item.frame
        case let .codeBlock(item):              return item.frame
        case let .divider(item):                return item.frame
        case let .listMarker(item):             return item.frame
        case let .blockQuoteBar(item):          return item.frame
        case let .blockQuoteDecoration(item):   return item.frame
        case let .shape(item):                  return item.frame
        case let .pullQuoteMark(item):          return item.frame
        case let .mediaPlaceholder(item):       return item.frame
        case let .details(item):                return item.frame
        case let .table(item):                  return item.frame
        case let .anchor(item):                 return item.frame
        case let .mediaImage(item):             return item.frame
        case let .mediaVideo(item):             return item.frame
        case let .mediaMap(item):               return item.frame
        case let .formula(item):                return item.frame
        case let .buttonRow(item):              return item.frame
        case let .unsupported(item):            return item.frame
        }
    }

    public func offsetBy(_ delta: CGPoint) -> InstantPageV2LaidOutItem {
        switch self {
        case var .text(item):                   item.frame = item.frame.offsetBy(dx: delta.x, dy: delta.y); return .text(item)
        case var .codeBlock(item):              item.frame = item.frame.offsetBy(dx: delta.x, dy: delta.y); return .codeBlock(item)
        case var .divider(item):                item.frame = item.frame.offsetBy(dx: delta.x, dy: delta.y); return .divider(item)
        case var .listMarker(item):             item.frame = item.frame.offsetBy(dx: delta.x, dy: delta.y); return .listMarker(item)
        case var .blockQuoteBar(item):          item.frame = item.frame.offsetBy(dx: delta.x, dy: delta.y); return .blockQuoteBar(item)
        case var .blockQuoteDecoration(item):   item.frame = item.frame.offsetBy(dx: delta.x, dy: delta.y); return .blockQuoteDecoration(item)
        case var .shape(item):                  item.frame = item.frame.offsetBy(dx: delta.x, dy: delta.y); return .shape(item)
        case var .pullQuoteMark(item):          item.frame = item.frame.offsetBy(dx: delta.x, dy: delta.y); return .pullQuoteMark(item)
        case var .mediaPlaceholder(item):       item.frame = item.frame.offsetBy(dx: delta.x, dy: delta.y); return .mediaPlaceholder(item)
        case var .details(item):                item.frame = item.frame.offsetBy(dx: delta.x, dy: delta.y); return .details(item)
        case var .table(item):                  item.frame = item.frame.offsetBy(dx: delta.x, dy: delta.y); return .table(item)
        case var .anchor(item):                 item.frame = item.frame.offsetBy(dx: delta.x, dy: delta.y); return .anchor(item)
        case var .mediaImage(item):             item.frame = item.frame.offsetBy(dx: delta.x, dy: delta.y); return .mediaImage(item)
        case var .mediaVideo(item):             item.frame = item.frame.offsetBy(dx: delta.x, dy: delta.y); return .mediaVideo(item)
        case var .mediaMap(item):               item.frame = item.frame.offsetBy(dx: delta.x, dy: delta.y); return .mediaMap(item)
        case var .formula(item):                item.frame = item.frame.offsetBy(dx: delta.x, dy: delta.y); return .formula(item)
        case var .buttonRow(item):              item.frame = item.frame.offsetBy(dx: delta.x, dy: delta.y); return .buttonRow(item)
        case var .unsupported(item):            item.frame = item.frame.offsetBy(dx: delta.x, dy: delta.y); return .unsupported(item)
        }
    }
}

public struct InstantPageV2UnsupportedItem {
    public var frame: CGRect
    public let layout: any InstantPageV2UnsupportedBandLayout
}

public struct InstantPageV2BlockQuoteDecorationItem {
    public var frame: CGRect
    public let color: PlatformColor
    public let backgroundCornerRadius: CGFloat
    public let barWidth: CGFloat
    public let drawsIcon: Bool
    public var rtl: Bool = false
    public var disclosure: InstantPageV2QuoteDisclosure?
}

public struct InstantPageV2QuoteDisclosure {
    public let index: Int
    public let isExpanded: Bool
}

public struct InstantPageV2TextItem {
    public var frame: CGRect
    public let textItem: InstantPageTextItem
    public var isThinking: Bool = false

    fileprivate var fittedMaxX: CGFloat {
        if textItem.lines.isEmpty { return frame.maxX }
        return textItem.lines.reduce(CGFloat(0)) { max($0, frame.minX + textItem.visualLineFrame($1).maxX) }
    }
}

public struct InstantPageV2CodeBlockItem {
    public var frame: CGRect
    public let backgroundColor: PlatformColor
    public let cornerRadius: CGFloat
    public let textItem: InstantPageTextItem
    public let inset: PlatformEdgeInsets
    public let headerText: String?
    public let headerHeight: CGFloat
    public let headerColor: PlatformColor
}

public struct InstantPageV2DividerItem {
    public var frame: CGRect
    public let color: PlatformColor
}

public enum InstantPageV2ListMarkerKind {
    case bullet
    case number(String)
    case checklist(checked: Bool, colors: InstantPageV2CheckboxColors)
}

public struct InstantPageV2CheckboxColors {
    public let background: PlatformColor
    public let foreground: PlatformColor
    public let border: PlatformColor
}

public struct InstantPageV2ListMarkerItem {
    public var frame: CGRect
    public let kind: InstantPageV2ListMarkerKind
    public let color: PlatformColor
}

public struct InstantPageV2BarItem {
    public var frame: CGRect
    public let color: PlatformColor
    public let cornerRadius: CGFloat
}

public enum InstantPageV2ShapeKind {
    case roundedRect(cornerRadius: CGFloat)
    case line(thickness: CGFloat)
}

public struct InstantPageV2ShapeItem {
    public var frame: CGRect
    public let kind: InstantPageV2ShapeKind
    public let color: PlatformColor
}

public enum InstantPageV2PullQuoteMarkKind {
    case open
    case close
}

public struct InstantPageV2PullQuoteMarkItem {
    public var frame: CGRect
    public let color: PlatformColor
    public let kind: InstantPageV2PullQuoteMarkKind
}

public struct InstantPageV2MediaPlaceholderItem {
    public var frame: CGRect
    public let cornerRadius: CGFloat
    public var slideshowMedias: [InstantPageMedia] = []
}

public struct InstantPageV2MediaImageItem {
    public var frame: CGRect
    public let cornerRadius: CGFloat
    public let media: InstantPageMedia
    public var spoiler: Bool = false
}

public struct InstantPageV2MediaVideoItem {
    public var frame: CGRect
    public let cornerRadius: CGFloat
    public let media: InstantPageMedia
    public let isFile: Bool
    public var spoiler: Bool = false
}

public struct InstantPageV2MediaMapItem {
    public var frame: CGRect
    public let cornerRadius: CGFloat
    public let media: InstantPageMedia
}

public struct InstantPageV2DetailsItem {
    public var frame: CGRect
    public let index: Int
    public let sideInset: CGFloat
    public let titleTextItem: InstantPageTextItem
    public let titleFrame: CGRect
    public let isExpanded: Bool
    public let innerLayout: InstantPageV2Layout?
    public let rtl: Bool
}

public struct InstantPageV2TableCell {
    public let frame: CGRect
    public let backgroundColor: PlatformColor?
    public let subLayout: InstantPageV2Layout?
}

public struct InstantPageV2TableItem {
    public var frame: CGRect
    public let titleSubLayout: InstantPageV2Layout?
    public let titleFrame: CGRect?
    public let contentSize: CGSize
    public let cells: [InstantPageV2TableCell]
    public let horizontalLines: [CGRect]
    public let verticalLines: [CGRect]
    public let outerFrame: CGRect
    public let outerCornerRadius: CGFloat
    public let bordered: Bool
    public let borderColor: PlatformColor

    public var isHorizontallyScrollable: Bool {
        return self.contentSize.width - self.frame.width > System.pixel
    }
}

public struct InstantPageV2AnchorItem {
    public var frame: CGRect
    public let name: String
}

public struct InstantPageV2FormulaItem {
    public var frame: CGRect
    public let attachment: InstantPageMathAttachment
    public let isScrollable: Bool
    public let imageFrame: CGRect
    public let scrollContentSize: CGSize
}

public struct InstantPageV2ButtonRowItem {
    public var frame: CGRect
    public let buttons: [(attachment: InstantPageInlineButtonAttachment, frame: CGRect)]
}

public extension TelegramMediaWebpage {
    convenience init(page: InstantPage, image: TelegramMediaImage? = nil) {
        self.init(webpageId: MediaId(namespace: 0, id: 0), content: .Loaded(TelegramMediaWebpageLoadedContent(
            url: "", displayUrl: "", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil,
            author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: image, file: nil, story: nil, attributes: [], instantPage: page)))
    }
}

public func layoutInstantPageV2(
    webpage: TelegramMediaWebpage,
    instantPage: InstantPage,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    theme: InstantPageTheme,
    toggledDetails: Set<Int> = [],
    fitToWidth: Bool = true,
    computeRevealCharacterRects: Bool = false,
    codeSyntaxThemeKeys: [String: PlatformColor] = [:],
    codeTextColor: PlatformColor? = nil,
    collageMosaic: (([Media], CGFloat) -> [CGRect])? = nil,
    mediaBleed: CGFloat = 0,
    unsupportedStyle: (any InstantPageV2UnsupportedBandStyle)? = nil,
    buttonsEnabled: Bool = true,
    draftBlockGroups: [TypingDraftBlockGroup] = []
) -> InstantPageV2Layout {
    let tooDeep = (0 ... instantPageV2MaximumDepth).reduce(instantPage.blocks) { blocks, _ in blocks.flatMap(\.children) }
    guard case let .Loaded(loadedContent) = webpage.content, tooDeep.isEmpty else {
        return InstantPageV2Layout(contentSize: .zero, items: [], detailsIndices: [])
    }

    var media = instantPage.media.mapValues { $0._asMedia() }
    if let image = loadedContent.image, let id = image.id {
        media[id] = image
    }
    if let file = loadedContent.file, let id = file.id {
        media[id] = file
    }

    var context = LayoutContextV2(
        theme: theme,
        webpage: webpage,
        media: media,
        rtl: instantPage.rtl,
        fitToWidth: fitToWidth,
        mediaIndexCounter: 0,
        detailsIndexCounter: 0,
        toggledDetails: toggledDetails,
        computeRevealCharacterRects: computeRevealCharacterRects,
        codeSyntaxThemeKeys: codeSyntaxThemeKeys,
        codeTextColor: codeTextColor,
        collageMosaic: collageMosaic,
        mediaBleed: mediaBleed,
        unsupportedStyle: unsupportedStyle,
        buttonsEnabled: buttonsEnabled
    )

    let layout = layoutBlockSequenceV2(
        instantPage.blocks,
        boundingWidth: boundingWidth,
        horizontalInset: horizontalInset,
        context: &context,
        draftBlockGroups: draftBlockGroups
    )
    return layout
}

public func lastTextLineFrameV2IfLastItemIsText(in layout: InstantPageV2Layout) -> CGRect? {
    guard let bottom = layout.items.max(by: { $0.frame.maxY < $1.frame.maxY }) else {
        return nil
    }
    if case let .text(text) = bottom, let last = text.textItem.lines.last {
        return text.textItem.visualLineFrame(last).offsetBy(dx: text.frame.minX, dy: text.frame.minY)
    }
    return nil
}


private struct LayoutContextV2 {
    let theme: InstantPageTheme
    let webpage: TelegramMediaWebpage
    let media: [MediaId: Media]
    var rtl: Bool
    let fitToWidth: Bool

    var mediaIndexCounter: Int
    var detailsIndexCounter: Int

    let toggledDetails: Set<Int>
    let computeRevealCharacterRects: Bool

    let codeSyntaxThemeKeys: [String: PlatformColor]
    let codeTextColor: PlatformColor?
    let collageMosaic: (([Media], CGFloat) -> [CGRect])?
    var mediaBleed: CGFloat
    let unsupportedStyle: (any InstantPageV2UnsupportedBandStyle)?
    var buttonsEnabled: Bool

    mutating func appendMedia(_ value: Media, caption: InstantPageCaption, url: InstantPageUrlItem? = nil) -> InstantPageMedia {
        let index = mediaIndexCounter
        mediaIndexCounter += 1
        return InstantPageMedia(index: index, media: value, webpage: webpage, url: url, caption: caption.text, credit: caption.credit)
    }

    func layoutText(
        _ string: InstantPageText,
        boundingWidth: CGFloat,
        alignment: LoomTextAlignment = .natural,
        offset: CGPoint,
        maxNumberOfLines: Int = 0,
        lineMetrics: InstantPageTextLineMetrics?
    ) -> (InstantPageTextItem?, [CGFloat], CGSize) {
        return layoutTextItemWithString(
            string, boundingWidth: boundingWidth, alignment: alignment, offset: offset,
            fitToWidth: fitToWidth, maxNumberOfLines: maxNumberOfLines,
            computeRevealCharacterRects: computeRevealCharacterRects, trueLineBox: true, lineMetrics: lineMetrics
        )
    }

    func textStyleStack(attributes: InstantPageTextAttributes) -> InstantPageTextStyleStack {
        let stack = InstantPageTextStyleStack(buttonsEnabled: buttonsEnabled, media: media)
        setupStyleStackV2(stack, theme: theme, attributes: attributes)
        return stack
    }

    func textStyleStack(category: InstantPageTextCategoryType) -> InstantPageTextStyleStack {
        return textStyleStack(attributes: theme.textCategories.attributes(type: category, link: false))
    }
}


private struct InstantPageV2BlockSpacing {
    var padding: CGFloat = 4.0
    var flushAbove = false
    var flushBelow = false
    var isRawMedia = false
    var hasCredit = false
    var padsTrailingCredit = false
}

private func instantPageV2BlockSpacing(_ block: InstantPageBlock) -> InstantPageV2BlockSpacing {
    func media(_ caption: InstantPageCaption, raw: Bool, padsTrailingCredit: Bool = true) -> InstantPageV2BlockSpacing {
        let hasCredit = caption.credit != .empty && caption.credit != .plain("")
        return .init(flushAbove: true, flushBelow: !hasCredit, isRawMedia: raw && !hasCredit,
                     hasCredit: hasCredit, padsTrailingCredit: padsTrailingCredit && hasCredit)
    }

    switch block {
    case .anchor:
        return .init(padding: 0.0, flushAbove: true, flushBelow: true)
    case .cover, .channelBanner:
        return .init(flushAbove: true)
    case .relatedArticles:
        return .init(flushBelow: true)
    case .heading:
        return .init(padding: 8.0)
    case let .image(_, caption, _, _, _), let .video(_, caption, _, _, _),
         let .slideshow(_, caption), let .collage(_, caption):
        return media(caption, raw: true)
    case let .map(_, _, _, _, caption):
        return media(caption, raw: true, padsTrailingCredit: false)
    case let .document(_, caption), let .audio(_, caption):
        return media(caption, raw: false)
    default:
        return .init()
    }
}

func instantPageV2Spacing(upper: InstantPageBlock?, lower: InstantPageBlock?) -> CGFloat {
    switch (upper, lower) {
    case let (upper?, lower?):
        if case .unsupported = upper { return 4.0 }
        if case .unsupported = lower { return 4.0 }
        let above = instantPageV2BlockSpacing(upper)
        let below = instantPageV2BlockSpacing(lower)
        if above.isRawMedia && below.isRawMedia { return 1.0 }
        let abovePadding = above.padding + (above.hasCredit ? 2.0 : 0.0)
        let padding = abovePadding + below.padding
        switch (upper, lower) {
        case (.heading, .heading):
            return abovePadding
        case (.buttonRow, .buttonRow), (.list, .list), (.list, .paragraph), (.paragraph, .list),
             (.heading, .paragraph), (.heading, .thinking), (.heading, .list), (.details, .details):
            return padding
        case (.paragraph, .paragraph):
            return 1.0
        case (.paragraph, _) where below.isRawMedia:
            return max(1.0, padding + 1.0)
        case (_, .paragraph) where above.isRawMedia,
             (_, .thinking) where above.isRawMedia,
             (_, .list) where above.isRawMedia:
            return max(1.0, padding + 1.0)
        case (.details, _):
            return abovePadding + 4.0 + below.padding
        default:
            return abovePadding + 8.0 + below.padding
        }
    case let (nil, block?), let (block?, nil):
        let spacing = instantPageV2BlockSpacing(block)
        let leading = upper == nil
        switch block {
        case .paragraph, .thinking: return spacing.padding + 2.0
        default: break
        }
        if !leading, spacing.padsTrailingCredit { return spacing.padding + 2.0 }
        let flush = leading ? spacing.flushAbove : spacing.flushBelow
        return flush ? 0.0 : spacing.padding
    case (nil, nil):
        return 0.0
    }
}

private func effectiveBlockV2(_ block: InstantPageBlock, items: [InstantPageV2LaidOutItem]) -> InstantPageBlock {
    for case .unsupported in items { return .unsupported }
    return block
}

private func layoutBlockSequenceV2(
    _ blocks: [InstantPageBlock],
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    context: inout LayoutContextV2,
    draftBlockGroups: [TypingDraftBlockGroup] = []
) -> InstantPageV2Layout {
    var items: [InstantPageV2LaidOutItem] = []
    var detailsIndices: [Int] = []
    var pullQuoteRanges: [(range: Range<Int>, pillWidth: CGFloat)] = []
    var directCodeBlockIndices: [Int] = []
    var directDividerIndices: [Int] = []
    var contentHeight: CGFloat = 0.0
    var previousBlock: InstantPageBlock?

    var blockItemOffsets = [0]
    for block in blocks {
        let localItems = layoutBlockV2(
            block,
            boundingWidth: boundingWidth,
            horizontalInset: horizontalInset,
            isCover: false,
            previousItems: items,
            context: &context
        )
        var effectiveBlock = effectiveBlockV2(block, items: localItems)
        if case let .image(id, _, _, _, _) = effectiveBlock, context.media[id] is InstantPageStoredFormula {
            effectiveBlock = .formula(latex: "")
        }
        let blockSpacing = instantPageV2Spacing(upper: previousBlock, lower: effectiveBlock)

        let dy = contentHeight + blockSpacing
        var blockMaxY: CGFloat = 0.0
        let blockStartIndex = items.count
        for var item in localItems {
            item = item.offsetBy(CGPoint(x: 0.0, y: dy))
            if case let .details(d) = item {
                detailsIndices.append(d.index)
            } else if case let .blockQuoteDecoration(quote) = item, let disclosure = quote.disclosure {
                detailsIndices.append(disclosure.index)
            }
            let f = item.frame
            if f.maxY > blockMaxY {
                blockMaxY = f.maxY
            }
            items.append(item)
        }
        if !draftBlockGroups.isEmpty {
            blockItemOffsets.append(items.count)
        }
        if context.fitToWidth, case .preformatted = block {
            for i in blockStartIndex ..< items.count {
                if case .codeBlock = items[i] {
                    directCodeBlockIndices.append(i)
                }
            }
        }
        if context.fitToWidth, case .divider = block {
            directDividerIndices.append(contentsOf: blockStartIndex ..< items.count)
        }
        if context.fitToWidth, case .pullQuote = block {
            let pillWidth = localItems.reduce(CGFloat(0)) { acc, item in
                if case let .shape(s) = item { return max(acc, s.frame.width) }
                return acc
            }
            if pillWidth > 0 {
                pullQuoteRanges.append((blockStartIndex ..< items.count, pillWidth))
            }
        }

        if blockMaxY > contentHeight {
            contentHeight = blockMaxY
            previousBlock = effectiveBlock
        }
    }

    contentHeight += instantPageV2Spacing(upper: previousBlock, lower: nil)

    var contentSize = CGSize(width: boundingWidth, height: contentHeight)
    if context.fitToWidth {
        let directCodeBlockIndexSet = Set(directCodeBlockIndices)
        var maxX: CGFloat = 0.0
        for (i, item) in items.enumerated() {
            var itemMaxX = item.frame.maxX
            if let text = item.text {
                itemMaxX = text.fittedMaxX
            } else if directCodeBlockIndexSet.contains(i), case let .codeBlock(block) = item, !block.textItem.lines.isEmpty {
                let widest = block.textItem.lines.reduce(CGFloat(0)) { max($0, $1.frame.width) }
                itemMaxX = block.frame.minX + block.inset.left + widest + block.inset.right
            }
            maxX = max(maxX, ceil(itemMaxX) + horizontalInset)
        }
        contentSize.width = min(boundingWidth, maxX)
        for (range, pillWidth) in pullQuoteRanges {
            let dx = (contentSize.width - pillWidth) / 2.0 - horizontalInset
            if dx > 0.5 {
                for i in range {
                    items[i] = items[i].offsetBy(CGPoint(x: dx, y: 0.0))
                }
            }
        }
        for i in directDividerIndices {
            if case var .divider(divider) = items[i] {
                let availableWidth = contentSize.width - horizontalInset * 2.0
                divider.frame.origin.x = horizontalInset + floor(max(0.0, availableWidth - divider.frame.width) / 2.0)
                items[i] = .divider(divider)
            }
        }
        for i in directCodeBlockIndices {
            if case var .codeBlock(block) = items[i] {
                let availableWidth = max(0.0, contentSize.width - horizontalInset - block.frame.minX)
                block.frame.size.width = availableWidth
                items[i] = .codeBlock(block)
            }
        }
    }

    centerBlockFormulas(in: &items, contentWidth: contentSize.width, horizontalInset: horizontalInset)

    let draftGroupItems = draftBlockGroups.compactMap { group -> (TypingDraftBlockGroup, Range<Int>)? in
        guard group.blockRange.lowerBound >= 0, group.blockRange.upperBound < blockItemOffsets.count else {
            return nil
        }
        let items = blockItemOffsets[group.blockRange.lowerBound] ..< blockItemOffsets[group.blockRange.upperBound]
        return items.isEmpty ? nil : (group, items)
    }
    return InstantPageV2Layout(contentSize: contentSize, items: items, detailsIndices: detailsIndices, draftGroupItems: draftGroupItems)
}

private func centerBlockFormulas(in items: inout [InstantPageV2LaidOutItem], contentWidth: CGFloat, horizontalInset: CGFloat) {
    for i in items.indices {
        guard case var .formula(item) = items[i], !item.isScrollable else {
            continue
        }
        let availableWidth = contentWidth - horizontalInset * 2.0
        item.frame.origin.x = horizontalInset + max(0.0, (availableWidth - item.frame.width) / 2.0)
        items[i] = .formula(item)
    }
}

private func layoutBlockV2(
    _ block: InstantPageBlock,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    isCover: Bool,
    previousItems: [InstantPageV2LaidOutItem],
    context: inout LayoutContextV2
) -> [InstantPageV2LaidOutItem] {
    func textItems(_ text: RichText, _ category: InstantPageTextCategoryType) -> [InstantPageV2LaidOutItem] {
        return layoutStyledTextV2(
            text, styleStack: context.textStyleStack(category: category),
            boundingWidth: boundingWidth, horizontalInset: horizontalInset, context: context
        )
    }

    func placeholder(height: CGFloat, radius: CGFloat, caption: InstantPageCaption? = nil) -> [InstantPageV2LaidOutItem] {
        return layoutMediaPlaceholderV2(height: height, radius: radius, caption: caption,
            boundingWidth: boundingWidth, horizontalInset: horizontalInset, context: &context)
    }

    switch block {
    case let .cover(inner):
        return layoutBlockV2(inner, boundingWidth: boundingWidth, horizontalInset: horizontalInset,
                             isCover: true, previousItems: previousItems, context: &context)
    case let .title(text), let .header(text): return textItems(text, .header)
    case let .subtitle(text), let .subheader(text): return textItems(text, .subheader)
    case let .kicker(text): return textItems(text, .kicker)
    case let .footer(text): return textItems(text, .caption)
    case let .paragraph(text): return textItems(text, .paragraph)
    case let .heading(text, level):
        let attributes = context.theme.headingTextAttributes(level: level, link: false)
        return layoutStyledTextV2(text, styleStack: context.textStyleStack(attributes: attributes),
                                  boundingWidth: boundingWidth, horizontalInset: horizontalInset, context: context)
    case let .thinking(text):
        return layoutStyledTextV2(text, styleStack: context.textStyleStack(category: .paragraph),
                                  boundingWidth: boundingWidth, horizontalInset: horizontalInset, context: context, isThinking: true)
    case let .authorDate(author, date):
        return layoutAuthorDateV2(author: author, date: date, boundingWidth: boundingWidth,
                                  horizontalInset: horizontalInset, previousItems: previousItems,
                                  context: &context)
    case .divider:
        return layoutDividerV2(boundingWidth: boundingWidth, context: context)
    case let .anchor(name):
        return [.anchor(InstantPageV2AnchorItem(frame: CGRect(x: 0.0, y: 0.0, width: 0.0, height: 0.0), name: name))]

    case let .list(items, ordered):
        return layoutListV2(items, ordered: ordered, boundingWidth: boundingWidth,
                            horizontalInset: horizontalInset, context: &context)

    case let .preformatted(text, language):
        return layoutCodeBlockV2(text, language: language, boundingWidth: boundingWidth,
                                 horizontalInset: horizontalInset, context: &context)

    case let .blockQuote(blocks, caption, collapsed):
        if collapsed == true {
            return layoutCollapsibleBlockQuoteV2(blocks: blocks, caption: caption,
                                                 boundingWidth: boundingWidth, horizontalInset: horizontalInset,
                                                 context: &context)
        }
        return layoutBlockQuoteV2(BlockQuoteBody(blocks), caption: caption,
                                        boundingWidth: boundingWidth, horizontalInset: horizontalInset,
                                        context: &context)
    case let .pullQuote(text, caption):
        return layoutPullQuoteV2(text: text, caption: caption,
                                 boundingWidth: boundingWidth, horizontalInset: horizontalInset,
                                 context: &context)

    case let .table(title, rows, bordered, striped, compact):
        return layoutTableV2(title: title, rows: rows, bordered: bordered, striped: striped, compact: compact,
                             boundingWidth: boundingWidth, horizontalInset: horizontalInset,
                             context: &context)

    case let .details(title, blocks, expanded):
        return layoutDetailsV2(title: title, blocks: blocks, defaultExpanded: expanded,
                               boundingWidth: boundingWidth, horizontalInset: horizontalInset,
                               context: &context)

    case let .formula(latex):
        return layoutFormulaV2(latex: latex, boundingWidth: boundingWidth,
                               horizontalInset: horizontalInset, context: context)

    case let .buttonRow(alignment, buttons):
        return layoutButtonRowV2(buttons, alignment: alignment, boundingWidth: boundingWidth,
                                 horizontalInset: horizontalInset, context: &context)

    case let .image(id, _, _, _, _):
        if let formula = context.media[id] as? InstantPageStoredFormula {
            return layoutFormulaV2(latex: formula.latex, boundingWidth: boundingWidth, horizontalInset: horizontalInset,
                                   context: context, raster: formula)
        }
        fallthrough
    case .video:
        guard let visual = VisualMediaBlock(block, media: context.media), let size = visual.dimensions else {
            guard let caption = VisualMediaBlock.caption(for: block), context.unsupportedStyle != nil else { return [] }
            return layoutUnsupportedMediaV2(caption: caption, boundingWidth: boundingWidth, horizontalInset: horizontalInset, context: &context)
        }
        let media = context.appendMedia(visual.value, caption: visual.caption, url: visual.url)
        return layoutTypedMediaWithCaptionV2(
            produceItem: { visual.item(frame: $0, cornerRadius: $1, media: media) },
            naturalSize: size, caption: visual.caption, isCover: isCover, cornerRadius: 8.0,
            boundingWidth: boundingWidth, horizontalInset: horizontalInset, bleed: true, capHeight: true, context: &context
        )

    case let .map(latitude, longitude, _, _, caption):
        let naturalSize = CGSize(width: 4000.0, height: 1500.0)
        let map = TelegramMediaMap(
            latitude: latitude, longitude: longitude, heading: nil,
            accuracyRadius: nil, venue: nil,
            liveBroadcastingTimeout: nil, liveProximityNotificationRadius: nil
        )
        let media = context.appendMedia(map, caption: caption)
        return layoutTypedMediaWithCaptionV2(
            produceItem: { .mediaMap(InstantPageV2MediaMapItem(frame: $0, cornerRadius: $1, media: media)) },
            naturalSize: naturalSize, caption: caption, isCover: false, cornerRadius: 8.0,
            boundingWidth: boundingWidth, horizontalInset: horizontalInset, bleed: true, context: &context)

    case let .audio(id, caption), let .document(id, caption):
        if let file = context.media[id] as? TelegramMediaFile {
            let isFile: Bool
            if case .document = block { isFile = true } else { isFile = false }
            let media = context.appendMedia(file, caption: caption)
            return layoutTypedMediaWithCaptionV2(
                produceItem: { .mediaVideo(InstantPageV2MediaVideoItem(frame: $0, cornerRadius: $1, media: media, isFile: isFile)) },
                naturalSize: CGSize(width: boundingWidth - horizontalInset * 2.0, height: isFile ? 48.0 : 40.0),
                caption: caption, isCover: false, cornerRadius: 0.0,
                boundingWidth: boundingWidth, horizontalInset: horizontalInset, context: &context)
        }
        return placeholder(height: 56.0, radius: 8.0, caption: caption)
    case let .webEmbed(_, _, dimensions, caption, _, _, _):
        return placeholder(height: CGFloat(dimensions?.height ?? 240), radius: 0.0, caption: caption)
    case let .postEmbed(_, _, _, _, _, _, caption):
        return placeholder(height: 140.0, radius: 8.0, caption: caption)
    case let .collage(blocks, caption):
        return layoutCollageV2(blocks, caption: caption, boundingWidth: boundingWidth,
            horizontalInset: horizontalInset, context: &context)

    case let .slideshow(blocks, caption):
        return layoutSlideshowV2(blocks, caption: caption, boundingWidth: boundingWidth,
            horizontalInset: horizontalInset, context: &context)

    case let .channelBanner(channel):
        guard context.unsupportedStyle != nil || channel != nil else { return [] }
        return placeholder(height: 60.0, radius: 0.0)
    case let .relatedArticles(_, articles):
        let height = min(max(CGFloat(articles.count) * 80.0, 80.0), 320.0)
        return placeholder(height: height, radius: 0.0)
    case .unsupported:
        return layoutUnsupportedV2(boundingWidth: boundingWidth, context: context)
    }
}

private func layoutStyledTextV2(
    _ text: RichText,
    styleStack: InstantPageTextStyleStack,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    context: LayoutContextV2,
    isInsideTableCell: Bool = false,
    isThinking: Bool = false
) -> [InstantPageV2LaidOutItem] {
    let lineMetrics = InstantPageTextLineMetrics(styleStack: styleStack)
    if isThinking {
        styleStack.push(.textColor(context.theme.panelSecondaryColor))
    }
    let width = boundingWidth - horizontalInset * 2.0
    let spans = instantPageText(text, styleStack: styleStack, inlineButtonMaxWidth: width, isInsideTableCell: isInsideTableCell)
    let (textItem, _, _) = context.layoutText(
        spans, boundingWidth: width, offset: CGPoint(x: horizontalInset, y: 0.0), lineMetrics: lineMetrics
    )
    guard let textItem else { return [] }
    return [.text(InstantPageV2TextItem(frame: textItem.frame, textItem: textItem, isThinking: isThinking))]
}

private let instantPageBlockButtonHeightV2: CGFloat = 32.0
private let instantPageBlockButtonSpacingV2: CGFloat = 6.0
private let instantPageBlockButtonsPerRowV2 = 8

private let instantPageBlockButtonMinimumHorizontalPaddingV2: CGFloat = 6.0

private func instantPageBlockButtonMeasureV2(
    button: InstantPageButton,
    labelString: InstantPageText,
    pillWidth: CGFloat,
    buttonsEnabled: Bool
) -> (attachment: InstantPageInlineButtonAttachment, extraSideInset: CGFloat) {
    let iconAllowance = instantPageButtonIconAllowance(button, pillHeight: instantPageBlockButtonHeightV2)
    func measure(padding: CGFloat) -> (attachment: InstantPageInlineButtonAttachment, extraSideInset: CGFloat) {
        let extra = max(0.0, iconAllowance - padding)
        let attachment = instantPageInlineButtonAttachment(
            button: button,
            presentation: .pill,
            labelString: labelString,
            maxWidth: max(0.0, pillWidth - extra * 2.0),
            horizontalPadding: padding,
            isEnabled: buttonsEnabled
        )
        return (attachment, extra)
    }
    let comfortable = button.isLink ? 0.0 : instantPageInlineButtonHorizontalPadding
    let minimum = min(comfortable, instantPageBlockButtonMinimumHorizontalPaddingV2)
    let result = measure(padding: comfortable)
    guard result.attachment.isTruncated, minimum < comfortable else {
        return result
    }
    return measure(padding: minimum)
}

private func instantPageBlockButtonSlackOffsetV2(
    alignment: InstantPageButtonRowAlignment,
    slack: CGFloat,
    rtl: Bool
) -> CGFloat {
    switch alignment {
    case .justify:
        return 0.0
    case .left:
        return rtl ? slack : 0.0
    case .center:
        return slack / 2.0
    case .right:
        return rtl ? 0.0 : slack
    }
}

private func layoutButtonRowV2(
    _ buttons: [InstantPageButton],
    alignment: InstantPageButtonRowAlignment,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    context: inout LayoutContextV2
) -> [InstantPageV2LaidOutItem] {
    let availableWidth = boundingWidth - horizontalInset * 2.0
    guard !buttons.isEmpty, availableWidth > 0.0 else {
        return []
    }

    let labelledButtons: [(button: InstantPageButton, labelString: InstantPageText)] = buttons.map { button in
        let labelStyleStack = context.textStyleStack(category: .paragraph)
        labelStyleStack.push(.fontSize(instantPageBlockButtonFontSize))
        labelStyleStack.push(.semibold)
        return (button, instantPageText(button.text, styleStack: labelStyleStack))
    }

    let layout: (entries: [(attachment: InstantPageInlineButtonAttachment, frame: CGRect)], totalHeight: CGFloat)
    switch alignment {
    case .justify:
        layout = layoutJustifiedButtonRowV2(
            labelledButtons,
            availableWidth: availableWidth,
            horizontalInset: horizontalInset,
            rtl: context.rtl,
            buttonsEnabled: context.buttonsEnabled
        )
    case .left, .center, .right:
        layout = layoutHuggingButtonRowV2(
            labelledButtons,
            alignment: alignment,
            availableWidth: availableWidth,
            horizontalInset: horizontalInset,
            rtl: context.rtl,
            buttonsEnabled: context.buttonsEnabled
        )
    }

    guard !layout.entries.isEmpty else {
        return []
    }
    return [.buttonRow(InstantPageV2ButtonRowItem(
        frame: CGRect(x: 0.0, y: 0.0, width: boundingWidth, height: layout.totalHeight),
        buttons: layout.entries
    ))]
}

private func layoutJustifiedButtonRowV2(
    _ labelledButtons: [(button: InstantPageButton, labelString: InstantPageText)],
    availableWidth: CGFloat,
    horizontalInset: CGFloat,
    rtl: Bool,
    buttonsEnabled: Bool
) -> (entries: [(attachment: InstantPageInlineButtonAttachment, frame: CGRect)], totalHeight: CGFloat) {
    var entries: [(attachment: InstantPageInlineButtonAttachment, frame: CGRect)] = []
    var y: CGFloat = 0.0
    for index in stride(from: 0, to: labelledButtons.count, by: instantPageBlockButtonsPerRowV2) {
        let rowButtons = labelledButtons[index ..< min(index + instantPageBlockButtonsPerRowV2, labelledButtons.count)]
        let gapCount = max(0, rowButtons.count - 1)
        let buttonSpacing = gapCount == 0
            ? 0.0
            : min(instantPageBlockButtonSpacingV2, availableWidth / CGFloat(gapCount))
        let totalSpacing = buttonSpacing * CGFloat(gapCount)
        let buttonWidth = max(0.0, (availableWidth - totalSpacing) / CGFloat(rowButtons.count))
        for (position, entry) in rowButtons.enumerated() {
            let (attachment, _) = instantPageBlockButtonMeasureV2(button: entry.button, labelString: entry.labelString, pillWidth: buttonWidth, buttonsEnabled: buttonsEnabled)
            let column = rtl ? rowButtons.count - 1 - position : position
            let x = horizontalInset + CGFloat(column) * (buttonWidth + buttonSpacing)
            entries.append((attachment, CGRect(x: x, y: y, width: buttonWidth, height: instantPageBlockButtonHeightV2)))
        }
        y += instantPageBlockButtonHeightV2 + instantPageBlockButtonSpacingV2
    }
    return (entries, max(0.0, y - instantPageBlockButtonSpacingV2))
}

private func layoutHuggingButtonRowV2(
    _ labelledButtons: [(button: InstantPageButton, labelString: InstantPageText)],
    alignment: InstantPageButtonRowAlignment,
    availableWidth: CGFloat,
    horizontalInset: CGFloat,
    rtl: Bool,
    buttonsEnabled: Bool
) -> (entries: [(attachment: InstantPageInlineButtonAttachment, frame: CGRect)], totalHeight: CGFloat) {
    let measured: [(attachment: InstantPageInlineButtonAttachment, width: CGFloat)] = labelledButtons.map { entry in
        let (attachment, extraInset) = instantPageBlockButtonMeasureV2(
            button: entry.button, labelString: entry.labelString, pillWidth: availableWidth, buttonsEnabled: buttonsEnabled)
        return (attachment, min(availableWidth, attachment.size.width + extraInset * 2.0))
    }

    var frames = [CGRect](repeating: .zero, count: measured.count)
    var y: CGFloat = 0.0
    var rowStart = 0
    var currentWidth: CGFloat = 0.0
    func place(_ row: Range<Int>) {
        let rowWidth = row.reduce(0.0) { $0 + measured[$1].width }
            + instantPageBlockButtonSpacingV2 * CGFloat(row.count - 1)
        let slack = max(0.0, availableWidth - rowWidth)
        var x = horizontalInset + instantPageBlockButtonSlackOffsetV2(alignment: alignment, slack: slack, rtl: rtl)
        for position in row.indices {
            let index = rtl ? row.upperBound - 1 - (position - row.lowerBound) : position
            let width = measured[index].width
            frames[index] = CGRect(x: x, y: y, width: width, height: instantPageBlockButtonHeightV2)
            x += width + instantPageBlockButtonSpacingV2
        }
        y += instantPageBlockButtonHeightV2 + instantPageBlockButtonSpacingV2
    }
    for index in measured.indices {
        let width = measured[index].width
        let projected = currentWidth + instantPageBlockButtonSpacingV2 + width
        if index == rowStart {
            currentWidth = width
        } else if projected > availableWidth || index - rowStart >= instantPageBlockButtonsPerRowV2 {
            place(rowStart ..< index)
            rowStart = index
            currentWidth = width
        } else {
            currentWidth = projected
        }
    }
    if rowStart < measured.count {
        place(rowStart ..< measured.count)
    }
    let entries = measured.indices.map { index in
        return (attachment: measured[index].attachment, frame: frames[index])
    }
    return (entries, max(0.0, y - instantPageBlockButtonSpacingV2))
}

private func layoutAuthorDateV2(
    author: RichText,
    date: Int32,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    previousItems: [InstantPageV2LaidOutItem],
    context: inout LayoutContextV2
) -> [InstantPageV2LaidOutItem] {
    let styleStack = context.textStyleStack(category: .caption)
    let lineMetrics = InstantPageTextLineMetrics(styleStack: styleStack)

    let stringForDate: (Int32) -> String = { d in
        SystemLanguage.string(from: Date(timeIntervalSince1970: Double(d)), dateStyle: .long)
    }

    var text: RichText?
    if case .empty = author {
        if date != 0 {
            text = .plain(stringForDate(date))
        }
    } else {
        if date != 0 {
            text = .concat([author, .plain(" • " + stringForDate(date))])
        } else {
            text = author
        }
    }

    guard let resolvedText = text else { return [] }

    var previousItemHasRTL = false
    if case let .text(prev) = previousItems.last, prev.textItem.containsRTL {
        previousItemHasRTL = true
    }
    let alignment: LoomTextAlignment = (context.rtl || previousItemHasRTL) ? .trailing : .natural

    let (textItem, _, _) = context.layoutText(
        instantPageText(resolvedText, styleStack: styleStack, inlineButtonMaxWidth: boundingWidth - horizontalInset * 2.0),
        boundingWidth: boundingWidth - horizontalInset * 2.0,
        alignment: alignment,
        offset: CGPoint(x: horizontalInset, y: 0.0),
        lineMetrics: lineMetrics
    )
    guard let textItem else { return [] }
    return [.text(InstantPageV2TextItem(frame: textItem.frame, textItem: textItem))]
}

private func layoutUnsupportedV2(boundingWidth: CGFloat, context: LayoutContextV2) -> [InstantPageV2LaidOutItem] {
    guard let style = context.unsupportedStyle, boundingWidth > 0 else {
        return []
    }
    let layout = style.makeBandLayout(
        title: L.chat.unsupportedBlockTitle,
        subtitle: L.chat.unsupportedBlockInfo,
        action: L.chat.unsupportedUpdate
    )
    layout.measure(width: boundingWidth)
    let frame = CGRect(x: 0.0, y: 0.0, width: layout.size.width, height: layout.size.height)
    return [.unsupported(InstantPageV2UnsupportedItem(frame: frame, layout: layout))]
}

private func layoutUnsupportedMediaV2(
    caption: InstantPageCaption,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    context: inout LayoutContextV2
) -> [InstantPageV2LaidOutItem] {
    let result = layoutUnsupportedV2(boundingWidth: boundingWidth, context: context)
    guard let bandHeight = result.first?.frame.maxY else { return [] }
    let (captionItems, _) = layoutCaptionAndCreditV2(
        caption,
        offset: bandHeight,
        boundingWidth: boundingWidth,
        horizontalInset: horizontalInset,
        context: &context
    )
    return result + captionItems
}

private func layoutDividerV2(
    boundingWidth: CGFloat,
    context: LayoutContextV2
) -> [InstantPageV2LaidOutItem] {
    let lineWidth = floor(boundingWidth / 2.0)
    let frame = CGRect(
        x: floor((boundingWidth - lineWidth) / 2.0),
        y: 0.0,
        width: lineWidth,
        height: System.pixel
    )
    return [.divider(InstantPageV2DividerItem(frame: frame, color: context.theme.separatorColor))]
}


private func applyCodeSyntaxV2(to spans: InstantPageText, language: String?, theme: InstantPageTheme, themeKeys: [String: PlatformColor], baseTextColor: PlatformColor? = nil) -> InstantPageText? {
    guard let language, !language.isEmpty else { return nil }
    let textValue = spans.string
    guard !textValue.isEmpty else { return nil }

    let attributes = theme.textCategories.attributes(type: .paragraph, link: false)
    let baseColor = baseTextColor ?? attributes.color
    let linkColor = theme.linkColor
    let markerColor = theme.markerColor
    let isDark = theme.type == .dark

    var highlightColors = themeKeys
    if highlightColors.isEmpty {
        let colors: [(PlatformColor, [String])] = [
            (baseColor.withAlphaComponent(0.6), ["comment", "block-comment", "prolog", "doctype", "cdata"]),
            (baseColor.withAlphaComponent(0.7), ["punctuation"]),
            (markerColor, ["property", "tag", "char", "class-name", "important"]),
            (baseColor, ["string", "builtin", "attr-value", "regex", "variable"]),
            (linkColor, ["boolean", "number", "constant", "symbol", "deleted", "selector", "attr-name",
                         "inserted", "operator", "entity", "url", "atrule", "keyword", "function"])
        ]
        for (color, keys) in colors {
            for key in keys {
                highlightColors[key] = color
            }
        }
    }

    let fontSize = attributes.font.size
    let syntax = SyntaxterTheme(dark: isDark, textColor: baseColor, textFont: .code(fontSize), italicFont: .italicMonospace(fontSize),
                                mediumFont: .semiboldMonospace(fontSize), themeKeys: highlightColors)
    return CodeSyntax.cachedSyntax(code: textValue, language: language.lowercased(), theme: syntax).flatMap(spans.highlighting)
}

private func layoutCodeBlockV2(
    _ text: RichText,
    language: String?,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    context: inout LayoutContextV2
) -> [InstantPageV2LaidOutItem] {
    let verticalInset: CGFloat = 6.0
    let lineInset: CGFloat = 9.0
    let cornerRadius: CGFloat = 6.0

    let styleStack = context.textStyleStack(category: .paragraph)
    styleStack.push(.fontFixed(true))
    let lineMetrics = InstantPageTextLineMetrics(styleStack: styleStack)

    var spans = instantPageText(text, styleStack: styleStack)
    if let codeTextColor = context.codeTextColor, spans.length > 0 {
        spans.update { $0.face.color = codeTextColor.cgColor }
    }
    let highlighted = applyCodeSyntaxV2(to: spans, language: language, theme: context.theme, themeKeys: context.codeSyntaxThemeKeys, baseTextColor: context.codeTextColor)

    let normalizedLanguage = language?.trimmingCharacters(in: .whitespacesAndNewlines)
    let hasHeader = (normalizedLanguage?.isEmpty == false)
    let headerHeight: CGFloat = hasHeader ? 22.0 : 0.0

    let textBounding = boundingWidth - horizontalInset * 2.0 - lineInset * 2.0
    let (textItem, _, contentSize) = context.layoutText(
        highlighted ?? spans,
        boundingWidth: textBounding,
        offset: .zero,
        lineMetrics: lineMetrics
    )
    guard let textItem else { return [] }
    if let language, !language.isEmpty {
        let theme = context.theme
        let themeKeys = context.codeSyntaxThemeKeys
        let textColor = context.codeTextColor
        let plain = spans
        let ranges = textItem.lines.map(\.range)
        textItem.codeHighlight = InstantPageCodeHighlight(
            key: InstantPageCodeHighlightKey(code: plain.string, language: language),
            complete: highlighted != nil
        ) {
            guard let colored = applyCodeSyntaxV2(to: plain, language: language, theme: theme, themeKeys: themeKeys, baseTextColor: textColor) else { return nil }
            let typesetter = colored.label.typesetter
            return ranges.map { typesetter.line($0) }
        }
    }

    let overheads = instantPageV2TextBoxOverheads(spans)
    let topPad = max(0.0, verticalInset - overheads.top)
    let bottomPad = max(0.0, verticalInset - overheads.bottom)
    textItem.frame = CGRect(
        x: lineInset,
        y: headerHeight + topPad,
        width: textItem.frame.width,
        height: textItem.frame.height
    )

    let blockHeight = headerHeight + topPad + contentSize.height + bottomPad
    let blockFrame = CGRect(x: horizontalInset, y: 0.0,
                            width: boundingWidth - horizontalInset * 2.0,
                            height: blockHeight)
    let accent = context.theme.quoteAccentColor
    let codeBackgroundColor = accent.withAlphaComponent(0.10)
    let codeItem = InstantPageV2CodeBlockItem(
        frame: blockFrame,
        backgroundColor: codeBackgroundColor,
        cornerRadius: cornerRadius,
        textItem: textItem,
        inset: PlatformEdgeInsets(top: topPad, left: lineInset, bottom: bottomPad, right: lineInset),
        headerText: hasHeader ? normalizedLanguage : nil,
        headerHeight: headerHeight,
        headerColor: accent
    )
    return [.codeBlock(codeItem)]
}


private func instantPageV2TextBoxOverheads(_ string: InstantPageText) -> (top: CGFloat, bottom: CGFloat) {
    guard string.length > 0, let font = string.spans.first?.font else {
        return (0.0, 0.0)
    }
    return (max(0.0, font.ascender - font.capHeight), max(0.0, -font.descender))
}

private func layoutPullQuoteV2(
    text: RichText,
    caption: RichText,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    context: inout LayoutContextV2
) -> [InstantPageV2LaidOutItem] {
    let quoteScale: CGFloat = 15.0 / 17.0
    func quoteMetric(_ value: CGFloat) -> CGFloat {
        return floorToScreenPixels(System.backingScale, value * quoteScale)
    }
    let verticalInset = quoteMetric(12.0)
    let hPad = quoteMetric(30.0)
    let captionSpacing = quoteMetric(3.0)
    let availWidth = max(boundingWidth - horizontalInset * 2.0, 1.0)
    let measureWidth = max(availWidth - hPad * 2.0, 1.0)

    let textStack = context.textStyleStack(category: .paragraph)
    textStack.push(.fontSize(15.0))
    textStack.push(.lineSpacingFactor(1.0))
    textStack.push(.italic)
    let textLineMetrics = InstantPageTextLineMetrics(styleStack: textStack)
    let bodySpans = instantPageText(text, styleStack: textStack)

    let captionStack = context.textStyleStack(category: .caption)
    captionStack.push(.textColor(context.theme.quoteAccentColor))
    captionStack.push(.linkColor(context.theme.quoteAccentColor))
    captionStack.push(.fontSize(15.0))
    captionStack.push(.lineSpacingFactor(1.0))
    captionStack.push(.bold)
    captionStack.push(.italic)
    let captionLineMetrics = InstantPageTextLineMetrics(styleStack: captionStack)
    let captionSpans = instantPageText(caption, styleStack: captionStack)

    func widestLine(_ s: InstantPageText, lineMetrics: InstantPageTextLineMetrics?) -> CGFloat {
        guard s.length > 0 else { return 0.0 }
        let (item, _, size) = layoutTextItemWithString(s, boundingWidth: measureWidth, alignment: .center,
                                                         offset: .zero, trueLineBox: true, lineMetrics: lineMetrics)
        return item?.lines.map { $0.frame.width }.max() ?? size.width
    }
    let contentWidth = widestLine(bodySpans, lineMetrics: textLineMetrics)
    let innerWidth = min(max(contentWidth, 1.0), measureWidth)
    let pillWidth = min(innerWidth + hPad * 2.0, availWidth)
    let pillX = horizontalInset
    let textX = pillX + hPad
    let textInnerWidth = max(pillWidth - hPad * 2.0, 1.0)

    var items: [InstantPageV2LaidOutItem] = []
    let bodyOverheads = instantPageV2TextBoxOverheads(bodySpans)
    var contentHeight: CGFloat = max(0.0, verticalInset - bodyOverheads.top)
    var lastBottomOverhead = bodyOverheads.bottom

    let (textItem, _, textSize) = context.layoutText(
        bodySpans, boundingWidth: textInnerWidth, alignment: .center,
        offset: CGPoint(x: textX, y: contentHeight),
        lineMetrics: textLineMetrics)
    if let textItem {
        items.append(.text(InstantPageV2TextItem(frame: textItem.frame, textItem: textItem)))
    }
    contentHeight += textSize.height
    let quoteRegionBottom = contentHeight + max(0.0, verticalInset - bodyOverheads.bottom)

    if captionSpans.length > 0 {
        contentHeight += captionSpacing
        lastBottomOverhead = instantPageV2TextBoxOverheads(captionSpans).bottom
        let (captionItem, _, captionSize) = context.layoutText(
            captionSpans, boundingWidth: textInnerWidth, alignment: .center,
            offset: CGPoint(x: textX, y: contentHeight),
            lineMetrics: captionLineMetrics)
        if let captionItem {
            items.append(.text(InstantPageV2TextItem(frame: captionItem.frame, textItem: captionItem)))
        }
        contentHeight += captionSize.height
    }
    contentHeight += max(0.0, verticalInset - lastBottomOverhead)

    let accent = context.theme.quoteAccentColor
    items.insert(.shape(InstantPageV2ShapeItem(
        frame: CGRect(x: pillX, y: 0.0, width: pillWidth, height: contentHeight),
        kind: .roundedRect(cornerRadius: 6.0),
        color: accent.withAlphaComponent(0.10))), at: 0)
    let markSize = CGSize(width: 12.0, height: 10.0)
    let markInset: CGFloat = 6.0
    items.append(.pullQuoteMark(InstantPageV2PullQuoteMarkItem(
        frame: CGRect(x: pillX + markInset, y: markInset, width: markSize.width, height: markSize.height),
        color: accent, kind: .open)))
    items.append(.pullQuoteMark(InstantPageV2PullQuoteMarkItem(
        frame: CGRect(x: pillX + pillWidth - markInset - markSize.width,
                      y: quoteRegionBottom - markInset - markSize.height,
                      width: markSize.width, height: markSize.height),
        color: accent, kind: .close)))
    return items
}

private func layoutBlockQuoteCaptionV2(
    _ caption: RichText, width: CGFloat, origin: CGPoint, rtl: Bool, context: LayoutContextV2
) -> (item: InstantPageV2LaidOutItem?, height: CGFloat, bottomOverhead: CGFloat?) {
    let stack = context.textStyleStack(category: .caption)
    stack.push(.textColor(context.theme.quoteAccentColor))
    stack.push(.linkColor(context.theme.quoteAccentColor))
    stack.push(.bold)
    stack.push(.fontSize(context.theme.textCategories.paragraph.font.size))
    let lineMetrics = InstantPageTextLineMetrics(styleStack: stack)
    let spans = instantPageText(caption, styleStack: stack)
    guard spans.length > 0 else { return (nil, 0.0, nil) }
    let captionSpacing: CGFloat = 3.0
    let (textItem, _, size) = context.layoutText(
        spans, boundingWidth: width, alignment: rtl ? .trailing : .natural,
        offset: CGPoint(x: origin.x, y: origin.y + captionSpacing), lineMetrics: lineMetrics
    )
    let item = textItem.map { InstantPageV2LaidOutItem.text(.init(frame: $0.frame, textItem: $0)) }
    return (item, captionSpacing + size.height, instantPageV2TextBoxOverheads(spans).bottom)
}

private enum BlockQuoteBody {
    case text(RichText, lineLimit: Int = 0)
    case blocks([InstantPageBlock])

    init(_ blocks: [InstantPageBlock]) {
        if blocks.isEmpty {
            self = .text(.empty)
        } else if blocks.count == 1, case let .paragraph(text) = blocks[0] {
            self = .text(text)
        } else {
            self = .blocks(blocks)
        }
    }

    var containsRTL: Bool {
        switch self {
        case let .text(text, _): return instantPageRichTextContainsRTL(text)
        case let .blocks(blocks): return instantPageRichTextContainsRTL(instantPageRichTextFromBlocks(blocks))
        }
    }
}

private func layoutBlockQuoteV2(
    _ body: BlockQuoteBody,
    caption: RichText,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    context: inout LayoutContextV2,
    reservesDisclosureSpace: Bool = false
) -> [InstantPageV2LaidOutItem] {
    let rtl = body.containsRTL
    let leadingInset: CGFloat = 9.0
    let trailingInset: CGFloat = reservesDisclosureSpace ? 26.0 : 16.0
    let verticalInset: CGFloat = 6.0
    let width = max(1.0, boundingWidth - horizontalInset * 2.0 - leadingInset - trailingInset)
    let x = horizontalInset + (rtl ? trailingInset : leadingInset)

    var items: [InstantPageV2LaidOutItem] = []
    var height = verticalInset
    var bottomOverhead: CGFloat?
    let outerMediaBleed = context.mediaBleed
    defer { context.mediaBleed = outerMediaBleed }

    switch body {
    case let .text(text, lineLimit):
        let stack = context.textStyleStack(category: .paragraph)
        let spans = instantPageText(text, styleStack: stack, inlineButtonMaxWidth: width)
        let overheads = instantPageV2TextBoxOverheads(spans)
        let y = max(0.0, verticalInset - overheads.top)
        let (textItem, _, size) = context.layoutText(
            spans, boundingWidth: width, offset: CGPoint(x: x, y: y),
            maxNumberOfLines: lineLimit, lineMetrics: InstantPageTextLineMetrics(styleStack: stack)
        )
        if let textItem {
            items.append(.text(.init(frame: textItem.frame, textItem: textItem)))
        }
        height = y + size.height
        bottomOverhead = overheads.bottom
    case let .blocks(blocks):
        context.mediaBleed = 0.0
        for (index, block) in blocks.enumerated() {
            let children = layoutBlockV2(block, boundingWidth: width, horizontalInset: 0,
                                         isCover: false, previousItems: items, context: &context)
            let delta = CGPoint(x: x, y: height + (index == 0 ? 0.0 : 10.0))
            for child in children {
                let placed = child.offsetBy(delta)
                height = max(height, placed.frame.maxY)
                items.append(placed)
            }
            if children.isEmpty {
                height = max(height, delta.y)
            }
        }
    }

    let credit = layoutBlockQuoteCaptionV2(
        caption, width: width, origin: CGPoint(x: x, y: height), rtl: rtl, context: context
    )
    if let item = credit.item {
        items.append(item)
        height += credit.height
    }
    if let bottomOverhead {
        height += max(0.0, verticalInset - (credit.bottomOverhead ?? bottomOverhead))
    } else {
        height += verticalInset
    }
    if height > 0.0 {
        let frame = CGRect(x: horizontalInset, y: 0, width: boundingWidth - horizontalInset * 2.0, height: height)
        items.insert(.blockQuoteDecoration(.init(frame: frame, color: context.theme.quoteAccentColor,
                                                 backgroundCornerRadius: 6, barWidth: 3, drawsIcon: true, rtl: rtl)), at: 0)
    }
    return items
}

private func layoutCollapsibleBlockQuoteV2(
    blocks: [InstantPageBlock],
    caption: RichText,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    context: inout LayoutContextV2
) -> [InstantPageV2LaidOutItem] {
    let index = context.detailsIndexCounter
    context.detailsIndexCounter += 1
    let isExpanded = context.toggledDetails.contains(index)
    var items: [InstantPageV2LaidOutItem]
    let disclosure = InstantPageV2QuoteDisclosure(index: index, isExpanded: isExpanded)
    if isExpanded {
        items = layoutBlockQuoteV2(BlockQuoteBody(blocks), caption: caption,
                                         boundingWidth: boundingWidth, horizontalInset: horizontalInset,
                                         context: &context, reservesDisclosureSpace: true)
    } else {
        context.detailsIndexCounter += detailsCountV2(in: blocks)
        let text = instantPageRichTextFromBlocks(blocks)
        var previewContext = context
        previewContext.buttonsEnabled = false
        items = layoutBlockQuoteV2(.text(text.plainText.isEmpty ? .plain("…") : text, lineLimit: 3),
                                   caption: .empty, boundingWidth: boundingWidth, horizontalInset: horizontalInset,
                                   context: &previewContext, reservesDisclosureSpace: true)
    }
    if case var .blockQuoteDecoration(quote) = items.first {
        quote.disclosure = disclosure
        quote.frame.size.height = max(quote.frame.height, 24.0)
        items[0] = .blockQuoteDecoration(quote)
    }
    return items
}

func instantPageStringContainsRTL(_ string: String) -> Bool {
    for scalar in string.unicodeScalars {
        switch scalar.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x1_0800...0x1_0FFF, 0x1_E800...0x1_EFFF:
            return true
        default:
            break
        }
    }
    return false
}

private func instantPageRichTextContainsRTL(_ text: RichText) -> Bool {
    return instantPageStringContainsRTL(text.plainText)
}

private func instantPageFirstStrongDirectionIsRTL(_ string: String) -> Bool? {
    guard let scalar = string.unicodeScalars.first(where: { $0.properties.isAlphabetic }) else {
        return nil
    }
    return instantPageStringContainsRTL(String(Character(scalar)))
}

private func instantPageFirstStrongDirectionIsRTL(in blocks: [InstantPageBlock]) -> Bool? {
    func firstOf(_ texts: [RichText]) -> Bool? {
        return texts.lazy.compactMap { instantPageFirstStrongDirectionIsRTL($0.plainText) }.first
    }
    func captionOf(_ caption: InstantPageCaption) -> Bool? {
        return firstOf([caption.text, caption.credit])
    }
    for block in blocks {
        let direction: Bool?
        switch block {
        case let .title(text), let .subtitle(text), let .header(text), let .subheader(text),
             let .paragraph(text), let .footer(text), let .kicker(text), let .thinking(text),
             let .heading(text, _), let .preformatted(text, _), let .authorDate(text, _):
            direction = firstOf([text])
        case let .blockQuote(children, caption, _):
            direction = instantPageFirstStrongDirectionIsRTL(in: children) ?? firstOf([caption])
        case let .pullQuote(text, caption):
            direction = firstOf([text, caption])
        case let .details(title, children, _):
            direction = firstOf([title]) ?? instantPageFirstStrongDirectionIsRTL(in: children)
        case let .list(items, _):
            direction = items.reduce(nil) { $0 ?? instantPageFirstStrongDirectionIsRTL(of: $1) }
        case let .cover(child):
            direction = instantPageFirstStrongDirectionIsRTL(in: [child])
        case let .table(title, rows, _, _, _):
            direction = firstOf([title] + rows.flatMap { $0.cells.compactMap { $0.text } })
        case let .relatedArticles(title, _):
            direction = firstOf([title])
        case let .image(_, caption, _, _, _), let .video(_, caption, _, _, _), let .audio(_, caption),
             let .document(_, caption), let .map(_, _, _, _, caption), let .webEmbed(_, _, _, caption, _, _, _):
            direction = captionOf(caption)
        case let .collage(children, caption), let .slideshow(children, caption):
            direction = instantPageFirstStrongDirectionIsRTL(in: children) ?? captionOf(caption)
        case let .postEmbed(_, _, _, _, _, children, caption):
            direction = instantPageFirstStrongDirectionIsRTL(in: children) ?? captionOf(caption)
        default:
            direction = nil
        }
        if let direction {
            return direction
        }
    }
    return nil
}

private func instantPageFirstStrongDirectionIsRTL(of item: InstantPageListItem) -> Bool? {
    switch item {
    case let .text(text, _, _):
        return instantPageFirstStrongDirectionIsRTL(text.plainText)
    case let .blocks(blocks, _, _):
        return instantPageFirstStrongDirectionIsRTL(in: blocks)
    case .unknown:
        return nil
    }
}

private func instantPageV2IsList(_ block: InstantPageBlock?) -> Bool {
    if case .list = block {
        return true
    }
    return false
}

private extension InstantPageListItem {
    var number: String? {
        switch self {
        case let .text(_, number, _), let .blocks(_, number, _): return number
        case .unknown: return nil
        }
    }

    var contents: (RichText, [InstantPageBlock], Bool?) {
        switch self {
        case let .text(text, _, checked): return (text, [], checked)
        case let .blocks(blocks, _, checked): return (.plain(""), blocks, checked)
        case .unknown: return (.plain(""), [], nil)
        }
    }
}

private func layoutListV2(
    _ listItems: [InstantPageListItem],
    ordered: Bool,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    context: inout LayoutContextV2
) -> [InstantPageV2LaidOutItem] {
    let outerMediaBleed = context.mediaBleed
    context.mediaBleed = 0.0
    defer { context.mediaBleed = outerMediaBleed }

    let indexStack = context.textStyleStack(category: .paragraph)
    let indexLineMetrics = InstantPageTextLineMetrics(styleStack: indexStack)
    let markerColumnMinimumWidth: CGFloat = 22.0
    let markerSkip: CGFloat = 8.0
    let bulletSize: CGFloat = 4.0
    let checklistMarkerSize: CGFloat = 18.0
    var markerWidth = markerColumnMinimumWidth
    var indexLayouts: [InstantPageTextItem?] = []
    if ordered {
        let explicitNumbers = listItems.map { item -> String? in
            guard let number = item.number, !number.isEmpty,
                  number != markdownTaskListCheckedNumber, number != markdownTaskListUncheckedNumber else { return nil }
            return number
        }
        let hasExplicitNumbers = explicitNumbers.contains { $0 != nil }
        indexLayouts.reserveCapacity(explicitNumbers.count)
        var blankIndexItem: InstantPageTextItem?
        for (index, number) in explicitNumbers.enumerated() {
            let value = hasExplicitNumbers ? (number.map { "\($0)." } ?? " ") : "\(index + 1)."
            if value == " ", let blankIndexItem {
                indexLayouts.append(blankIndexItem)
                continue
            }
            let item = layoutTextItemWithString(
                instantPageText(.plain(value), styleStack: indexStack),
                boundingWidth: boundingWidth - horizontalInset * 2.0, offset: .zero,
                fitToWidth: context.fitToWidth, trueLineBox: true, lineMetrics: indexLineMetrics
            ).0
            if value == " " { blankIndexItem = item }
            indexLayouts.append(item)
            markerWidth = max(markerWidth, item?.lines.first?.frame.width ?? 0.0)
        }
    }

    let rtl = context.rtl || (listItems.reduce(nil) { $0 ?? instantPageFirstStrongDirectionIsRTL(of: $1) } ?? false)
    let outerRTL = context.rtl
    context.rtl = rtl
    defer { context.rtl = outerRTL }
    let markerColumnWidth = markerWidth + markerSkip
    let singleDigitWidth = ceil(instantPageText(.plain("8."), styleStack: indexStack).label.size.width)
    let bulletInset = markerWidth - floor((singleDigitWidth + 1.0) / 2.0) - bulletSize / 2.0
    var items: [InstantPageV2LaidOutItem] = []
    var contentHeight: CGFloat = 0.0
    let textOriginX = rtl ? horizontalInset : (horizontalInset + markerColumnWidth)
    let checkboxColors = InstantPageV2CheckboxColors(
        background: context.theme.panelAccentColor,
        foreground: context.theme.checkboxForeground,
        border: context.theme.checklistBorderColor
    )
    let textBoundingWidth = boundingWidth - horizontalInset * 2.0 - markerColumnWidth

    for (i, listItem) in listItems.enumerated() {
        if i != 0 {
            contentHeight += context.fitToWidth ? 4.0 : 18.0
        }

        let (textValue, nestedBlocks, itemChecked) = listItem.contents
        let taskChecked: Bool?
        switch (itemChecked, listItem.number) {
        case let (checked?, _): taskChecked = checked
        case (_, markdownTaskListCheckedNumber): taskChecked = true
        case (_, markdownTaskListUncheckedNumber): taskChecked = false
        default: taskChecked = nil
        }

        var itemContentHeight: CGFloat = 0.0
        var inlineTextItem: InstantPageTextItem? = nil
        var blockItems: [InstantPageV2LaidOutItem] = []
        var lineMidY: CGFloat = contentHeight
        var firstBlockLineMidY: CGFloat? = nil
        var bulletCenterY: CGFloat? = nil
        let originY = contentHeight

        if !nestedBlocks.isEmpty {
            var previousSubBlock: InstantPageBlock?
            var subContentHeight: CGFloat = 0.0
            for subBlock in nestedBlocks {
                let subItems = layoutBlockV2(
                    subBlock,
                    boundingWidth: textBoundingWidth,
                    horizontalInset: 0,
                    isCover: false,
                    previousItems: blockItems,
                    context: &context
                )
                let effectiveSubBlock = effectiveBlockV2(subBlock, items: subItems)
                let subLocalMaxY: CGFloat = subItems.map { $0.frame.maxY }.max() ?? 0.0
                let spacing: CGFloat
                if previousSubBlock == nil || subLocalMaxY <= 0.0 {
                    spacing = 0.0
                } else if context.fitToWidth, instantPageV2IsList(previousSubBlock) || instantPageV2IsList(effectiveSubBlock) {
                    spacing = 4.0
                } else {
                    spacing = spacingBetweenBlocks(upper: previousSubBlock, lower: effectiveSubBlock)
                }
                let offsetY = subContentHeight + spacing
                subContentHeight = offsetY
                let start = blockItems.count
                for item in subItems {
                    var placed = item.offsetBy(CGPoint(x: textOriginX, y: contentHeight + offsetY))
                    if rtl, case .text = placed {
                        placed = placed.offsetBy(CGPoint(x: max(0.0, textOriginX + textBoundingWidth - placed.frame.maxX), y: 0))
                    }
                    subContentHeight = max(subContentHeight, placed.frame.maxY - contentHeight)
                    blockItems.append(placed)
                }

                if previousSubBlock == nil {
                    let firstBlockItems = blockItems[start...]
                    if let text = firstBlockItems.lazy.compactMap(\.text).first, let firstLine = text.textItem.lines.first {
                        let lineTop = text.frame.minY + firstLine.frame.minY
                        if !firstBlockItems.contains(where: { $0.text == nil && $0.frame.maxY <= lineTop }) {
                            firstBlockLineMidY = text.frame.minY + firstLine.frame.midY
                            bulletCenterY = listBulletCenterY(text.textItem, firstLine, textFrameMinY: text.frame.minY)
                        }
                    }
                }
                previousSubBlock = effectiveSubBlock
            }
            itemContentHeight = subContentHeight
        } else {
            let spans = instantPageText(textValue, styleStack: indexStack, inlineButtonMaxWidth: textBoundingWidth)
            let (textItem, _, textSize) = context.layoutText(
                spans,
                boundingWidth: textBoundingWidth,
                alignment: rtl ? .trailing : .natural,
                offset: CGPoint(x: textOriginX, y: contentHeight),
                lineMetrics: indexLineMetrics
            )
            inlineTextItem = textItem
            itemContentHeight = textSize.height
            if let textItem, let firstLine = textItem.lines.first {
                lineMidY = textItem.frame.minY + firstLine.frame.midY
                bulletCenterY = listBulletCenterY(textItem, firstLine, textFrameMinY: textItem.frame.minY)
            } else if let textItem {
                lineMidY = textItem.frame.midY
            } else {
                lineMidY = contentHeight + 8.0
            }
        }

        let markerLineMidY: CGFloat? = nestedBlocks.isEmpty ? lineMidY : firstBlockLineMidY
        let marker: (kind: InstantPageV2ListMarkerKind, x: CGFloat, width: CGFloat, height: CGFloat)
        if let checked = taskChecked {
            marker = (.checklist(checked: checked, colors: checkboxColors),
                      rtl ? boundingWidth - horizontalInset - checklistMarkerSize : horizontalInset,
                      checklistMarkerSize, checklistMarkerSize)
        } else if ordered, let indexItem = indexLayouts[i] {
            let numberWidth = indexItem.lines.first?.frame.width ?? indexItem.frame.width
            marker = (.number(indexItem.text.string),
                      rtl ? boundingWidth - horizontalInset - markerWidth : horizontalInset + (markerWidth - numberWidth),
                      numberWidth, 20.0)
        } else {
            marker = (.bullet, rtl ? boundingWidth - horizontalInset - bulletInset - bulletSize : horizontalInset + bulletInset,
                      bulletSize, bulletSize)
        }
        let markerCenterY: CGFloat?
        if case .bullet = marker.kind, let bulletCenterY {
            markerCenterY = bulletCenterY
        } else {
            markerCenterY = markerLineMidY
        }
        let markerY = markerCenterY.map { floor($0 - marker.height / 2.0) } ?? originY
        let markerFrame = CGRect(x: marker.x, y: markerY, width: marker.width, height: marker.height)
        if taskChecked != nil {
            itemContentHeight = max(itemContentHeight, markerY + marker.height - contentHeight)
        }
        items.append(.listMarker(InstantPageV2ListMarkerItem(
            frame: markerFrame,
            kind: marker.kind,
            color: context.theme.textCategories.paragraph.color
        )))
        if let textItem = inlineTextItem {
            items.append(.text(InstantPageV2TextItem(frame: textItem.frame, textItem: textItem)))
        }
        items.append(contentsOf: blockItems)
        contentHeight += itemContentHeight
    }
    return items
}


private func listBulletCenterY(_ textItem: InstantPageTextItem, _ line: InstantPageTextLine, textFrameMinY: CGFloat) -> CGFloat {
    let baselineY = textFrameMinY + line.frame.maxY
    let font = textItem.text.span(at: line.range.location)?.font
    guard let font else {
        return textFrameMinY + line.frame.midY
    }
    return baselineY - font.xHeight / 2.0
}

private func layoutFormulaV2(
    latex: String,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    context: LayoutContextV2,
    raster: InstantPageStoredFormula? = nil
) -> [InstantPageV2LaidOutItem] {
    let textColor = context.theme.textCategories.paragraph.color
    let fontSize = context.theme.textCategories.paragraph.font.size

    let rendered: InstantPageMathAttachment?
    if let raster {
        rendered = raster.attachment(fontSize: fontSize, textColor: textColor)
    } else {
        rendered = instantPageMathAttachment(latex: latex, fontSize: fontSize, textColor: textColor, mode: .block)
    }
    guard let attachment = rendered else {
        return layoutStyledTextV2(.plain(latex), styleStack: context.textStyleStack(category: .paragraph),
                                  boundingWidth: boundingWidth, horizontalInset: horizontalInset,
                                  context: context)
    }

    let availableWidth = boundingWidth - horizontalInset * 2.0
    let renderedSize = attachment.rendered.size

    if renderedSize.width > availableWidth {
        let frame = CGRect(x: 0.0, y: 0.0, width: boundingWidth, height: renderedSize.height)
        let item = InstantPageV2FormulaItem(
            frame: frame,
            attachment: attachment,
            isScrollable: true,
            imageFrame: CGRect(x: horizontalInset, y: 0.0,
                               width: renderedSize.width, height: renderedSize.height),
            scrollContentSize: CGSize(width: renderedSize.width + horizontalInset * 2.0,
                                      height: renderedSize.height)
        )
        return [.formula(item)]
    } else {
        let frame = CGRect(x: horizontalInset, y: 0.0,
                           width: renderedSize.width, height: renderedSize.height)
        let item = InstantPageV2FormulaItem(
            frame: frame,
            attachment: attachment,
            isScrollable: false,
            imageFrame: CGRect(origin: .zero, size: renderedSize),
            scrollContentSize: renderedSize
        )
        return [.formula(item)]
    }
}


private let instantPageV2MaximumDepth = 16

private extension InstantPageBlock {
    var children: [InstantPageBlock] {
        switch self {
        case let .blockQuote(blocks, _, _), let .details(_, blocks, _):
            return blocks
        case let .cover(block):
            return [block]
        case let .list(items, _):
            return items.flatMap { item -> [InstantPageBlock] in
                if case let .blocks(blocks, _, _) = item { return blocks }
                return []
            }
        default:
            return []
        }
    }
}

private func detailsCountV2(in blocks: [InstantPageBlock]) -> Int {
    return blocks.reduce(0) { count, block in
        switch block {
        case .details, .blockQuote(_, _, true):
            return count + 1 + detailsCountV2(in: block.children)
        default:
            return count + detailsCountV2(in: block.children)
        }
    }
}

private func layoutDetailsV2(
    title: RichText,
    blocks: [InstantPageBlock],
    defaultExpanded: Bool,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    context: inout LayoutContextV2
) -> [InstantPageV2LaidOutItem] {
    let index = context.detailsIndexCounter
    context.detailsIndexCounter += 1

    let minimumTitleHeight: CGFloat = 36.0
    let titleVerticalPadding: CGFloat = 15.0
    let chevronReserve: CGFloat = 32.0
    let titleHorizontalInset: CGFloat = 23.0

    let titleStyleStack = context.textStyleStack(category: .paragraph)
    titleStyleStack.push(.semibold)
    let titleLineMetrics = InstantPageTextLineMetrics(styleStack: titleStyleStack)
    let (titleTextItem, _, _) = context.layoutText(
        instantPageText(title, styleStack: titleStyleStack),
        boundingWidth: boundingWidth - horizontalInset * 2.0 - chevronReserve,
        offset: .zero,
        lineMetrics: titleLineMetrics
    )
    guard let titleTextItem = titleTextItem else {
        context.detailsIndexCounter += detailsCountV2(in: blocks)
        return []
    }

    let isExpanded = context.toggledDetails.contains(index) ? !defaultExpanded : defaultExpanded

    let titleHeight = max(minimumTitleHeight, titleTextItem.frame.height + titleVerticalPadding)
    titleTextItem.frame.origin.x = context.rtl
        ? (boundingWidth - horizontalInset - titleHorizontalInset - titleTextItem.frame.width)
        : (horizontalInset + titleHorizontalInset)
    titleTextItem.frame.origin.y = floorToScreenPixels(
        System.backingScale,
        (titleHeight - titleTextItem.frame.height) * 0.5
    )
    let titleFrame = CGRect(x: 0.0, y: 0.0, width: boundingWidth, height: titleHeight)

    var innerLayout: InstantPageV2Layout?
    var totalHeight = titleHeight
    if isExpanded {
        let layout = layoutBlockSequenceV2(
            blocks,
            boundingWidth: boundingWidth,
            horizontalInset: horizontalInset,
            context: &context
        )
        innerLayout = layout
        totalHeight += layout.contentSize.height
    }

    let item = InstantPageV2DetailsItem(
        frame: CGRect(x: 0.0, y: 0.0, width: boundingWidth, height: totalHeight),
        index: index,
        sideInset: horizontalInset,
        titleTextItem: titleTextItem,
        titleFrame: titleFrame,
        isExpanded: isExpanded,
        innerLayout: innerLayout,
        rtl: context.rtl
    )
    if !isExpanded {
        context.detailsIndexCounter += detailsCountV2(in: blocks)
    }
    return [.details(item)]
}


private let v2TableCellInsets = PlatformEdgeInsets(top: 14.0, left: 12.0, bottom: 14.0, right: 12.0)
private let v2TableBorderWidth: CGFloat = 1.0
private let v2TableMinimumTextWidth: Int = 84
private let v2TableCaptionSkip: CGFloat = 6.0
public let v2TableScrollerHeight: CGFloat = 20.0
private let v2TableNaturalMeasureWidth: CGFloat = 65535.0

private struct V2TableCellWidth {
    let row: Int
    let columns: Range<Int>
    let minimum: Int
    let preferred: Int
}

private func v2TableSpanWidth(_ widths: [Int], _ columns: Range<Int>, border: Int) -> Int {
    return widths[columns].reduce(0, +) + max(columns.count - 1, 0) * border
}

private func v2TableSpread(_ widths: inout [Int], _ columns: Range<Int>, _ delta: Int) {
    if delta <= 0 || columns.isEmpty {
        return
    }
    let base = delta / columns.count
    let tail = delta % columns.count
    for (offset, column) in columns.enumerated() {
        widths[column] += base + (offset < tail ? 1 : 0)
    }
}

private func v2TableColumnWidths(_ cells: [V2TableCellWidth], columnCount: Int, emptyMinimum: Int, availableWidth: Int, border: Int) -> [Int] {
    var widths = [Int](repeating: emptyMinimum, count: columnCount)
    if columnCount == 0 {
        return widths
    }
    let single = cells.filter { $0.columns.count == 1 }
    let spanned = cells.filter { $0.columns.count > 1 }.sorted {
        ($0.columns.count, $0.row, $0.columns.lowerBound) < ($1.columns.count, $1.row, $1.columns.lowerBound)
    }

    for cell in single {
        widths[cell.columns.lowerBound] = max(widths[cell.columns.lowerBound], cell.minimum)
    }
    for cell in spanned {
        let deficit = cell.minimum - v2TableSpanWidth(widths, cell.columns, border: border)
        v2TableSpread(&widths, cell.columns, deficit)
    }

    var extra = availableWidth - (widths.reduce(0, +) + (columnCount + 1) * border)
    if extra < 0 {
        return widths
    }

    var deficits = [Int](repeating: 0, count: columnCount)
    for cell in single {
        deficits[cell.columns.lowerBound] = max(deficits[cell.columns.lowerBound], cell.preferred - widths[cell.columns.lowerBound])
    }
    while extra > 0 {
        let active = deficits.filter { $0 > 0 }.count
        if active == 0 {
            break
        }
        let step = max(extra / active, 1)
        for column in 0 ..< columnCount where deficits[column] > 0 && extra > 0 {
            let delta = min(deficits[column], step, extra)
            widths[column] += delta
            deficits[column] -= delta
            extra -= delta
        }
    }

    for cell in spanned where extra > 0 {
        let delta = min(max(cell.preferred - v2TableSpanWidth(widths, cell.columns, border: border), 0), extra)
        v2TableSpread(&widths, cell.columns, delta)
        extra -= delta
    }
    v2TableSpread(&widths, 0 ..< columnCount, extra)
    return widths
}

private func v2TableWidestAttachmentWidth(_ string: InstantPageText) -> CGFloat {
    var result: CGFloat = 0.0
    for span in string.spans {
        if let dimensions = span.image?.size {
            result = max(result, dimensions.width)
        }
        if let attachment = span.formula {
            result = max(result, attachment.rendered.size.width)
        }
    }
    return result
}

private func layoutTableV2(
    title: RichText,
    rows unclampedRows: [InstantPageTableRow],
    bordered: Bool,
    striped: Bool,
    compact: Bool,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    context: inout LayoutContextV2
) -> [InstantPageV2LaidOutItem] {
    guard !unclampedRows.isEmpty else { return [] }
    
    let rows = tableRowsWithClampedSpans(unclampedRows)

    let cellInsets = compact
        ? PlatformEdgeInsets(top: v2TableCellInsets.top / 2.0, left: v2TableCellInsets.left / 2.0, bottom: v2TableCellInsets.bottom / 2.0, right: v2TableCellInsets.right / 2.0)
        : v2TableCellInsets

    let styleStack = context.textStyleStack(category: .paragraph)
    let lineMetrics = InstantPageTextLineMetrics(styleStack: styleStack)

    let borderWidth = bordered ? v2TableBorderWidth : 0.0
    let totalCellPadding = cellInsets.left + cellInsets.right
    let border = Int(borderWidth)
    let paddingWidth = Int(totalCellPadding)
    let spaceWidth = Int(ceil(
        instantPageText(.plain(" "), styleStack: styleStack).label.size.width
    ))

    var cellWidths: [V2TableCellWidth] = []
    var columnCount: Int = 0
    var columnPlacement = InstantPageTableColumns()
    for (rowIndex, row) in rows.enumerated() {
        var nextColumn = 0
        for cell in row.cells {
            let columns = columnPlacement.place(cell, in: rowIndex, nextColumn: &nextColumn)

            if let text = cell.text {
                let cellSpans = instantPageText(text, styleStack: styleStack, isInsideTableCell: true)
                if cellSpans.length > 0, let naturalItem = layoutTextItemWithString(
                    cellSpans,
                    boundingWidth: v2TableNaturalMeasureWidth,
                    offset: .zero,
                    trueLineBox: true, lineMetrics: lineMetrics
                ).0 {
                    let naturalWidth = Int(naturalItem.effectiveWidth())
                    let minimumTextWidth = max(v2TableMinimumTextWidth, Int(ceil(v2TableWidestAttachmentWidth(cellSpans))))
                    cellWidths.append(V2TableCellWidth(
                        row: rowIndex,
                        columns: columns,
                        minimum: min(naturalWidth, minimumTextWidth) + paddingWidth,
                        preferred: naturalWidth + paddingWidth
                    ))
                }
            }

        }
        columnCount = max(columnCount, nextColumn)
    }

    let columnWidths = v2TableColumnWidths(
        cellWidths,
        columnCount: columnCount,
        emptyMinimum: paddingWidth + max(spaceWidth, 1),
        availableWidth: Int(floor(boundingWidth)),
        border: border
    )
    let finalColumnWidths = columnWidths.map { CGFloat($0 + border) }
    let totalWidth: CGFloat = columnCount == 0 ? boundingWidth : CGFloat(columnWidths.reduce(0, +) + (columnCount + 1) * border)

    struct PendingCell {
        let cell: InstantPageTableCell
        var frame: CGRect
        let isFilled: Bool
        let subLayout: InstantPageV2Layout?
    }

    var finalizedCells: [InstantPageV2TableCell] = []
    let tableHeaderColor = context.theme.tableHeaderColor
    func finalizeCell(_ pending: PendingCell, height: CGFloat) {
        let finalFrame = CGRect(x: pending.frame.minX, y: pending.frame.minY,
                                width: pending.frame.width, height: height)

        var subLayout = pending.subLayout
        if var sl = subLayout {
            let textHeight = sl.contentSize.height
            let vertOffset: CGFloat
            switch pending.cell.verticalAlignment {
            case .top:
                vertOffset = cellInsets.top
            case .middle:
                vertOffset = max(cellInsets.top, (height - textHeight) / 2.0)
            case .bottom:
                vertOffset = max(cellInsets.top, height - textHeight - cellInsets.bottom)
            }
            let horizOffset: CGFloat
            switch pending.cell.alignment {
            case .left:
                horizOffset = borderWidth + cellInsets.left
            case .center:
                horizOffset = borderWidth + (pending.frame.width - borderWidth - sl.contentSize.width) / 2.0
            case .right:
                horizOffset = pending.frame.width - sl.contentSize.width - cellInsets.right
            }
            let delta = CGPoint(x: horizOffset, y: vertOffset)
            let translatedItems = sl.items.map { $0.offsetBy(delta) }
            sl = InstantPageV2Layout(contentSize: sl.contentSize, items: translatedItems, detailsIndices: sl.detailsIndices)
            subLayout = sl
        }

        finalizedCells.append(InstantPageV2TableCell(
            frame: finalFrame,
            backgroundColor: pending.isFilled ? tableHeaderColor : nil,
            subLayout: subLayout
        ))
    }

    let totalHeight = layoutInstantPageTableRows(rows, columnWidths: finalColumnWidths, borderWidth: borderWidth, mode: .richMessage, makeCell: { cell, row, _, frame in
        let width = frame.width - borderWidth - totalCellPadding
        let subLayout: InstantPageV2Layout?
        if let text = cell.text, width > 0.0 {
            let items = layoutStyledTextV2(text, styleStack: styleStack, boundingWidth: width,
                                          horizontalInset: 0.0, context: context, isInsideTableCell: true)
            let maxX = items.first?.text?.fittedMaxX ?? 0.0
            let contentWidth = context.fitToWidth ? min(width, max(0.0, ceil(maxX))) : width
            let height = max(0.0, items.first?.frame.maxY ?? 0.0)
            subLayout = InstantPageV2Layout(contentSize: CGSize(width: contentWidth, height: height), items: items, detailsIndices: [])
        } else {
            subLayout = nil
        }
        let height = subLayout.map { ceil($0.contentSize.height) + cellInsets.top + cellInsets.bottom }
        let filled = cell.header || (striped && row.isMultiple(of: 2))
        return (PendingCell(cell: cell, frame: frame, isFilled: filled, subLayout: subLayout), height)
    }, finalize: finalizeCell)

    var horizontalLines: [CGRect] = []
    var verticalLines: [CGRect] = []
    let lineWidth = v2TableBorderWidth
    if bordered {
        for cell in finalizedCells {
            let isFirstRow = cell.frame.minY <= lineWidth / 2.0 + 0.5
            let isFirstCol = cell.frame.minX <= lineWidth / 2.0 + 0.5
            if !isFirstRow {
                horizontalLines.append(CGRect(x: cell.frame.minX, y: cell.frame.minY,
                                              width: cell.frame.width, height: lineWidth))
            }
            if !isFirstCol {
                verticalLines.append(CGRect(x: cell.frame.minX, y: cell.frame.minY,
                                            width: lineWidth, height: cell.frame.height))
            }
        }
    }
    let outerInset = bordered ? lineWidth : 0.0
    let gridContentWidth = totalWidth - outerInset
    let gridContentHeight = totalHeight - outerInset
    let outerFrame = CGRect(x: outerInset / 2.0, y: outerInset / 2.0,
                            width: gridContentWidth, height: gridContentHeight)
    let outerCornerRadius: CGFloat = 10.0

    let tableVisibleWidth = boundingWidth + horizontalInset * 2.0

    var titleSubLayout: InstantPageV2Layout?
    var titleFrame: CGRect?
    if case .empty = title {
    } else {
        let titleString = instantPageText(title, styleStack: styleStack, inlineButtonMaxWidth: boundingWidth)
        let (titleItem, _, _) = context.layoutText(
            titleString,
            boundingWidth: boundingWidth,
            alignment: .center,
            offset: CGPoint(x: horizontalInset, y: 0.0),
            lineMetrics: lineMetrics
        )
        if let titleItem {
            let titleHeight = ceil(titleItem.frame.height)
            titleSubLayout = InstantPageV2Layout(
                contentSize: CGSize(width: tableVisibleWidth, height: titleHeight),
                items: [.text(InstantPageV2TextItem(frame: titleItem.frame, textItem: titleItem))],
                detailsIndices: []
            )
            titleFrame = CGRect(x: 0.0, y: 0.0, width: tableVisibleWidth, height: titleHeight + v2TableCaptionSkip)
        }
    }

    let hasHorizontalScroller = totalWidth - tableVisibleWidth > System.pixel
    let scrollerReserve: CGFloat = hasHorizontalScroller ? v2TableScrollerHeight : 0
    let tableFrame = CGRect(x: 0.0, y: 0.0,
                            width: tableVisibleWidth,
                            height: totalHeight + (titleFrame?.height ?? 0.0) + scrollerReserve)
    let contentSize = CGSize(
        width: totalWidth,
        height: totalHeight + (titleFrame?.height ?? 0.0)
    )

    let tableItem = InstantPageV2TableItem(
        frame: tableFrame,
        titleSubLayout: titleSubLayout,
        titleFrame: titleFrame,
        contentSize: contentSize,
        cells: finalizedCells,
        horizontalLines: horizontalLines,
        verticalLines: verticalLines,
        outerFrame: outerFrame,
        outerCornerRadius: outerCornerRadius,
        bordered: bordered,
        borderColor: context.theme.tableBorderColor
    )
    return [.table(tableItem)]
}


private func layoutCaptionAndCreditV2(
    _ caption: InstantPageCaption,
    offset: CGFloat,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    context: inout LayoutContextV2
) -> ([InstantPageV2LaidOutItem], CGFloat) {
    var items: [InstantPageV2LaidOutItem] = []
    var y = offset
    var totalHeight: CGFloat = 0.0
    let width = boundingWidth - horizontalInset * 2.0

    func append(_ text: RichText, category: InstantPageTextCategoryType, alignment: LoomTextAlignment, gap: CGFloat) -> Bool? {
        if case .empty = text { return nil }
        y += gap
        totalHeight += gap
        let stack = context.textStyleStack(category: category)
        let metrics = InstantPageTextLineMetrics(styleStack: stack)
        let spans = instantPageText(text, styleStack: stack, inlineButtonMaxWidth: width)
        let (item, _, size) = context.layoutText(spans, boundingWidth: width, alignment: alignment,
                                                offset: CGPoint(x: horizontalInset, y: y), lineMetrics: metrics)
        y += size.height
        totalHeight += size.height
        if let item {
            items.append(.text(.init(frame: item.frame, textItem: item)))
        }
        return item?.containsRTL
    }

    let rtl = append(caption.text, category: .caption, alignment: .natural, gap: 7.0) ?? context.rtl
    _ = append(caption.credit, category: .credit, alignment: rtl ? .trailing : .natural, gap: caption.text == .empty ? 7.0 : 10.0)
    return (items, totalHeight)
}

func instantPageV2FittedMediaSize(_ naturalSize: CGSize, availableWidth: CGFloat, maxHeight: CGFloat? = nil) -> CGSize {
    guard naturalSize.width > 0.0, naturalSize.height > 0.0 else {
        return CGSize(width: availableWidth, height: naturalSize.height)
    }
    let widthScale = availableWidth / naturalSize.width
    let heightScale = maxHeight.map { $0 / naturalSize.height } ?? 1.0
    let scale = min(1.0, widthScale, heightScale)
    return CGSize(width: floor(naturalSize.width * scale), height: floor(naturalSize.height * scale))
}

func instantPageV2MediaOriginX(
    horizontalInset: CGFloat,
    availableWidth: CGFloat,
    mediaWidth: CGFloat,
    bleedAmount: CGFloat,
    shrinkToContent: Bool
) -> CGFloat {
    if shrinkToContent && bleedAmount <= 0.0 {
        return horizontalInset
    }
    return horizontalInset - bleedAmount + floor((availableWidth - mediaWidth) / 2.0)
}

private func layoutTypedMediaWithCaptionV2(
    produceItem: (CGRect, CGFloat) -> InstantPageV2LaidOutItem,
    naturalSize: CGSize,
    caption: InstantPageCaption,
    isCover: Bool,
    cornerRadius: CGFloat,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    bleed: Bool = false,
    capHeight: Bool = false,
    context: inout LayoutContextV2
) -> [InstantPageV2LaidOutItem] {
    let columnWidth = boundingWidth - horizontalInset * 2.0
    var bleedAmount = bleed ? context.mediaBleed : 0.0
    var availableWidth = columnWidth + bleedAmount * 2.0
    var scaledSize = instantPageV2FittedMediaSize(naturalSize, availableWidth: availableWidth)
    if bleedAmount > 0.0, scaledSize.width < availableWidth - 0.5 {
        bleedAmount = 0.0
        availableWidth = columnWidth
        scaledSize = instantPageV2FittedMediaSize(naturalSize, availableWidth: availableWidth)
    }

    if capHeight, scaledSize.height > min(1000.0, availableWidth) {
        bleedAmount = 0.0
        availableWidth = columnWidth
        let heightLimit = min(1000.0, availableWidth)
        scaledSize = instantPageV2FittedMediaSize(
            naturalSize, availableWidth: availableWidth, maxHeight: heightLimit
        )
    }

    let shouldCompactChatMedia = context.fitToWidth && context.unsupportedStyle != nil
    let mediaX = instantPageV2MediaOriginX(
        horizontalInset: horizontalInset,
        availableWidth: availableWidth,
        mediaWidth: scaledSize.width,
        bleedAmount: bleedAmount,
        shrinkToContent: shouldCompactChatMedia
    )
    let mediaFrame = CGRect(x: mediaX, y: 0.0, width: scaledSize.width, height: scaledSize.height)
    let effectiveCorner: CGFloat = bleedAmount > 0 ? 0.0 : cornerRadius
    var result: [InstantPageV2LaidOutItem] = [produceItem(mediaFrame, effectiveCorner)]

    let (captionItems, captionHeight) = layoutCaptionAndCreditV2(
        caption, offset: scaledSize.height,
        boundingWidth: boundingWidth, horizontalInset: horizontalInset,
        context: &context
    )
    result.append(contentsOf: captionItems)

    if isCover && captionHeight > 0.0 {
        if let lastIndex = result.lastIndex(where: { if case .text = $0 { return true } else { return false } }) {
            if case var .text(lastText) = result[lastIndex] {
                lastText.frame = CGRect(origin: lastText.frame.origin,
                                        size: CGSize(width: lastText.frame.width, height: lastText.frame.height + 14.0))
                result[lastIndex] = .text(lastText)
            }
        }
    }

    return result
}

private func layoutMediaPlaceholderV2(
    height: CGFloat,
    radius: CGFloat,
    caption: InstantPageCaption?,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    context: inout LayoutContextV2
) -> [InstantPageV2LaidOutItem] {
    if context.unsupportedStyle != nil {
        if let caption {
            return layoutUnsupportedMediaV2(caption: caption, boundingWidth: boundingWidth, horizontalInset: horizontalInset, context: &context)
        }
        return layoutUnsupportedV2(boundingWidth: boundingWidth, context: context)
    }
    let availableWidth = boundingWidth - horizontalInset * 2.0
    let scaledSize = instantPageV2FittedMediaSize(CGSize(width: boundingWidth, height: height), availableWidth: availableWidth)

    let placeholderFrame = CGRect(x: horizontalInset, y: 0.0,
                                  width: scaledSize.width, height: scaledSize.height)
    let (captionItems, _) = layoutCaptionAndCreditV2(
        caption ?? .init(text: .empty, credit: .empty), offset: scaledSize.height,
        boundingWidth: boundingWidth, horizontalInset: horizontalInset,
        context: &context
    )
    return [.mediaPlaceholder(.init(frame: placeholderFrame, cornerRadius: radius))] + captionItems
}


private struct VisualMediaBlock {
    let value: Media
    let caption: InstantPageCaption
    let url: InstantPageUrlItem?
    let spoiler: Bool
    let isVideo: Bool

    init?(_ block: InstantPageBlock, media: [MediaId: Media]) {
        switch block {
        case let .image(id, caption, url, webpageId, spoiler):
            guard let image = media[id] as? TelegramMediaImage else { return nil }
            value = image
            self.caption = caption
            self.url = url.map { InstantPageUrlItem(url: $0, webpageId: webpageId) }
            self.spoiler = spoiler
            isVideo = false
        case let .video(id, caption, _, _, spoiler):
            guard let file = media[id] as? TelegramMediaFile else { return nil }
            value = file
            self.caption = caption
            url = nil
            self.spoiler = spoiler
            isVideo = true
        default:
            return nil
        }
    }

    static func caption(for block: InstantPageBlock) -> InstantPageCaption? {
        switch block {
        case let .image(_, caption, _, _, _), let .video(_, caption, _, _, _): return caption
        default: return nil
        }
    }

    var dimensions: CGSize? {
        if let image = value as? TelegramMediaImage {
            return largestImageRepresentation(image.representations)?.dimensions.size
        }
        return (value as? TelegramMediaFile)?.dimensions?.size
    }

    func item(frame: CGRect, cornerRadius: CGFloat, media: InstantPageMedia) -> InstantPageV2LaidOutItem {
        if isVideo {
            return .mediaVideo(.init(frame: frame, cornerRadius: cornerRadius, media: media, isFile: false, spoiler: spoiler))
        }
        return .mediaImage(.init(frame: frame, cornerRadius: cornerRadius, media: media, spoiler: spoiler))
    }
}

private func layoutCollageV2(
    _ blocks: [InstantPageBlock],
    caption: InstantPageCaption,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    context: inout LayoutContextV2
) -> [InstantPageV2LaidOutItem] {
    let bleed = context.mediaBleed
    let leftX = horizontalInset - bleed
    let availableWidth = boundingWidth - horizontalInset * 2.0 + bleed * 2.0
    let mediaBlocks = blocks.compactMap { VisualMediaBlock($0, media: context.media) }
    if mediaBlocks.isEmpty || availableWidth <= 0 || (context.unsupportedStyle != nil && mediaBlocks.count != blocks.count) {
        return layoutMediaPlaceholderV2(height: 240.0, radius: 8.0, caption: caption,
            boundingWidth: boundingWidth, horizontalInset: horizontalInset, context: &context)
    }

    let frames: [CGRect]
    if let customFrames = context.collageMosaic?(mediaBlocks.map(\.value), availableWidth),
       customFrames.count == mediaBlocks.count {
        frames = customFrames.map { $0.offsetBy(dx: leftX, dy: 0.0) }
    } else {
        let spacing: CGFloat = 2.0
        let perRow = max(1, min(Int((availableWidth / 150.0).rounded()), mediaBlocks.count))
        let itemSize = floor((availableWidth - spacing * CGFloat(perRow - 1)) / CGFloat(perRow))
        var x = leftX
        var y: CGFloat = 0.0
        frames = mediaBlocks.indices.map { index in
            if index > 0, index % perRow == 0 {
                x = leftX
                y += itemSize + spacing
            }
            let frame = CGRect(x: x, y: y, width: itemSize, height: itemSize)
            x += itemSize + spacing
            return frame
        }
    }
    var maxY: CGFloat = 0.0
    let items = zip(mediaBlocks, frames).map { entry, frame in
        maxY = max(maxY, frame.maxY)
        let media = context.appendMedia(entry.value, caption: entry.caption, url: entry.url)
        return entry.item(frame: frame, cornerRadius: 0.0, media: media)
    }
    let (captionItems, _) = layoutCaptionAndCreditV2(caption, offset: maxY,
        boundingWidth: boundingWidth, horizontalInset: horizontalInset, context: &context)
    return items + captionItems
}

private func layoutSlideshowV2(
    _ blocks: [InstantPageBlock],
    caption: InstantPageCaption,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    context: inout LayoutContextV2
) -> [InstantPageV2LaidOutItem] {
    let bleed = context.mediaBleed
    let availableWidth = boundingWidth - horizontalInset * 2.0 + bleed * 2.0
    let heightCap = min(1000.0, availableWidth)
    var medias: [InstantPageMedia] = []
    var height: CGFloat = 0.0
    for block in blocks {
        guard let visual = VisualMediaBlock(block, media: context.media), let size = visual.dimensions else { continue }
        height = max(height, size.fitted(CGSize(width: availableWidth, height: heightCap)).height)
        medias.append(context.appendMedia(visual.value, caption: visual.caption, url: visual.url))
    }
    if medias.isEmpty || (context.unsupportedStyle != nil && medias.count != blocks.count) {
        return layoutMediaPlaceholderV2(height: 240.0, radius: 8.0, caption: caption,
            boundingWidth: boundingWidth, horizontalInset: horizontalInset, context: &context)
    }
    if height <= 0.0 { height = 240.0 }
    let frame = CGRect(x: horizontalInset - bleed, y: 0.0, width: availableWidth, height: height)
    let slideshowCorner: CGFloat = bleed > 0 ? 0.0 : 8.0
    let (captionItems, _) = layoutCaptionAndCreditV2(caption, offset: height,
        boundingWidth: boundingWidth, horizontalInset: horizontalInset, context: &context)
    return [.mediaPlaceholder(.init(frame: frame, cornerRadius: slideshowCorner, slideshowMedias: medias))] + captionItems
}


private func setupStyleStackV2(_ stack: InstantPageTextStyleStack, theme: InstantPageTheme, attributes: InstantPageTextAttributes) {
    stack.push(.textColor(attributes.color))
    stack.push(.markerColor(theme.markerColor))
    stack.push(.linkColor(theme.linkColor))
    stack.push(.linkMarkerColor(theme.linkHighlightColor))
    stack.push(.fontSerif(attributes.font.style == .serif))
    switch attributes.font.weight {
    case .regular:
        break
    case .medium:
        stack.push(.medium)
    case .semibold:
        stack.push(.semibold)
    }
    stack.push(.fontSize(attributes.font.size))
    stack.push(.lineSpacingFactor(attributes.font.lineSpacingFactor))
    if attributes.underline {
        stack.push(.underline)
    }
}
