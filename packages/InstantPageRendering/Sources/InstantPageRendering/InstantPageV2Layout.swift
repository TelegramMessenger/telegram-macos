import LoomCore; import Foundation
import TelegramCore
import LoomUI; import PlatformServices; import FoundationUtils
import Colors
import TelegramRust

public struct InstantPageV2Layout {
    public let contentSize: CGSize
    public let items: [InstantPageV2LaidOutItem]
    let draftGroupItems: [(group: TypingDraftBlockGroup, items: Range<Int>)]

    public init(contentSize: CGSize, items: [InstantPageV2LaidOutItem]) {
        self.init(contentSize: contentSize, items: items, draftGroupItems: [])
    }

    fileprivate let bottom: Int?
    var streamCosts: InstantPageV2RevealCostMap?
    var reusedBlocks = 0

    fileprivate init(contentSize: CGSize, items: [InstantPageV2LaidOutItem], draftGroupItems: [(TypingDraftBlockGroup, Range<Int>)], bottom: Int? = nil) {
        self.bottom = bottom
        self.contentSize = contentSize
        self.items = items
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
            case let .mediaImage(item), let .mediaVideo(item), let .mediaMap(item):
                result.append(item.media)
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
    case divider(InstantPageColoredRect)
    case listMarker(InstantPageV2ListMarkerItem)
    case blockQuoteDecoration(InstantPageV2BlockQuoteDecorationItem)
    case shape(InstantPageColoredRect, cornerRadius: CGFloat)
    case pullQuoteMark(InstantPageV2PullQuoteMarkItem)
    case mediaPlaceholder(InstantPageV2MediaPlaceholderItem)
    case details(InstantPageV2DetailsItem)
    case table(InstantPageV2TableItem)
    case anchor(InstantPageV2AnchorItem)
    case mediaImage(InstantPageV2MediaItem)
    case mediaVideo(InstantPageV2MediaItem)
    case mediaMap(InstantPageV2MediaItem)
    case formula(InstantPageV2FormulaItem)
    case buttonRow(InstantPageV2ButtonRowItem)
    case unsupported(InstantPageV2UnsupportedItem)

    var text: InstantPageV2TextItem? {
        guard case let .text(item) = self else { return nil }
        return item
    }

    public var frame: CGRect {
        switch self {
        case let .text(item):                   return item.frame
        case let .codeBlock(item):              return item.frame
        case let .divider(item):                return item.frame
        case let .listMarker(item):             return item.frame
        case let .blockQuoteDecoration(item):   return item.frame
        case let .shape(item, _):               return item.frame
        case let .pullQuoteMark(item):          return item.frame
        case let .mediaPlaceholder(item):       return item.frame
        case let .details(item):                return item.frame
        case let .table(item):                  return item.frame
        case let .anchor(item):                 return item.frame
        case let .mediaImage(item), let .mediaVideo(item), let .mediaMap(item):
            return item.frame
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
        case var .blockQuoteDecoration(item):   item.frame = item.frame.offsetBy(dx: delta.x, dy: delta.y); return .blockQuoteDecoration(item)
        case .shape(var item, let radius):
            item.frame = item.frame.offsetBy(dx: delta.x, dy: delta.y)
            return .shape(item, cornerRadius: radius)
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
    public let disclosure: InstantPageV2QuoteDisclosure?
}

public struct InstantPageV2QuoteDisclosure {
    public let index: Int
    public let isExpanded: Bool
}

public struct InstantPageV2TextItem {
    public var frame: CGRect
    public fileprivate(set) var textItem: InstantPageTextItem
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
    public fileprivate(set) var textItem: InstantPageTextItem
    public let inset: PlatformEdgeInsets
    public let headerText: String?
    public let headerHeight: CGFloat
    public let headerColor: PlatformColor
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

public struct InstantPageV2MediaItem {
    public var frame: CGRect
    public let cornerRadius: CGFloat
    public fileprivate(set) var media: InstantPageMedia
    public let isFile: Bool
    public let spoiler: Bool
}

public struct InstantPageV2DetailsItem {
    public var frame: CGRect
    public let index: Int
    public let sideInset: CGFloat
    public fileprivate(set) var titleTextItem: InstantPageTextItem
    public let titleFrame: CGRect
    public let isExpanded: Bool
    public fileprivate(set) var innerLayout: InstantPageV2Layout?
    public let rtl: Bool
}

public struct InstantPageV2TableCell {
    public let frame: CGRect
    public let backgroundColor: PlatformColor?
    public let subLayout: InstantPageV2Layout?
}

public struct InstantPageV2TableItem {
    public var frame: CGRect
    public fileprivate(set) var titleSubLayout: InstantPageV2Layout?
    public let titleFrame: CGRect?
    public let contentSize: CGSize
    public fileprivate(set) var cells: [InstantPageV2TableCell]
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
        self.init(webpageId: EngineMedia.Id(namespace: 0, id: 0), content: .Loaded(TelegramMediaWebpageLoadedContent(
            url: "", displayUrl: "", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil,
            author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: image, file: nil, story: nil, attributes: [], instantPage: page)))
    }
}

public func layoutInstantPageV2(
    webpage: TelegramMediaWebpage, instantPage: InstantPage, boundingWidth: CGFloat, horizontalInset: CGFloat,
    theme: InstantPageTheme, toggledDetails: Set<Int> = [], fitToWidth: Bool = true, computeRevealCharacterRects: Bool = false,
    codeSyntaxThemeKeys: [String: PlatformColor] = [:], codeTextColor: PlatformColor? = nil,
    collageMosaic: (([EngineMedia], CGFloat) -> [CGRect])? = nil, mediaBleed: CGFloat = 0,
    unsupportedStyle: (any InstantPageV2UnsupportedBandStyle)? = nil, buttonsEnabled: Bool = true, draftBlockGroups: [TypingDraftBlockGroup] = []
) -> InstantPageV2Layout {
    measureRichMessage(webpage: webpage, instantPage: instantPage, boundingWidth: boundingWidth, horizontalInset: horizontalInset,
        theme: theme, toggledDetails: toggledDetails, fitToWidth: fitToWidth, computeRevealCharacterRects: computeRevealCharacterRects,
        codeSyntaxThemeKeys: codeSyntaxThemeKeys, codeTextColor: codeTextColor, collageMosaic: collageMosaic, mediaBleed: mediaBleed,
        unsupportedStyle: unsupportedStyle, buttonsEnabled: buttonsEnabled, draftBlockGroups: draftBlockGroups)
}

public func measureRichMessage(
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
    collageMosaic: (([EngineMedia], CGFloat) -> [CGRect])? = nil,
    mediaBleed: CGFloat = 0,
    unsupportedStyle: (any InstantPageV2UnsupportedBandStyle)? = nil,
    buttonsEnabled: Bool = true,
    draftBlockGroups: [TypingDraftBlockGroup] = [], streamID: Int64? = nil, presentation: AnyObject? = nil
) -> InstantPageV2Layout {
    var level = instantPage.blocks
    for _ in 0 ... instantPageV2MaximumDepth where !level.isEmpty { level = level.flatMap(\.children) }
    guard case let .Loaded(loadedContent) = webpage.content, level.isEmpty else {
        return InstantPageV2Layout(contentSize: .zero, items: [])
    }

    var media = instantPage.media
    if let image = loadedContent.image, let id = image.id {
        media[id] = .image(image)
    }
    if let file = loadedContent.file, let id = file.id {
        media[id] = .file(file)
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

    let reusable = presentation != nil || (collageMosaic == nil && unsupportedStyle == nil)
    let stream = (computeRevealCharacterRects || streamID != nil) && fitToWidth && reusable ? StreamBlocks(streamID, presentation ?? theme, boundingWidth, horizontalInset, context) : nil
    if let layout = layoutBlockSequenceV2(instantPage.blocks, boundingWidth: boundingWidth, horizontalInset: horizontalInset,
                                          context: &context, draftBlockGroups: draftBlockGroups, stream: stream) { return layout }
    var failure = layoutUnsupportedV2(caption: nil, boundingWidth: boundingWidth, horizontalInset: horizontalInset, context: context)
    if failure.isEmpty {
        failure = layoutStyledTextV2(.plain(L.chat.unsupportedBlockTitle), styleStack: context.textStyleStack(attributes: theme.textCategories.paragraph),
                                     boundingWidth: boundingWidth, horizontalInset: horizontalInset, context: context)
    }
    return InstantPageV2Layout(contentSize: CGSize(width: boundingWidth, height: failure.first?.frame.maxY ?? 0), items: failure)
}

public func lastTextLineFrameV2IfLastItemIsText(in layout: InstantPageV2Layout) -> CGRect? {
    guard let index = layout.bottom ?? layout.items.indices.max(by: { layout.items[$0].frame.maxY < layout.items[$1].frame.maxY }), index >= 0 else { return nil }
    if case let .text(text) = layout.items[index], let last = text.textItem.lines.last {
        return text.textItem.visualLineFrame(last).offsetBy(dx: text.frame.minX, dy: text.frame.minY)
    }
    return nil
}

private struct LayoutContextV2 {
    let theme: InstantPageTheme
    let webpage: TelegramMediaWebpage
    let media: [EngineMedia.Id: EngineMedia]
    var rtl: Bool
    let fitToWidth: Bool

    var mediaIndexCounter: Int
    var detailsIndexCounter: Int

    let toggledDetails: Set<Int>
    let computeRevealCharacterRects: Bool

    let codeSyntaxThemeKeys: [String: PlatformColor]
    let codeTextColor: PlatformColor?
    let collageMosaic: (([EngineMedia], CGFloat) -> [CGRect])?
    var mediaBleed: CGFloat
    let unsupportedStyle: (any InstantPageV2UnsupportedBandStyle)?
    var buttonsEnabled: Bool
    var refused = false

    mutating func appendMedia(_ value: EngineMedia, caption: InstantPageCaption, url: InstantPageUrlItem? = nil) -> InstantPageMedia {
        let index = mediaIndexCounter
        mediaIndexCounter += 1
        return InstantPageMedia(index: index, media: value._asMedia(), webpage: webpage, url: url, caption: caption.text, credit: caption.credit)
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
        setupInstantPageTextStyle(stack, theme: theme, attributes: attributes)
        return stack
    }
}

private func richRowsBlockCode(_ block: InstantPageBlock?) -> UInt8 {
    func credit(_ caption: InstantPageCaption) -> UInt8 {
        caption.credit != .empty && caption.credit != .plain("") ? 1 : 0
    }
    guard let block else { return 0 }
    switch block {
    case .unsupported: return 1
    case .heading: return 2
    case .paragraph: return 3
    case .thinking: return 4
    case .list: return 5
    case .details: return 6
    case .buttonRow: return 7
    case .anchor: return 8
    case .cover: return 9
    case .channelBanner: return 10
    case .relatedArticles: return 11
    case let .image(_, caption, _, _, _), let .video(_, caption, _, _, _),
         let .slideshow(_, caption), let .collage(_, caption):
        return 12 + credit(caption)
    case let .map(_, _, _, _, caption):
        return 14 + credit(caption)
    case let .document(_, caption), let .audio(_, caption):
        return 16 + credit(caption)
    default:
        return 18
    }
}

func instantPageV2Spacing(upper: InstantPageBlock?, lower: InstantPageBlock?, inListItem: Bool = false) -> CGFloat {
    var pair = (richRowsBlockCode(upper), richRowsBlockCode(lower))
    var value: Double = 0
    guard telegram_rich_rows_spacing(inListItem ? 1 : 0, &pair, 2, &value, MemoryLayout<Double>.stride) == TELEGRAM_RUST_DONE else {
        return 0
    }
    return CGFloat(value)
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
    draftBlockGroups: [TypingDraftBlockGroup] = [], stream: StreamBlocks? = nil
) -> InstantPageV2Layout? {
    var items: [InstantPageV2LaidOutItem] = []
    var request: [Double] = [Double(boundingWidth), Double(horizontalInset), context.fitToWidth ? 1 : 0]
    items.reserveCapacity(blocks.count)
    request.reserveCapacity(3 + 9 * blocks.count)
    var blockItemOffsets = [0]
    for block in blocks {
        let key = stream.map { _ in let e = EnginePostboxEncoder(); block.encode(e); return e.makeData() }
        if let stream, let key, stream.reuse(key, context: &context, items: &items, request: &request) {
            if !draftBlockGroups.isEmpty { blockItemOffsets.append(items.count) }
            continue
        }
        let start = request.count
        let localItems = layoutBlockV2(block, boundingWidth: boundingWidth, horizontalInset: horizontalInset,
                                       isCover: false, previousItems: items, context: &context)
        guard !context.refused else { return nil }
        var effectiveBlock = effectiveBlockV2(block, items: localItems)
        if case let .image(id, _, _, _, _) = effectiveBlock, case let .custom(custom)? = context.media[id], custom is InstantPageFormulaMedia {
            effectiveBlock = .formula(latex: "")
        }
        var pill: CGFloat = 0
        if case .pullQuote = block, case let .shape(shape, _) = localItems.first { pill = shape.frame.width }
        request.append(Double(richRowsBlockCode(effectiveBlock)))
        request.append(Double(localItems.count))
        request.append(Double(pill))
        for item in localItems {
            let f = item.frame
            var right = f.maxX, fit = 0.0
            switch (block, item) {
            case (_, .text(let text)): right = text.fittedMaxX
            case (.divider, .divider): fit = 1
            case (.preformatted, .codeBlock(let code)):
                fit = 2
                if let widest = code.textItem.lines.lazy.map({ $0.frame.width }).max() {
                    right = f.minX + code.inset.left + widest + code.inset.right
                }
            case (_, .formula(let formula)) where !formula.isScrollable: fit = 3
            default: break
            }
            request.append(Double(f.minX)); request.append(Double(f.minY))
            request.append(Double(f.width)); request.append(Double(f.height))
            request.append(Double(right)); request.append(fit)
            items.append(item)
        }
        if let key { stream?.blocks.append((key, localItems.map { $0.fresh(context.webpage) }, Array(request[start...]), context.mediaIndexCounter, context.detailsIndexCounter)) }
        if !draftBlockGroups.isEmpty { blockItemOffsets.append(items.count) }
    }
    let count = 3 + items.count * 3
    var answer = [Double](repeating: .nan, count: count)
    let bytes = request.count * MemoryLayout<Double>.stride
    guard telegram_rich_rows_spacing(3, &request, bytes, &answer, count * 8) == TELEGRAM_RUST_DONE,
          answer.allSatisfy(\.isFinite), let bottom = Int(exactly: answer[2]),
          items.isEmpty ? bottom == -1 : items.indices.contains(bottom) else { return nil }
    let contentSize = CGSize(width: answer[0], height: answer[1])
    for i in items.indices {
        let j = 3 + i * 3
        items[i] = items[i].offsetBy(CGPoint(x: answer[j], y: answer[j + 1]))
        if case var .codeBlock(code) = items[i] {
            code.frame.size.width = answer[j + 2]
            items[i] = .codeBlock(code)
        }
    }

    let draftGroupItems = draftBlockGroups.compactMap { group -> (TypingDraftBlockGroup, Range<Int>)? in
        guard group.blockRange.lowerBound >= 0, group.blockRange.upperBound < blockItemOffsets.count else {
            return nil
        }
        let items = blockItemOffsets[group.blockRange.lowerBound] ..< blockItemOffsets[group.blockRange.upperBound]
        return items.isEmpty ? nil : (group, items)
    }
    var result = InstantPageV2Layout(contentSize: contentSize, items: items, draftGroupItems: draftGroupItems, bottom: bottom)
    stream?.finish(&result)
    return result
}

private func layoutBlockV2(
    _ block: InstantPageBlock,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    isCover: Bool,
    previousItems: [InstantPageV2LaidOutItem],
    context: inout LayoutContextV2
) -> [InstantPageV2LaidOutItem] {
    func textItems(_ text: RichText, _ attributes: InstantPageTextAttributes) -> [InstantPageV2LaidOutItem] {
        return layoutStyledTextV2(
            text, styleStack: context.textStyleStack(attributes: attributes),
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
    case let .title(text), let .header(text): return textItems(text, context.theme.textCategories.header)
    case let .subtitle(text), let .subheader(text): return textItems(text, context.theme.textCategories.subheader)
    case let .kicker(text): return textItems(text, context.theme.textCategories.kicker)
    case let .footer(text): return textItems(text, context.theme.textCategories.caption)
    case let .paragraph(text): return textItems(text, context.theme.textCategories.paragraph)
    case let .heading(text, level):
        return textItems(text, context.theme.headingTextAttributes(level: level))
    case let .thinking(text):
        return layoutStyledTextV2(text, styleStack: context.textStyleStack(attributes: context.theme.textCategories.paragraph),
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
        var disclosure: InstantPageV2QuoteDisclosure?
        if collapsed == true {
            let index = context.detailsIndexCounter
            context.detailsIndexCounter += 1
            let expanded = context.toggledDetails.contains(index)
            disclosure = InstantPageV2QuoteDisclosure(index: index, isExpanded: expanded)
            if !expanded {
                context.detailsIndexCounter += detailsCountV2(in: blocks)
                let text = instantPageRichTextFromBlocks(blocks)
                var preview = context
                preview.buttonsEnabled = false
                return layoutBlockQuoteV2(.text(text.plainText.isEmpty ? .plain("…") : text, lineLimit: 3),
                                          caption: .empty, boundingWidth: boundingWidth, horizontalInset: horizontalInset,
                                          context: &preview, disclosure: disclosure)
            }
        }
        return layoutBlockQuoteV2(BlockQuoteBody(blocks), caption: caption,
                                  boundingWidth: boundingWidth, horizontalInset: horizontalInset,
                                  context: &context, disclosure: disclosure)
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
                                 horizontalInset: horizontalInset, context: context)

    case let .image(id, caption, _, _, _), let .video(id, caption, _, _, _):
        if case .image = block, case let .custom(custom)? = context.media[id], let formula = custom as? InstantPageFormulaMedia {
            return layoutFormulaV2(latex: formula.latex, boundingWidth: boundingWidth, horizontalInset: horizontalInset,
                                   context: context, raster: formula)
        }
        guard let visual = VisualMediaBlock(block, media: context.media), let size = visual.dimensions else {
            return layoutUnsupportedV2(caption: caption, boundingWidth: boundingWidth, horizontalInset: horizontalInset, context: context)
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
        let media = context.appendMedia(.geo(map), caption: caption)
        return layoutTypedMediaWithCaptionV2(
            produceItem: { .mediaMap(.init(frame: $0, cornerRadius: $1, media: media, isFile: false, spoiler: false)) },
            naturalSize: naturalSize, caption: caption, isCover: false, cornerRadius: 8.0,
            boundingWidth: boundingWidth, horizontalInset: horizontalInset, bleed: true, context: &context)

    case let .audio(id, caption), let .document(id, caption):
        if case let .file(file)? = context.media[id] {
            let isFile: Bool
            if case .document = block { isFile = true } else { isFile = false }
            let media = context.appendMedia(.file(file), caption: caption)
            return layoutTypedMediaWithCaptionV2(
                produceItem: { .mediaVideo(.init(frame: $0, cornerRadius: $1, media: media, isFile: isFile, spoiler: false)) },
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
        return layoutUnsupportedV2(caption: nil, boundingWidth: boundingWidth, horizontalInset: horizontalInset, context: context)
    }
}

private final class StreamBlocks {
    static let cache: NSCache<NSNumber, StreamBlocks> = { let c = NSCache<NSNumber, StreamBlocks>(); c.countLimit = 8; return c }()
    let id: NSNumber, owner: AnyObject, dimensions: [CGFloat], context: LayoutContextV2
    var blocks: [(key: Data, items: [InstantPageV2LaidOutItem], geometry: [Double], media: Int, details: Int)] = []
    var prior: StreamBlocks?, costs: InstantPageV2RevealCostMap?, kept = 0, reused = 0

    init(_ key: Int64?, _ owner: AnyObject, _ width: CGFloat, _ inset: CGFloat, _ c: LayoutContextV2) {
        id = NSNumber(value: key ?? -1)
        self.owner = owner
        context = c
        let font = InstantPageTextLineMetrics(styleStack: c.textStyleStack(attributes: c.theme.textCategories.paragraph))?.font
        dimensions = [width, inset, System.backingScale, c.mediaBleed, font?.ascender ?? 0, font?.descender ?? 0]
        if let old = Self.cache.object(forKey: id), old.owner === owner, old.dimensions == dimensions,
           old.context.theme.quoteAccentColor == c.theme.quoteAccentColor, old.context.rtl == c.rtl, old.context.media == c.media,
           old.context.codeSyntaxThemeKeys == c.codeSyntaxThemeKeys, old.context.codeTextColor == c.codeTextColor,
           old.context.computeRevealCharacterRects == c.computeRevealCharacterRects, old.context.buttonsEnabled == c.buttonsEnabled,
           old.context.toggledDetails == c.toggledDetails { prior = old }
    }

    func reuse(_ key: Data, context: inout LayoutContextV2, items: inout [InstantPageV2LaidOutItem], request: inout [Double]) -> Bool {
        guard let prior, reused == blocks.count, reused < prior.blocks.count, prior.blocks[reused].key == key else { return false }
        let block = prior.blocks[reused]
        blocks.append(block)
        items += block.items.map { $0.fresh(context.webpage) }
        request += block.geometry
        (context.mediaIndexCounter, context.detailsIndexCounter) = (block.media, block.details)
        reused += 1
        kept = items.count
        return true
    }

    func finish(_ layout: inout InstantPageV2Layout) {
        if context.computeRevealCharacterRects { costs = layout.measuredCosts(prior?.costs, kept: kept) }
        prior = nil
        layout.streamCosts = costs
        layout.reusedBlocks = reused
        if costs != nil || !context.computeRevealCharacterRects { Self.cache.setObject(self, forKey: id) }
    }
}

private extension InstantPageTextItem {
    func fresh() -> InstantPageTextItem {
        let copy = InstantPageTextItem(frame: frame, text: text, label: label, alignment: alignment, lines: lines.map {
            InstantPageTextLine(line: $0.line, range: $0.range, frame: $0.frame, strikethroughItems: $0.strikethroughItems,
                markedItems: $0.markedItems, imageItems: $0.imageItems, formulaItems: $0.formulaItems, buttonItems: $0.buttonItems,
                spoilerItems: $0.spoilerItems, emojiItems: $0.emojiItems, isRTL: $0.isRTL, characterRects: $0.characterRects)
        }, anchors: anchors, containsRTL: containsRTL)
        copy.codeHighlight = codeHighlight
        return copy
    }
}

private extension InstantPageV2LaidOutItem {
    func fresh(_ page: TelegramMediaWebpage) -> Self {
        func nested(_ layout: InstantPageV2Layout) -> InstantPageV2Layout {
            .init(contentSize: layout.contentSize, items: layout.items.map { $0.fresh(page) }, draftGroupItems: layout.draftGroupItems, bottom: layout.bottom)
        }
        func media(_ m: InstantPageMedia) -> InstantPageMedia {
            .init(index: m.index, media: m.media, webpage: page, url: m.url, caption: m.caption, credit: m.credit)
        }
        switch self {
        case var .text(v): v.textItem = v.textItem.fresh(); return .text(v)
        case var .codeBlock(v): v.textItem = v.textItem.fresh(); return .codeBlock(v)
        case var .details(v): v.titleTextItem = v.titleTextItem.fresh(); v.innerLayout = v.innerLayout.map(nested); return .details(v)
        case var .table(v):
            v.titleSubLayout = v.titleSubLayout.map(nested)
            v.cells = v.cells.map { .init(frame: $0.frame, backgroundColor: $0.backgroundColor, subLayout: $0.subLayout.map(nested)) }
            return .table(v)
        case var .mediaImage(v): v.media = media(v.media); return .mediaImage(v)
        case var .mediaMap(v): v.media = media(v.media); return .mediaMap(v)
        case var .mediaVideo(v): v.media = media(v.media); return .mediaVideo(v)
        case var .mediaPlaceholder(v): v.slideshowMedias = v.slideshowMedias.map(media); return .mediaPlaceholder(v)
        default: return self
        }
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
    guard let item = context.layoutText(spans, boundingWidth: width, offset: CGPoint(x: horizontalInset, y: 0), lineMetrics: lineMetrics).0 else { return [] }
    return [.text(InstantPageV2TextItem(frame: item.frame, textItem: item, isThinking: isThinking))]
}

public let instantPageBlockButtonHeightV2: CGFloat = 32.0
private let instantPageBlockButtonMinimumHorizontalPaddingV2: CGFloat = 6.0

public func instantPageBlockButtonMeasureV2(
    button: InstantPageButton,
    pillWidth: CGFloat,
    theme: InstantPageTheme,
    buttonsEnabled: Bool = true,
    media: [EngineMedia.Id: EngineMedia] = [:]
) -> (attachment: InstantPageInlineButtonAttachment, extraSideInset: CGFloat) {
    let stack = InstantPageTextStyleStack(buttonsEnabled: buttonsEnabled, media: media)
    setupInstantPageTextStyle(stack, theme: theme, attributes: theme.textCategories.paragraph)
    stack.push(.fontSize(instantPageBlockButtonFontSize))
    stack.push(.semibold)
    let labelString = instantPageText(button.text, styleStack: stack)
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

private func layoutButtonRowV2(
    _ buttons: [InstantPageButton],
    alignment: InstantPageButtonRowAlignment,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    context: LayoutContextV2
) -> [InstantPageV2LaidOutItem] {
    let availableWidth = boundingWidth - horizontalInset * 2.0
    guard !buttons.isEmpty, availableWidth > 0.0 else {
        return []
    }

    var output = [Double](repeating: 0, count: 1 + buttons.count * 4)
    let outputSize = output.count * MemoryLayout<Double>.stride
    let measured: [InstantPageInlineButtonAttachment]?
    if alignment == .justify {
        var input = (Double(buttons.count), Double(availableWidth), Double(horizontalInset), context.rtl ? 1.0 : 0.0)
        guard telegram_rich_rows_justified_buttons(
            0, &input, MemoryLayout.stride(ofValue: input),
            &output, outputSize
        ) == TELEGRAM_RUST_DONE else {
            return []
        }
        measured = nil
    } else {
        var input = [Double(alignment.rawValue), Double(availableWidth), Double(horizontalInset), context.rtl ? 1.0 : 0.0]
        input.reserveCapacity(4 + buttons.count)
        measured = buttons.map { button in
            let (attachment, extraInset) = instantPageBlockButtonMeasureV2(
                button: button, pillWidth: availableWidth, theme: context.theme, buttonsEnabled: context.buttonsEnabled, media: context.media)
            input.append(Double(attachment.size.width + extraInset * 2.0))
            return attachment
        }
        guard telegram_rich_rows_hugging_buttons(
            0, input, input.count * MemoryLayout<Double>.stride,
            &output, outputSize
        ) == TELEGRAM_RUST_DONE else {
            return []
        }
    }

    let entries = buttons.indices.map { index -> (attachment: InstantPageInlineButtonAttachment, frame: CGRect) in
        let base = 1 + index * 4
        let frame = CGRect(x: output[base], y: output[base + 1], width: output[base + 2], height: output[base + 3])
        let attachment = measured?[index] ?? instantPageBlockButtonMeasureV2(
            button: buttons[index], pillWidth: frame.width, theme: context.theme, buttonsEnabled: context.buttonsEnabled, media: context.media).attachment
        return (attachment, frame)
    }
    return [.buttonRow(InstantPageV2ButtonRowItem(
        frame: CGRect(x: 0.0, y: 0.0, width: boundingWidth, height: output[0]),
        buttons: entries
    ))]
}

private func layoutAuthorDateV2(
    author: RichText,
    date: Int32,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    previousItems: [InstantPageV2LaidOutItem],
    context: inout LayoutContextV2
) -> [InstantPageV2LaidOutItem] {
    let styleStack = context.textStyleStack(attributes: context.theme.textCategories.caption)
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

private func layoutUnsupportedV2(caption: InstantPageCaption?, boundingWidth: CGFloat, horizontalInset: CGFloat, context: LayoutContextV2) -> [InstantPageV2LaidOutItem] {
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
    var items: [InstantPageV2LaidOutItem] = [.unsupported(.init(frame: frame, layout: layout))]
    appendCaptionAndCreditV2(caption, to: &items, offset: frame.maxY,
                             boundingWidth: boundingWidth, horizontalInset: horizontalInset, context: context)
    return items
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
    return [.divider(InstantPageColoredRect(frame: frame, color: context.theme.separatorColor))]
}

private func applyCodeSyntaxV2(to spans: InstantPageText, language: String?, theme: InstantPageTheme, themeKeys: [String: PlatformColor], baseTextColor: PlatformColor? = nil) -> InstantPageText? {
    guard let language, !language.isEmpty else { return nil }
    let textValue = spans.string
    guard !textValue.isEmpty else { return nil }

    let attributes = theme.textCategories.paragraph
    let baseColor = baseTextColor ?? attributes.color
    let linkColor = theme.linkColor
    let markerColor = theme.markerColor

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

    return CodeSyntax.cachedSyntax(code: textValue, language: language.lowercased(), theme: SyntaxterTheme(colors: highlightColors)).flatMap(spans.highlighting)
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

    let styleStack = context.textStyleStack(attributes: context.theme.textCategories.paragraph)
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
    textItem.frame.origin = CGPoint(x: lineInset, y: headerHeight + topPad)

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

    let textStack = context.textStyleStack(attributes: context.theme.textCategories.paragraph)
    textStack.push(.fontSize(15.0))
    textStack.push(.lineSpacingFactor(1.0))
    textStack.push(.italic)
    let textLineMetrics = InstantPageTextLineMetrics(styleStack: textStack)
    let bodySpans = instantPageText(text, styleStack: textStack)

    let captionStack = context.textStyleStack(attributes: context.theme.textCategories.caption)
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
    let pill = InstantPageColoredRect(
        frame: CGRect(x: pillX, y: 0.0, width: pillWidth, height: contentHeight),
        color: accent.withAlphaComponent(0.10)
    )
    items.insert(.shape(pill, cornerRadius: 6.0), at: 0)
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
    let stack = context.textStyleStack(attributes: context.theme.textCategories.caption)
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
        case let .text(text, _): return text.plainText.unicodeScalars.contains(where: instantPageRTLScalar)
        case let .blocks(blocks): return instantPageRichTextFromBlocks(blocks).plainText.unicodeScalars.contains(where: instantPageRTLScalar)
        }
    }
}

private func layoutBlockQuoteV2(
    _ body: BlockQuoteBody,
    caption: RichText,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    context: inout LayoutContextV2,
    disclosure: InstantPageV2QuoteDisclosure?
) -> [InstantPageV2LaidOutItem] {
    let rtl = body.containsRTL
    let leadingInset: CGFloat = 9.0
    let trailingInset: CGFloat = disclosure == nil ? 16.0 : 26.0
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
        let stack = context.textStyleStack(attributes: context.theme.textCategories.paragraph)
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
        if disclosure != nil { height = max(height, 24.0) }
        let frame = CGRect(x: horizontalInset, y: 0, width: boundingWidth - horizontalInset * 2.0, height: height)
        items.insert(.blockQuoteDecoration(.init(frame: frame, color: context.theme.quoteAccentColor,
                                                 backgroundCornerRadius: 6, barWidth: 3, drawsIcon: true, rtl: rtl, disclosure: disclosure)), at: 0)
    }
    return items
}

private func instantPageRTLScalar(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x1_0800...0x1_0FFF, 0x1_E800...0x1_EFFF: true
    default: false
    }
}

private func firstStrongRTL(_ text: RichText) -> Bool? {
    text.plainText.unicodeScalars.first(where: { $0.properties.isAlphabetic }).map(instantPageRTLScalar)
}

private func instantPageFirstStrongDirectionIsRTL(in blocks: [InstantPageBlock]) -> Bool? {
    for block in blocks {
        let direction: Bool?
        switch block {
        case let .title(text), let .subtitle(text), let .header(text), let .subheader(text),
             let .paragraph(text), let .footer(text), let .kicker(text), let .thinking(text),
             let .heading(text, _), let .preformatted(text, _), let .authorDate(text, _),
             let .relatedArticles(text, _):
            direction = firstStrongRTL(text)
        case let .blockQuote(children, caption, _):
            direction = instantPageFirstStrongDirectionIsRTL(in: children) ?? firstStrongRTL(caption)
        case let .pullQuote(text, caption):
            direction = firstStrongRTL(text) ?? firstStrongRTL(caption)
        case let .details(title, children, _):
            direction = firstStrongRTL(title) ?? instantPageFirstStrongDirectionIsRTL(in: children)
        case let .list(items, _):
            direction = instantPageFirstStrongDirectionIsRTL(in: items)
        case let .cover(child):
            direction = instantPageFirstStrongDirectionIsRTL(in: [child])
        case let .table(title, rows, _, _, _):
            if let rtl = firstStrongRTL(title) { return rtl }
            for row in rows {
                for cell in row.cells {
                    if let text = cell.text, let rtl = firstStrongRTL(text) { return rtl }
                }
            }
            continue
        case let .image(_, caption, _, _, _), let .video(_, caption, _, _, _), let .audio(_, caption),
             let .document(_, caption), let .map(_, _, _, _, caption), let .webEmbed(_, _, _, caption, _, _, _):
            direction = firstStrongRTL(caption.text) ?? firstStrongRTL(caption.credit)
        case let .collage(children, caption), let .slideshow(children, caption), let .postEmbed(_, _, _, _, _, children, caption):
            direction = instantPageFirstStrongDirectionIsRTL(in: children) ?? firstStrongRTL(caption.text) ?? firstStrongRTL(caption.credit)
        default:
            direction = nil
        }
        if let direction {
            return direction
        }
    }
    return nil
}

private func instantPageFirstStrongDirectionIsRTL(in items: [InstantPageListItem]) -> Bool? {
    for item in items {
        let content = item.contents
        if let rtl = firstStrongRTL(content.text) ?? instantPageFirstStrongDirectionIsRTL(in: content.blocks) { return rtl }
    }
    return nil
}

private extension InstantPageListItem {
    var contents: (text: RichText, blocks: [InstantPageBlock], number: String?, checked: Bool?) {
        switch self {
        case let .text(text, number, checked): return (text, [], number, checked)
        case let .blocks(blocks, number, checked): return (.plain(""), blocks, number, checked)
        case .unknown: return (.plain(""), [], nil, nil)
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

    let indexStack = context.textStyleStack(attributes: context.theme.textCategories.paragraph)
    let indexLineMetrics = InstantPageTextLineMetrics(styleStack: indexStack)
    let markerColumnMinimumWidth: CGFloat = 22.0
    let markerSkip: CGFloat = 8.0
    let bulletSize: CGFloat = 4.0
    let checklistMarkerSize: CGFloat = 18.0
    var markerWidth = markerColumnMinimumWidth
    var labels: [(text: String, width: CGFloat)?] = []
    if ordered {
        let explicitNumbers = listItems.map { item -> String? in
            guard let number = item.contents.number, !number.isEmpty,
                  number != markdownTaskListCheckedNumber, number != markdownTaskListUncheckedNumber else { return nil }
            return number
        }
        let hasExplicitNumbers = explicitNumbers.contains { $0 != nil }
        labels.reserveCapacity(explicitNumbers.count)
        var blankLabel: (text: String, width: CGFloat)?
        for (index, number) in explicitNumbers.enumerated() {
            let value = hasExplicitNumbers ? (number.map { "\($0)." } ?? " ") : "\(index + 1)."
            if value == " ", let blankLabel {
                labels.append(blankLabel)
                continue
            }
            let item = layoutTextItemWithString(
                instantPageText(.plain(value), styleStack: indexStack),
                boundingWidth: boundingWidth - horizontalInset * 2.0, offset: .zero,
                fitToWidth: context.fitToWidth, trueLineBox: true, lineMetrics: indexLineMetrics
            ).0
            let firstWidth = item?.lines.first?.frame.width
            let label = item.map { (text: $0.text.string, width: firstWidth ?? $0.frame.width) }
            if value == " " { blankLabel = label }
            labels.append(label)
            markerWidth = max(markerWidth, firstWidth ?? 0.0)
        }
    }

    let rtl = context.rtl || (instantPageFirstStrongDirectionIsRTL(in: listItems) ?? false)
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

        let (textValue, nestedBlocks, number, itemChecked) = listItem.contents
        let taskChecked: Bool?
        switch (itemChecked, number) {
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
                let spacing = subLocalMaxY <= 0.0 ? 0.0 : instantPageV2Spacing(upper: previousSubBlock, lower: effectiveSubBlock, inListItem: true)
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
        } else if ordered, let label = labels[i] {
            marker = (.number(label.text),
                      rtl ? boundingWidth - horizontalInset - markerWidth : horizontalInset + (markerWidth - label.width),
                      label.width, 20.0)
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
    raster: InstantPageFormulaMedia? = nil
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
        return layoutStyledTextV2(.plain(latex), styleStack: context.textStyleStack(attributes: context.theme.textCategories.paragraph),
                                  boundingWidth: boundingWidth, horizontalInset: horizontalInset,
                                  context: context)
    }

    let availableWidth = boundingWidth - horizontalInset * 2.0
    let renderedSize = attachment.rendered.size

    let scrolls = renderedSize.width > availableWidth
    var frame = CGRect(origin: CGPoint(x: horizontalInset, y: 0.0), size: renderedSize)
    var imageFrame = CGRect(origin: .zero, size: renderedSize)
    var contentSize = renderedSize
    if scrolls {
        frame.origin.x = 0.0
        frame.size.width = boundingWidth
        imageFrame.origin.x = horizontalInset
        contentSize.width += horizontalInset * 2.0
    }
    return [.formula(InstantPageV2FormulaItem(
        frame: frame,
        attachment: attachment,
        isScrollable: scrolls,
        imageFrame: imageFrame,
        scrollContentSize: contentSize
    ))]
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
            return items.flatMap { $0.contents.blocks }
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

    let titleStyleStack = context.textStyleStack(attributes: context.theme.textCategories.paragraph)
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
        guard let layout = layoutBlockSequenceV2(blocks, boundingWidth: boundingWidth, horizontalInset: horizontalInset, context: &context) else {
            context.refused = true
            return []
        }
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

private let v2TableMinimumTextWidth: Int = 84
private let v2TableCaptionSkip: CGFloat = 6.0
public let v2TableScrollerHeight: CGFloat = 20.0
private let v2TableNaturalMeasureWidth: CGFloat = 65535.0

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
    guard !unclampedRows.isEmpty, let placed = InstantPagePlacedTable(unclampedRows) else { return [] }

    let insets = instantPageTableCellInsets
    let cellInsets = compact
        ? PlatformEdgeInsets(top: insets.top / 2.0, left: insets.left / 2.0, bottom: insets.bottom / 2.0, right: insets.right / 2.0)
        : insets

    let styleStack = context.textStyleStack(attributes: context.theme.textCategories.paragraph)
    let lineMetrics = InstantPageTextLineMetrics(styleStack: styleStack)

    let borderWidth = bordered ? instantPageTableBorderWidth : 0.0
    let totalCellPadding = cellInsets.left + cellInsets.right
    let border = Int64(borderWidth)
    let paddingWidth = Int(totalCellPadding)
    let spaceWidth = Int(ceil(
        instantPageText(.plain(" "), styleStack: styleStack).label.size.width
    ))

    let flatCells = unclampedRows.flatMap(\.cells)
    let columnCount = placed.columnCount
    let emptyMinimum = Int64(paddingWidth + max(spaceWidth, 1))
    var cellWidths = [Int64(columnCount), emptyMinimum, Int64(floor(boundingWidth)), border]
    for (index, cell) in flatCells.enumerated() {
        let p = placed.cells[index]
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
                cellWidths.append(Int64(p.rows.lowerBound))
                cellWidths.append(Int64(p.columns.lowerBound))
                cellWidths.append(Int64(p.columns.upperBound))
                cellWidths.append(Int64(min(naturalWidth, minimumTextWidth) + paddingWidth))
                cellWidths.append(Int64(naturalWidth + paddingWidth))
            }
        }
    }

    var columnWidths = [Int64](repeating: 0, count: columnCount)
    if columnCount > 0, telegram_rich_rows_column_widths(
        0, cellWidths, cellWidths.count * MemoryLayout<Int64>.stride,
        &columnWidths, columnWidths.count * MemoryLayout<Int64>.stride
    ) != TELEGRAM_RUST_DONE {
        columnWidths = [Int64](repeating: emptyMinimum, count: columnCount)
    }

    var subLayouts: [InstantPageV2Layout?] = []
    subLayouts.reserveCapacity(flatCells.count)
    var input = [1.0, Double(borderWidth), Double(columnCount)]
    let widthsStart = input.count
    input.reserveCapacity(input.count + columnCount + flatCells.count)
    var total = border
    for width in columnWidths {
        let extent = width + border
        total += extent
        input.append(Double(extent))
    }
    let totalWidth = columnCount == 0 ? boundingWidth : CGFloat(total)
    for (index, cell) in flatCells.enumerated() {
        let width = placed.spanWidth(input, widthsStart: widthsStart, columns: placed.cells[index].columns) - borderWidth - totalCellPadding
        let subLayout: InstantPageV2Layout?
        if let text = cell.text, width > 0.0 {
            let items = layoutStyledTextV2(text, styleStack: styleStack, boundingWidth: width,
                                          horizontalInset: 0.0, context: context, isInsideTableCell: true)
            let maxX = items.first?.text?.fittedMaxX ?? 0.0
            let contentWidth = context.fitToWidth ? min(width, max(0.0, ceil(maxX))) : width
            let height = max(0.0, items.first?.frame.maxY ?? 0.0)
            subLayout = InstantPageV2Layout(contentSize: CGSize(width: contentWidth, height: height), items: items)
        } else {
            subLayout = nil
        }
        subLayouts.append(subLayout)
        input.append(subLayout.map { Double(ceil($0.contentSize.height) + cellInsets.top + cellInsets.bottom) } ?? .nan)
    }

    let fieldsPerCell = 5
    guard let layout = placed.layout(input, fieldsPerCell: fieldsPerCell) else {
        return []
    }
    let totalHeight = CGFloat(layout[0])

    var finalizedCells: [InstantPageV2TableCell] = []
    finalizedCells.reserveCapacity(flatCells.count)
    let tableHeaderColor = context.theme.tableHeaderColor
    for base in stride(from: 1, to: layout.count, by: fieldsPerCell) {
        let i = Int(layout[base])
        let cell = flatCells[i]
        let finalFrame = CGRect(x: layout[base + 1], y: layout[base + 2], width: layout[base + 3], height: layout[base + 4])
        let height = finalFrame.height
        var subLayout = subLayouts[i]
        if var sl = subLayout {
            let textHeight = sl.contentSize.height
            let vertOffset: CGFloat
            switch cell.verticalAlignment {
            case .top:
                vertOffset = cellInsets.top
            case .middle:
                vertOffset = max(cellInsets.top, (height - textHeight) / 2.0)
            case .bottom:
                vertOffset = max(cellInsets.top, height - textHeight - cellInsets.bottom)
            }
            let horizOffset: CGFloat
            switch cell.alignment {
            case .left:
                horizOffset = borderWidth + cellInsets.left
            case .center:
                horizOffset = borderWidth + (finalFrame.width - borderWidth - sl.contentSize.width) / 2.0
            case .right:
                horizOffset = finalFrame.width - sl.contentSize.width - cellInsets.right
            }
            let delta = CGPoint(x: horizOffset, y: vertOffset)
            let translatedItems = sl.items.map { $0.offsetBy(delta) }
            sl = InstantPageV2Layout(contentSize: sl.contentSize, items: translatedItems)
            subLayout = sl
        }
        let filled = cell.header || (striped && placed.cells[i].rows.lowerBound.isMultiple(of: 2))
        finalizedCells.append(InstantPageV2TableCell(
            frame: finalFrame,
            backgroundColor: filled ? tableHeaderColor : nil,
            subLayout: subLayout
        ))
    }

    var horizontalLines: [CGRect] = []
    var verticalLines: [CGRect] = []
    if bordered {
        let lineWidth = borderWidth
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
    let outerInset = borderWidth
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
                items: [.text(InstantPageV2TextItem(frame: titleItem.frame, textItem: titleItem))]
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

private func appendCaptionAndCreditV2(
    _ caption: InstantPageCaption?,
    to items: inout [InstantPageV2LaidOutItem],
    offset: CGFloat,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    context: LayoutContextV2,
    isCover: Bool = false
) {
    guard let caption else { return }
    var y = offset
    var totalHeight: CGFloat = 0.0
    let width = boundingWidth - horizontalInset * 2.0

    func append(_ text: RichText, attributes: InstantPageTextAttributes, alignment: LoomTextAlignment, gap: CGFloat) -> Bool? {
        if case .empty = text { return nil }
        y += gap
        totalHeight += gap
        let stack = context.textStyleStack(attributes: attributes)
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

    let rtl = append(caption.text, attributes: context.theme.textCategories.caption, alignment: .natural, gap: 7.0) ?? context.rtl
    _ = append(caption.credit, attributes: context.theme.textCategories.credit, alignment: rtl ? .trailing : .natural, gap: caption.text == .empty ? 7.0 : 10.0)
    if isCover && totalHeight > 0.0, case var .text(lastText) = items.last {
        lastText.frame.size.height += 14.0
        items[items.count - 1] = .text(lastText)
    }
}

private func layoutTypedMediaWithCaptionV2(
    produceItem: (CGRect, CGFloat) -> InstantPageV2LaidOutItem,
    naturalSize: CGSize,
    caption: InstantPageCaption?,
    isCover: Bool,
    cornerRadius: CGFloat,
    boundingWidth: CGFloat,
    horizontalInset: CGFloat,
    bleed: Bool = false,
    capHeight: Bool = false,
    alignToInset: Bool = false,
    context: inout LayoutContextV2
) -> [InstantPageV2LaidOutItem] {
    let compact = alignToInset || (context.fitToWidth && context.unsupportedStyle != nil)
    var input = (
        Double(naturalSize.width), Double(naturalSize.height),
        Double(boundingWidth - horizontalInset * 2), Double(horizontalInset),
        Double(bleed ? context.mediaBleed : 0), capHeight ? 1.0 : 0.0,
        compact ? 1.0 : 0.0, Double(cornerRadius)
    )
    var media = (x: 0.0, width: 0.0, height: 0.0, radius: 0.0)
    guard telegram_rich_rows_spacing(2, &input, 8 * MemoryLayout<Double>.stride,
                                     &media, 4 * MemoryLayout<Double>.stride) == TELEGRAM_RUST_DONE else { return [] }
    let frame = CGRect(x: media.x, y: 0, width: media.width, height: media.height)
    var result = [produceItem(frame, CGFloat(media.radius))]
    appendCaptionAndCreditV2(caption, to: &result, offset: CGFloat(media.height),
                             boundingWidth: boundingWidth, horizontalInset: horizontalInset, context: context, isCover: isCover)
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
        return layoutUnsupportedV2(caption: caption, boundingWidth: boundingWidth, horizontalInset: horizontalInset, context: context)
    }
    return layoutTypedMediaWithCaptionV2(
        produceItem: { .mediaPlaceholder(.init(frame: $0, cornerRadius: $1)) },
        naturalSize: CGSize(width: boundingWidth, height: height), caption: caption, isCover: false,
        cornerRadius: radius, boundingWidth: boundingWidth, horizontalInset: horizontalInset,
        alignToInset: true, context: &context
    )
}

private struct VisualMediaBlock {
    let value: EngineMedia
    let caption: InstantPageCaption
    let url: InstantPageUrlItem?
    let spoiler: Bool
    let isVideo: Bool

    init?(_ block: InstantPageBlock, media: [EngineMedia.Id: EngineMedia]) {
        switch block {
        case let .image(id, caption, url, webpageId, spoiler):
            guard case let .image(image)? = media[id] else { return nil }
            value = .image(image)
            self.caption = caption
            self.url = url.map { InstantPageUrlItem(url: $0, webpageId: webpageId) }
            self.spoiler = spoiler
            isVideo = false
        case let .video(id, caption, _, _, spoiler):
            guard case let .file(file)? = media[id] else { return nil }
            value = .file(file)
            self.caption = caption
            url = nil
            self.spoiler = spoiler
            isVideo = true
        default:
            return nil
        }
    }

    var dimensions: CGSize? {
        if case let .image(image) = value {
            return largestImageRepresentation(image.representations)?.dimensions.size
        }
        guard case let .file(file) = value else { return nil }
        return file.dimensions?.size
    }

    func item(frame: CGRect, cornerRadius: CGFloat, media: InstantPageMedia) -> InstantPageV2LaidOutItem {
        let item = InstantPageV2MediaItem(frame: frame, cornerRadius: cornerRadius, media: media, isFile: false, spoiler: spoiler)
        return isVideo ? .mediaVideo(item) : .mediaImage(item)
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
    var items = zip(mediaBlocks, frames).map { entry, frame in
        maxY = max(maxY, frame.maxY)
        let media = context.appendMedia(entry.value, caption: entry.caption, url: entry.url)
        return entry.item(frame: frame, cornerRadius: 0.0, media: media)
    }
    appendCaptionAndCreditV2(caption, to: &items, offset: maxY,
                             boundingWidth: boundingWidth, horizontalInset: horizontalInset, context: context)
    return items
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
    var items: [InstantPageV2LaidOutItem] = [.mediaPlaceholder(.init(frame: frame, cornerRadius: slideshowCorner, slideshowMedias: medias))]
    appendCaptionAndCreditV2(caption, to: &items, offset: height,
                             boundingWidth: boundingWidth, horizontalInset: horizontalInset, context: context)
    return items
}

public func setupInstantPageTextStyle(_ stack: InstantPageTextStyleStack, theme: InstantPageTheme, attributes: InstantPageTextAttributes) {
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
}
