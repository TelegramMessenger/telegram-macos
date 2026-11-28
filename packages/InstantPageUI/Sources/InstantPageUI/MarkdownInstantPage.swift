import ImageDecodeXPC
import Foundation
import Cocoa
import SwiftSignalKit
import DocumentXPC
import Postbox
import TelegramCore
import TelegramMediaResources
import TelegramTheme
import TelegramUtils
import TelegramContext
import MessageTextUtils

private let markdownPresentationIntentAttribute = NSAttributedString.Key("NSPresentationIntent")
private let markdownInlinePresentationIntentAttribute = NSAttributedString.Key("NSInlinePresentationIntent")
private let markdownLinkAttribute = NSAttributedString.Key("NSLink")
private let markdownImageURLAttribute = NSAttributedString.Key("NSImageURL")
private let markdownAlternateDescriptionAttribute = NSAttributedString.Key("NSAlternateDescription")

@available(macOS 12.0, *)
private let markdownSoftBreakInlineIntent = InlinePresentationIntent(rawValue: 1 << 6)
@available(macOS 12.0, *)
private let markdownHardBreakInlineIntent = InlinePresentationIntent(rawValue: 1 << 7)
@available(macOS 12.0, *)
private let markdownInlineHTMLInlineIntent = InlinePresentationIntent(rawValue: 1 << 8)

private let markdownDefaultBlockImageDimensions = PixelDimensions(width: 1200, height: 900)
private let markdownDefaultInlineImageDimensions = PixelDimensions(width: 18, height: 18)
private let markdownFormulaPlaceholderRegex = try! NSRegularExpression(pattern: #"TGMDMATH\d+TGMD"#)

private struct MarkdownSafetyLimits {
    public let maxFileSize = 2_097_152
    public let maxLineLength = 32_768
    public let maxBlockquoteDepth = 64
    public let maxListIndent = 96
    public let maxRawHTMLTagCount = 8_000
    public let maxRawHTMLNestingDepth = 64
    public let maxAttributedStringLength = 400_000
    public let maxAttributeRuns = 20_000
    public let maxPresentationIntentDepth = 128
    public let maxIntentNodes = 10_000
    public let maxEmittedBlocks = 5_000
    public let maxTableColumns = 32
    public let maxTableCells = 2_000
    public let maxMediaItems = 100
    public let maxInlineHTMLStyleDepth = 32
    public let maxDataImageBytes = 2_097_152
    public let maxDataImagePixelCount = 12_000_000
    public let maxFormulas = 200
    public let maxFormulaSourceCharacters = 20_000
    public let maxInlineFormulaLength = 256
    public let maxBlockFormulaLength = 4_096
}

private let markdownSafetyLimits = MarkdownSafetyLimits()

private final class MarkdownConversionBudget {
    public let limits: MarkdownSafetyLimits

    public private(set) var isExceeded = false

    private var attributeRunCount = 0
    private var intentNodeCount = 0
    private var tableCellCount = 0
    private var mediaItemCount = 0

    public init(limits: MarkdownSafetyLimits) {
        self.limits = limits
    }

    @discardableResult
    public func fail() -> Bool {
        self.isExceeded = true
        return false
    }

    @discardableResult
    public func registerAttributedStringLength(_ length: Int) -> Bool {
        guard length <= self.limits.maxAttributedStringLength else {
            return self.fail()
        }
        return true
    }

    @discardableResult
    public func registerAttributeRun() -> Bool {
        self.attributeRunCount += 1
        guard self.attributeRunCount <= self.limits.maxAttributeRuns else {
            return self.fail()
        }
        return true
    }

    @discardableResult
    public func registerPresentationIntentDepth(_ depth: Int) -> Bool {
        guard depth <= self.limits.maxPresentationIntentDepth else {
            return self.fail()
        }
        return true
    }

    @discardableResult
    public func registerIntentNode() -> Bool {
        self.intentNodeCount += 1
        guard self.intentNodeCount <= self.limits.maxIntentNodes else {
            return self.fail()
        }
        return true
    }

    @discardableResult
    public func registerBlockDepth(_ depth: Int) -> Bool {
        guard depth <= self.limits.maxPresentationIntentDepth else {
            return self.fail()
        }
        return true
    }

    @discardableResult
    public func registerTableColumns(_ count: Int) -> Bool {
        guard count <= self.limits.maxTableColumns else {
            return self.fail()
        }
        return true
    }

    @discardableResult
    public func registerTableCells(_ count: Int) -> Bool {
        self.tableCellCount += count
        guard self.tableCellCount <= self.limits.maxTableCells else {
            return self.fail()
        }
        return true
    }

    @discardableResult
    public func registerMediaItem() -> Bool {
        self.mediaItemCount += 1
        guard self.mediaItemCount <= self.limits.maxMediaItems else {
            return self.fail()
        }
        return true
    }

    @discardableResult
    public func registerInlineHTMLStyleDepth(_ depth: Int) -> Bool {
        guard depth <= self.limits.maxInlineHTMLStyleDepth else {
            return self.fail()
        }
        return true
    }

    @discardableResult
    public func validateFinalBlocks(_ blocks: [InstantPageBlock]) -> Bool {
        var count = 0
        return self.validate(blocks: blocks, depth: 0, count: &count)
    }

    private func validate(blocks: [InstantPageBlock], depth: Int, count: inout Int) -> Bool {
        guard self.registerBlockDepth(depth) else {
            return false
        }
        for block in blocks {
            count += 1
            guard count <= self.limits.maxEmittedBlocks else {
                return self.fail()
            }
            switch block {
            case let .list(items, _):
                for item in items {
                    if !self.validate(listItem: item, depth: depth + 1, count: &count) {
                        return false
                    }
                }
            case let .details(_, nestedBlocks, _):
                if !self.validate(blocks: nestedBlocks, depth: depth + 1, count: &count) {
                    return false
                }
            default:
                break
            }
        }
        return true
    }

    private func validate(listItem: InstantPageListItem, depth: Int, count: inout Int) -> Bool {
        guard self.registerBlockDepth(depth) else {
            return false
        }
        if case let .blocks(blocks, _, _) = listItem {
            return self.validate(blocks: blocks, depth: depth + 1, count: &count)
        } else {
            return true
        }
    }
}

private struct MarkdownPageResult {
    public let blocks: [InstantPageBlock]
    public let media: [MediaId: Media]
}

private enum MarkdownFormulaMode {
    case inline
    case block
}

private struct MarkdownFormulaDescriptor {
    public let placeholder: String
    public let latex: String
    public let mode: MarkdownFormulaMode
    public let raster: DocumentFormulaRaster?
}

private struct MarkdownPreparedSource {
    public let text: String
    public let formulasByPlaceholder: [String: MarkdownFormulaDescriptor]
}

private enum MarkdownInlineTextSegment {
    case plain(String)
    case formula(MarkdownFormulaDescriptor)
}

private enum MarkdownInlineFragment {
    case richText(RichText)
    case formula(MarkdownFormulaDescriptor, RichText)
    case image(MarkdownResolvedImage)
}

private struct MarkdownInlineContent {
    public let fragments: [MarkdownInlineFragment]
    
    public var richText: RichText {
        var result: [RichText] = []
        result.reserveCapacity(self.fragments.count)
        
        for fragment in self.fragments {
            switch fragment {
            case let .richText(text):
                result.append(text)
            case let .formula(_, text):
                result.append(text)
            case let .image(image):
                var text: RichText = .image(id: image.mediaId, dimensions: image.inlineDimensions)
                if let linkUrl = image.linkUrl {
                    text = .url(text: text, url: linkUrl, webpageId: nil)
                }
                result.append(text)
            }
        }
        
        return markdownCompact(result)
    }

    public var standaloneBlockFormula: MarkdownFormulaDescriptor? {
        var result: MarkdownFormulaDescriptor?

        for fragment in self.fragments {
            switch fragment {
            case let .richText(text):
                if !markdownIsWhitespaceOnly(text) {
                    return nil
                }
            case let .formula(descriptor, _):
                guard descriptor.mode == .block else {
                    return nil
                }
                if result != nil {
                    return nil
                }
                result = descriptor
            case .image:
                return nil
            }
        }

        return result
    }
    
    public var standaloneImage: MarkdownResolvedImage? {
        var result: MarkdownResolvedImage?
        
        for fragment in self.fragments {
            switch fragment {
            case let .richText(text):
                if !markdownIsWhitespaceOnly(text) {
                    return nil
                }
            case .formula:
                return nil
            case let .image(image):
                if result != nil {
                    return nil
                }
                result = image
            }
        }
        
        return result
    }
}

private struct MarkdownResolvedImage {
    public let mediaId: MediaId
    public let inlineDimensions: PixelDimensions
    public let caption: InstantPageCaption
    public let linkUrl: String?
}

private enum MarkdownResolvedImageSource {
    case remote(String)
    case data(Data, PixelDimensions)
    case unsupported
}

private enum MarkdownTaskListState {
    case unchecked
    case checked
}

private final class MarkdownConversionContext {
    private let context: any AccountContextProtocol
    fileprivate let documentURL: URL
    fileprivate let formulasByPlaceholder: [String: MarkdownFormulaDescriptor]
    fileprivate let budget: MarkdownConversionBudget
    fileprivate let link: ((String) -> String?)?
    private var nextRemoteMediaId: Int64 = 0
    private var nextLocalMediaId: Int64 = 0
    private var renderedFormulas: [String: MarkdownResolvedImage] = [:]

    public private(set) var media: [MediaId: Media] = [:]

    public init(context: any AccountContextProtocol, documentURL: URL, formulasByPlaceholder: [String: MarkdownFormulaDescriptor], budget: MarkdownConversionBudget, link: ((String) -> String?)? = nil) {
        self.context = context
        self.documentURL = documentURL
        self.formulasByPlaceholder = formulasByPlaceholder
        self.budget = budget
        self.link = link
    }

    public func makePageResult(blocks: [InstantPageBlock]) -> MarkdownPageResult {
        return MarkdownPageResult(blocks: blocks, media: self.media)
    }

    public func resolveFormula(_ formula: MarkdownFormulaDescriptor) -> MarkdownResolvedImage? {
        if let image = renderedFormulas[formula.placeholder] { return image }
        guard let raster = formula.raster, raster.isValid, self.budget.registerMediaItem() else { return nil }
        let id = self.nextMediaId(namespace: Namespaces.Media.LocalImage)
        self.media[id] = InstantPageFormulaMedia(id: id, latex: formula.latex, raster: raster)
        let result = MarkdownResolvedImage(mediaId: id, inlineDimensions: PixelDimensions(width: Int32(ceil(raster.image.size.width)), height: Int32(ceil(raster.image.size.height))), caption: .init(text: .empty, credit: .empty), linkUrl: nil)
        renderedFormulas[formula.placeholder] = result
        return result
    }

    public func resolveImage(attributes: [NSAttributedString.Key: Any]) -> MarkdownResolvedImage? {
        guard let imageUrl = markdownImageURL(attributes: attributes) else {
            return nil
        }
        
        let inlineDimensions = markdownInlineImageDimensions(attributes: attributes)
        let caption = markdownImageCaption(markdownAlternateDescription(attributes: attributes))
        let linkUrl = markdownLink(attributes: attributes, documentURL: self.documentURL, filter: self.link)
        
        switch markdownResolveImageSource(imageUrl, limits: self.budget.limits) {
        case let .remote(url):
            guard self.budget.registerMediaItem() else {
                return nil
            }
            let mediaId = self.nextMediaId(namespace: Namespaces.Media.CloudImage)
            self.media[mediaId] = TelegramMediaImage(
                imageId: mediaId,
                representations: [
                    TelegramMediaImageRepresentation(
                        dimensions: markdownDefaultBlockImageDimensions,
                        resource: InstantPageExternalMediaResource(url: url),
                        progressiveSizes: [],
                        immediateThumbnailData: nil
                    )
                ],
                immediateThumbnailData: nil,
                reference: nil,
                partialReference: nil,
                flags: []
            )
            return MarkdownResolvedImage(
                mediaId: mediaId,
                inlineDimensions: inlineDimensions,
                caption: caption,
                linkUrl: linkUrl
            )
        case let .data(data, dimensions):
            guard self.budget.registerMediaItem() else {
                return nil
            }
            let resource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max), size: Int64(data.count), isSecretRelated: false)
            self.context.engine.resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: data)
            
            let mediaId = self.nextMediaId(namespace: Namespaces.Media.LocalImage)
            self.media[mediaId] = TelegramMediaImage(
                imageId: mediaId,
                representations: [
                    TelegramMediaImageRepresentation(
                        dimensions: dimensions,
                        resource: resource,
                        progressiveSizes: [],
                        immediateThumbnailData: nil
                    )
                ],
                immediateThumbnailData: nil,
                reference: nil,
                partialReference: nil,
                flags: []
            )
            return MarkdownResolvedImage(
                mediaId: mediaId,
                inlineDimensions: inlineDimensions,
                caption: caption,
                linkUrl: linkUrl
            )
        case .unsupported:
            return nil
        }
    }
    
    private func nextMediaId(namespace: Int32) -> MediaId {
        switch namespace {
        case Namespaces.Media.LocalImage:
            self.nextLocalMediaId += 1
            return MediaId(namespace: namespace, id: self.nextLocalMediaId)
        default:
            self.nextRemoteMediaId += 1
            return MediaId(namespace: namespace, id: self.nextRemoteMediaId)
        }
    }
}

public func markdownWebpage(context: any AccountContextProtocol, file: FileMediaReference) -> Signal<(webPage: TelegramMediaWebpage, fileURL: URL)?, NoError> {
    guard #available(macOS 12.0, *) else {
        return .single(nil)
    }
    return Signal { subscriber in
        let limits = markdownSafetyLimits
        guard let path = context.engine.resources.completedResourceStoragePath(id: EngineMediaResource.Id(file.media.resource.id)),
              let data = MediaBoxContent.read(path: path),
              data.count <= DocumentTextPolicy.maximumInputBytes else {
            subscriber.putNext(nil)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        let fileURL = URL(fileURLWithPath: path)
        let imported: Signal<DocumentPreparedMarkdown?, NoError> = Signal { subscriber in
            let request = DocumentClient.fast.importPreparedMarkdown(data: data) { value in
                subscriber.putNext(value)
                subscriber.putCompletion()
            }
            return ActionDisposable { request.cancel() }
        }
        return (imported |> mapToSignal { value -> Signal<(webPage: TelegramMediaWebpage, fileURL: URL)?, NoError> in
            guard let value, let attributedString = value.markdown.makeAttributedString(baseURL: nil) else { return .single(nil) }
            let preparedSource = MarkdownPreparedSource(text: "", formulasByPlaceholder: Dictionary(uniqueKeysWithValues: value.formulas.map {
                ($0.placeholder, MarkdownFormulaDescriptor(placeholder: $0.placeholder, latex: $0.latex, mode: $0.block ? .block : .inline, raster: $0.raster))
            }))
            let webPage = markdownWebpage(context: context, file: file, fileURL: fileURL, attributedString: attributedString, preparedSource: preparedSource)
            return .single(webPage.map { ($0, fileURL) })
        }).start(next: { subscriber.putNext($0) }, completed: { subscriber.putCompletion() })
    } |> runOn(Queue.concurrentDefaultQueue())
}

@available(macOS 12.0, *)
public func markdownInstantPage(context: any AccountContextProtocol, text: String, documentURL: URL, link: ((String) -> String?)? = nil) -> Signal<InstantPage?, NoError> {
    return Signal { subscriber in
        let limits = markdownSafetyLimits
        guard text.utf8.count <= DocumentTextPolicy.maximumInputBytes else {
            subscriber.putNext(nil)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        let imported: Signal<DocumentPreparedMarkdown?, NoError> = Signal { subscriber in
            let request = DocumentClient.fast.importPreparedMarkdown(data: Data(text.utf8)) { value in
                subscriber.putNext(value)
                subscriber.putCompletion()
            }
            return ActionDisposable { request.cancel() }
        }
        return (imported |> mapToSignal { value -> Signal<InstantPage?, NoError> in
            guard let value, let attributedString = value.markdown.makeAttributedString(baseURL: nil) else { return .single(nil) }
            let preparedSource = MarkdownPreparedSource(text: "", formulasByPlaceholder: Dictionary(uniqueKeysWithValues: value.formulas.map {
                ($0.placeholder, MarkdownFormulaDescriptor(placeholder: $0.placeholder, latex: $0.latex, mode: $0.block ? .block : .inline, raster: $0.raster))
            }))
            let page: InstantPage? = {
                let budget = MarkdownConversionBudget(limits: limits)
                let conversionContext = MarkdownConversionContext(context: context, documentURL: documentURL, formulasByPlaceholder: preparedSource.formulasByPlaceholder, budget: budget, link: link)
                guard let pageResult = markdownPageResult(from: attributedString, context: conversionContext) else { return nil }
                let blocks = markdownBlocksWithGeneratedAnchors(pageResult.blocks)
                guard !blocks.isEmpty, budget.validateFinalBlocks(blocks) else { return nil }
                return InstantPage(blocks: blocks, media: pageResult.media.mapValues(EngineMedia.init), isComplete: true, rtl: false, url: documentURL.absoluteString, views: nil)
            }()
            return .single(page)
        }).start(next: { subscriber.putNext($0) }, completed: { subscriber.putCompletion() })
    } |> runOn(Queue.concurrentDefaultQueue())
}

@available(macOS 12.0, *)
private func markdownWebpage(context: any AccountContextProtocol, file: FileMediaReference, fileURL: URL, attributedString: NSAttributedString, preparedSource: MarkdownPreparedSource) -> TelegramMediaWebpage? {
    let limits = markdownSafetyLimits
    let budget = MarkdownConversionBudget(limits: limits)
    let conversionContext = MarkdownConversionContext(context: context, documentURL: fileURL, formulasByPlaceholder: preparedSource.formulasByPlaceholder, budget: budget)
    guard let pageResult = markdownPageResult(from: attributedString, context: conversionContext) else {
        return nil
    }
    let blocks = markdownBlocksWithGeneratedAnchors(pageResult.blocks)
    guard !blocks.isEmpty, budget.validateFinalBlocks(blocks) else {
        return nil
    }
    
    let title = markdownTitle(from: blocks, file: file, fileURL: fileURL)
    let text = markdownFirstParagraphText(from: blocks)
    let instantPage = InstantPage(
        blocks: blocks,
        media: pageResult.media.mapValues(EngineMedia.init),
        isComplete: true,
        rtl: false,
        url: fileURL.absoluteString,
        views: nil
    )
    
    return TelegramMediaWebpage(
        webpageId: MediaId(namespace: 0, id: 0),
        content: .Loaded(
            TelegramMediaWebpageLoadedContent(
                url: fileURL.absoluteString,
                displayUrl: fileURL.absoluteString,
                hash: 0,
                type: "article",
                websiteName: nil,
                title: title,
                text: text,
                embedUrl: nil,
                embedType: nil,
                embedSize: nil,
                duration: nil,
                author: nil,
                isMediaLargeByDefault: nil,
                imageIsVideoCover: false,
                image: nil,
                file: nil,
                story: nil,
                attributes: [],
                instantPage: instantPage
            )
        )
    )
}

@available(macOS 12.0, *)
private func markdownPageResult(from attributedString: NSAttributedString, context: MarkdownConversionContext) -> MarkdownPageResult? {
    guard context.budget.registerAttributedStringLength(attributedString.length) else {
        return nil
    }

    var nodesByIdentity: [Int: MarkdownIntentNode] = [:]
    var rootNodes: [MarkdownIntentNode] = []
    var rootIdentities: Set<Int> = []
    var didAbort = false

    attributedString.enumerateAttributes(in: NSRange(location: 0, length: attributedString.length), options: []) { attributes, range, stop in
        guard range.length > 0 else {
            return
        }
        guard context.budget.registerAttributeRun() else {
            didAbort = true
            stop.pointee = true
            return
        }
        guard let presentationIntent = attributes[markdownPresentationIntentAttribute] as? PresentationIntent else {
            return
        }
        let components = presentationIntent.components
        guard !components.isEmpty else {
            return
        }
        guard context.budget.registerPresentationIntentDepth(components.count) else {
            didAbort = true
            stop.pointee = true
            return
        }

        var orderedNodes: [MarkdownIntentNode] = []
        for component in components.reversed() {
            let node: MarkdownIntentNode
            if let current = nodesByIdentity[component.identity] {
                node = current
            } else {
                guard context.budget.registerIntentNode() else {
                    didAbort = true
                    stop.pointee = true
                    return
                }
                let created = MarkdownIntentNode(component: component)
                nodesByIdentity[component.identity] = created
                node = created
            }
            orderedNodes.append(node)
        }
        
        if let rootNode = orderedNodes.first, rootIdentities.insert(rootNode.identity).inserted {
            rootNodes.append(rootNode)
        }
        if orderedNodes.count >= 2 {
            for index in 0 ..< (orderedNodes.count - 1) {
                orderedNodes[index].append(child: orderedNodes[index + 1])
            }
        }
        if let leafNode = orderedNodes.last {
            leafNode.append(text: attributedString.attributedSubstring(from: range))
        }
    }
    
    guard !didAbort, !context.budget.isExceeded else {
        return nil
    }
    guard let blocks = markdownBlocks(from: rootNodes, context: context, depth: 0), !context.budget.isExceeded else {
        return nil
    }
    return context.makePageResult(blocks: blocks)
}

@available(macOS 12.0, *)
private func markdownBlocks(from nodes: [MarkdownIntentNode], context: MarkdownConversionContext, depth: Int) -> [InstantPageBlock]? {
    guard context.budget.registerBlockDepth(depth), !context.budget.isExceeded else {
        return nil
    }

    var result: [InstantPageBlock] = []
    for node in nodes {
        guard let blocks = markdownBlocks(from: node, context: context, depth: depth + 1) else {
            return nil
        }
        result.append(contentsOf: blocks)
        if context.budget.isExceeded {
            return nil
        }
    }
    return result
}

@available(macOS 12.0, *)
private func markdownBlocks(from node: MarkdownIntentNode, context: MarkdownConversionContext, depth: Int) -> [InstantPageBlock]? {
    guard context.budget.registerBlockDepth(depth), !context.budget.isExceeded else {
        return nil
    }

    switch node.kind {
    case let .table(alignments):
        guard let rows = markdownTableRows(from: node.children, alignments: alignments, context: context, depth: depth + 1) else {
            return nil
        }
        guard !rows.isEmpty else {
            return []
        }
        return [.table(title: .empty, rows: rows, bordered: true, striped: false, compact: false)]
    case let .header(level):
        guard let text = markdownRichText(from: node.attributedText, context: context) else {
            return nil
        }
        guard markdownHasDisplayableContent(text) else {
            return []
        }
        switch level {
        case Int.min ... 1:
            return [.title(text)]
        case 2:
            return [.header(text)]
        default:
            return [.heading(text: text, level: Int32(max(3, min(level, 6))))]
        }
    case .paragraph:
        guard let inlineContent = markdownInlineContent(from: node.attributedText, context: context) else {
            return nil
        }
        if let formula = inlineContent.standaloneBlockFormula {
            if let image = context.resolveFormula(formula) {
                return [.image(id: image.mediaId, caption: image.caption, url: nil, webpageId: nil, spoiler: false)]
            }
            return [.paragraph(.plain(formula.latex))]
        }
        if let image = inlineContent.standaloneImage {
            return [
                .image(
                    id: image.mediaId,
                    caption: image.caption,
                    url: image.linkUrl,
                    webpageId: nil,
                    spoiler: false
                )
            ]
        }
        let text = inlineContent.richText
        guard markdownHasDisplayableContent(text) else {
            return []
        }
        return [.paragraph(text)]
    case let .codeBlock(languageHint):
        guard let text = markdownRichText(from: markdownTrimTrailingCodeBlockNewline(node.attributedText), context: context) else {
            return nil
        }
        guard markdownHasDisplayableContent(text) else {
            return []
        }
        return [.preformatted(text: text, language: markdownNormalizedCodeBlockLanguage(languageHint))]
    case .thematicBreak:
        return [.divider]
    case .blockQuote:
        var blocks: [InstantPageBlock] = []
        for child in node.children {
            guard let childBlocks = markdownBlocks(from: child, context: context, depth: depth + 1) else {
                return nil
            }
            blocks.append(contentsOf: childBlocks)
        }
        if blocks.isEmpty {
            return []
        }
        return [.blockQuote(blocks: blocks, caption: .empty, collapsed: nil)]
    case .orderedList:
        guard let items = markdownListItems(from: node.children, ordered: true, context: context, depth: depth + 1) else {
            return nil
        }
        guard !items.isEmpty else {
            return []
        }
        return [.list(items: items, ordered: true)]
    case .unorderedList:
        guard let items = markdownListItems(from: node.children, ordered: false, context: context, depth: depth + 1) else {
            return nil
        }
        guard !items.isEmpty else {
            return []
        }
        return [.list(items: items, ordered: false)]
    case .listItem(_), .tableHeaderRow, .tableRow, .tableCell(_), .unknown:
        return markdownBlocks(from: node.children, context: context, depth: depth + 1)
    }
}

@available(macOS 12.0, *)
private func markdownListItems(from nodes: [MarkdownIntentNode], ordered: Bool, context: MarkdownConversionContext, depth: Int) -> [InstantPageListItem]? {
    guard context.budget.registerBlockDepth(depth), !context.budget.isExceeded else {
        return nil
    }

    var result: [InstantPageListItem] = []
    for node in nodes {
        guard case let .listItem(ordinal) = node.kind else {
            continue
        }
        guard var blocks = markdownBlocks(from: node.children, context: context, depth: depth + 1) else {
            return nil
        }
        let taskListState = markdownApplyTaskListMarker(to: &blocks)
        let number: String?
        let checked: Bool?
        if let taskListState {
            number = markdownTaskListNumber(for: taskListState)
            checked = taskListState == .checked
        } else if ordered {
            number = "\(ordinal)"
            checked = nil
        } else {
            number = nil
            checked = nil
        }
        if blocks.isEmpty {
            if let number {
                result.append(.text(.plain(" "), number, checked))
            }
            continue
        }
        if blocks.count == 1, case let .paragraph(text) = blocks[0] {
            if number != nil && markdownIsWhitespaceOnly(text) {
                result.append(.text(.plain(" "), number, checked))
            } else {
                result.append(.text(text, number, checked))
            }
        } else {
            result.append(.blocks(blocks, number, checked))
        }
    }
    return result
}

private func markdownTaskListNumber(for state: MarkdownTaskListState) -> String {
    switch state {
    case .unchecked:
        return markdownTaskListUncheckedNumber
    case .checked:
        return markdownTaskListCheckedNumber
    }
}

private func markdownApplyTaskListMarker(to blocks: inout [InstantPageBlock]) -> MarkdownTaskListState? {
    guard !blocks.isEmpty, case let .paragraph(text) = blocks[0] else {
        return nil
    }
    guard let (state, strippedText) = markdownStrippingTaskListMarker(from: text) else {
        return nil
    }
    if blocks.count > 1 && markdownIsWhitespaceOnly(strippedText) {
        blocks.removeFirst()
    } else {
        blocks[0] = .paragraph(strippedText)
    }
    return state
}

private func markdownStrippingTaskListMarker(from text: RichText) -> (MarkdownTaskListState, RichText)? {
    guard let (state, markerLength) = markdownTaskListMarker(in: text.plainText) else {
        return nil
    }
    return (state, markdownDroppingPrefixLength(markerLength, from: text))
}

private func markdownTaskListMarker(in plainText: String) -> (MarkdownTaskListState, Int)? {
    switch plainText {
    case _ where plainText.hasPrefix("[ ] "):
        return (.unchecked, 4)
    case "[ ]":
        return (.unchecked, 3)
    case _ where plainText.hasPrefix("[x] "), _ where plainText.hasPrefix("[X] "):
        return (.checked, 4)
    case "[x]", "[X]":
        return (.checked, 3)
    default:
        return nil
    }
}

@available(macOS 12.0, *)
private func markdownTableRows(from nodes: [MarkdownIntentNode], alignments: [TableHorizontalAlignment], context: MarkdownConversionContext, depth: Int) -> [InstantPageTableRow]? {
    guard context.budget.registerBlockDepth(depth), !context.budget.isExceeded else {
        return nil
    }

    var result: [InstantPageTableRow] = []
    for node in nodes {
        switch node.kind {
        case .tableHeaderRow:
            guard let cells = markdownTableCells(from: node.children, alignments: alignments, header: true, context: context, depth: depth + 1) else {
                return nil
            }
            if !cells.isEmpty {
                result.append(InstantPageTableRow(cells: cells))
            }
        case .tableRow:
            guard let cells = markdownTableCells(from: node.children, alignments: alignments, header: false, context: context, depth: depth + 1) else {
                return nil
            }
            if !cells.isEmpty {
                result.append(InstantPageTableRow(cells: cells))
            }
        default:
            continue
        }
    }
    return context.budget.isExceeded ? nil : result
}

@available(macOS 12.0, *)
private func markdownSubstituteTaskMarkerPrefix(_ text: RichText) -> RichText {
    switch text {
    case let .plain(s):
        return .plain(markdownReplaceLeadingTaskMarker(in: s))
    case let .concat(items):
        guard let first = items.first else { return text }
        let substituted = markdownSubstituteTaskMarkerPrefix(first)
        return .concat([substituted] + Array(items.dropFirst()))
    case let .bold(inner):
        return .bold(markdownSubstituteTaskMarkerPrefix(inner))
    case let .italic(inner):
        return .italic(markdownSubstituteTaskMarkerPrefix(inner))
    case let .underline(inner):
        return .underline(markdownSubstituteTaskMarkerPrefix(inner))
    case let .strikethrough(inner):
        return .strikethrough(markdownSubstituteTaskMarkerPrefix(inner))
    case let .marked(inner):
        return .marked(markdownSubstituteTaskMarkerPrefix(inner))
    case let .anchor(inner, name):
        return .anchor(text: markdownSubstituteTaskMarkerPrefix(inner), name: name)
    default:
        return text
    }
}

private func markdownReplaceLeadingTaskMarker(in s: String) -> String {
    let patterns: [(String, String)] = [
        ("[ ] ", "\u{2610} "), ("[ ]",  "\u{2610}"),
        ("[]  ", "\u{2610}  "), ("[] ", "\u{2610} "), ("[]", "\u{2610}"),
        ("[x] ", "\u{2611} "), ("[x]",  "\u{2611}"),
        ("[X] ", "\u{2611} "), ("[X]",  "\u{2611}"),
    ]
    for (needle, replacement) in patterns where s.hasPrefix(needle) {
        return replacement + s.dropFirst(needle.count)
    }
    return s
}

@available(macOS 12.0, *)
private func markdownTableCells(from nodes: [MarkdownIntentNode], alignments: [TableHorizontalAlignment], header: Bool, context: MarkdownConversionContext, depth: Int) -> [InstantPageTableCell]? {
    guard context.budget.registerBlockDepth(depth), !context.budget.isExceeded else {
        return nil
    }

    let maxColumnIndex = nodes.reduce(-1) { partialResult, node in
        if case let .tableCell(column) = node.kind {
            return max(partialResult, column)
        } else {
            return partialResult
        }
    }
    let columnCount = max(alignments.count, maxColumnIndex + 1)
    guard columnCount > 0 else {
        return []
    }
    guard context.budget.registerTableColumns(columnCount) else {
        return nil
    }

    var result: [InstantPageTableCell] = []
    var nextColumn = 0
    
    for node in nodes {
        guard case let .tableCell(column) = node.kind else {
            continue
        }

        while nextColumn < column {
            result.append(markdownEmptyTableCell(header: header, alignment: markdownTableAlignment(at: nextColumn, from: alignments)))
            nextColumn += 1
        }

        guard let text = markdownRichText(from: node.attributedText, context: context) else {
            return nil
        }
        result.append(
            InstantPageTableCell(
                text: markdownSubstituteTaskMarkerPrefix(text),
                header: header,
                alignment: markdownTableAlignment(at: column, from: alignments),
                verticalAlignment: .top,
                colspan: 1,
                rowspan: 1
            )
        )
        nextColumn = max(nextColumn, column + 1)
    }
    
    while nextColumn < columnCount {
        result.append(markdownEmptyTableCell(header: header, alignment: markdownTableAlignment(at: nextColumn, from: alignments)))
        nextColumn += 1
    }
    
    guard context.budget.registerTableCells(result.count) else {
        return nil
    }
    return result
}

private func markdownEmptyTableCell(header: Bool, alignment: TableHorizontalAlignment) -> InstantPageTableCell {
    return InstantPageTableCell(
        text: .empty,
        header: header,
        alignment: alignment,
        verticalAlignment: .top,
        colspan: 1,
        rowspan: 1
    )
}

private func markdownTableAlignment(at index: Int, from alignments: [TableHorizontalAlignment]) -> TableHorizontalAlignment {
    guard index >= 0, index < alignments.count else {
        return .left
    }
    return alignments[index]
}

@available(macOS 12.0, *)
private func markdownRichText(from attributedString: NSAttributedString, context: MarkdownConversionContext) -> RichText? {
    return markdownInlineContent(from: attributedString, context: context)?.richText
}

@available(macOS 12.0, *)
private func markdownInlineContent(from attributedString: NSAttributedString, context: MarkdownConversionContext) -> MarkdownInlineContent? {
    guard attributedString.length > 0 else {
        return MarkdownInlineContent(fragments: [])
    }

    var fragments: [MarkdownInlineFragment] = []
    var htmlStyles: [MarkdownHTMLInlineStyle] = []
    var consumeNextSoftBreak = false
    var didAbort = false

    attributedString.enumerateAttributes(in: NSRange(location: 0, length: attributedString.length), options: []) { attributes, range, stop in
        guard range.length > 0 else {
            return
        }
        if context.budget.isExceeded {
            didAbort = true
            stop.pointee = true
            return
        }
        
        let text = attributedString.attributedSubstring(from: range).string
        guard !text.isEmpty else {
            return
        }

        let inlineIntent: InlinePresentationIntent?
        if let inlineIntentValue = attributes[markdownInlinePresentationIntentAttribute] as? InlinePresentationIntent {
            inlineIntent = inlineIntentValue
        } else if let inlineIntentValue = attributes[markdownInlinePresentationIntentAttribute] as? NSNumber {
            inlineIntent = InlinePresentationIntent(rawValue: inlineIntentValue.uintValue)
        } else {
            inlineIntent = nil
        }

        if let inlineIntent, inlineIntent.contains(markdownInlineHTMLInlineIntent), let directive = markdownHTMLDirective(for: text) {
            switch directive {
            case let .open(style):
                htmlStyles.append(style)
                guard context.budget.registerInlineHTMLStyleDepth(htmlStyles.count) else {
                    didAbort = true
                    stop.pointee = true
                    return
                }
            case let .close(style):
                if let index = htmlStyles.lastIndex(of: style) {
                    htmlStyles.remove(at: index)
                }
            case .lineBreak:
                fragments.append(.richText(markdownApplyHTMLStyles(htmlStyles, to: .plain("\n"))))
                consumeNextSoftBreak = true
            }
            return
        }

        if consumeNextSoftBreak {
            if let inlineIntent, inlineIntent.contains(markdownSoftBreakInlineIntent), text == " " {
                consumeNextSoftBreak = false
                return
            }
            consumeNextSoftBreak = false
        }

        if let image = context.resolveImage(attributes: attributes) {
            fragments.append(.image(image))
            return
        }

        let segments = markdownInlineTextSegments(from: text, formulasByPlaceholder: context.formulasByPlaceholder)
        for segment in segments {
            let baseText: RichText
            let descriptor: MarkdownFormulaDescriptor?
            switch segment {
            case let .plain(plainText):
                baseText = .plain(plainText)
                descriptor = nil
            case let .formula(formulaDescriptor):
                if let image = context.resolveFormula(formulaDescriptor) {
                    baseText = .image(id: image.mediaId, dimensions: image.inlineDimensions)
                } else {
                    baseText = .plain(formulaDescriptor.latex)
                }
                descriptor = formulaDescriptor
            }

            var fragment = markdownApplyingInlineIntent(inlineIntent, to: baseText)
            if let url = markdownLink(attributes: attributes, documentURL: context.documentURL, filter: context.link) {
                fragment = .url(text: fragment, url: url, webpageId: nil)
            }
            fragment = markdownApplyHTMLStyles(htmlStyles, to: fragment)

            if let descriptor {
                fragments.append(.formula(descriptor, fragment))
            } else {
                fragments.append(.richText(fragment))
            }
        }
    }

    guard !didAbort, !context.budget.isExceeded else {
        return nil
    }
    return MarkdownInlineContent(fragments: fragments)
}

private func markdownInlineTextSegments(from text: String, formulasByPlaceholder: [String: MarkdownFormulaDescriptor]) -> [MarkdownInlineTextSegment] {
    guard !text.isEmpty else {
        return []
    }

    let nsText = text as NSString
    let matches = markdownFormulaPlaceholderRegex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
    guard !matches.isEmpty else {
        return [.plain(text)]
    }

    var result: [MarkdownInlineTextSegment] = []
    var currentLocation = 0

    for match in matches {
        if match.range.location > currentLocation {
            result.append(.plain(nsText.substring(with: NSRange(location: currentLocation, length: match.range.location - currentLocation))))
        }

        let placeholder = nsText.substring(with: match.range)
        if let descriptor = formulasByPlaceholder[placeholder] {
            result.append(.formula(descriptor))
        } else {
            result.append(.plain(placeholder))
        }
        currentLocation = match.range.location + match.range.length
    }

    if currentLocation < nsText.length {
        result.append(.plain(nsText.substring(from: currentLocation)))
    }

    return result
}

@available(macOS 12.0, *)
private func markdownApplyingInlineIntent(_ inlineIntent: InlinePresentationIntent?, to text: RichText) -> RichText {
    guard let inlineIntent else {
        return text
    }

    var result = text
    if inlineIntent.contains(.stronglyEmphasized) {
        result = .bold(result)
    }
    if inlineIntent.contains(.emphasized) {
        result = .italic(result)
    }
    if inlineIntent.contains(.strikethrough) {
        result = .strikethrough(result)
    }
    if inlineIntent.contains(.code) {
        result = .fixed(result)
    }
    if inlineIntent.contains(markdownHardBreakInlineIntent) {
        result = .plain("\n")
    }
    return result
}

private enum MarkdownHTMLInlineStyle: Equatable {
    case underline
    case `subscript`
    case superscript
    case marked
}

private enum MarkdownHTMLDirective {
    case open(MarkdownHTMLInlineStyle)
    case close(MarkdownHTMLInlineStyle)
    case lineBreak
}

private func markdownHTMLDirective(for text: String) -> MarkdownHTMLDirective? {
    switch text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "<u>":
        return .open(.underline)
    case "</u>":
        return .close(.underline)
    case "<sub>":
        return .open(.subscript)
    case "</sub>":
        return .close(.subscript)
    case "<sup>":
        return .open(.superscript)
    case "</sup>":
        return .close(.superscript)
    case "<mark>":
        return .open(.marked)
    case "</mark>":
        return .close(.marked)
    case "<br>", "<br/>", "<br />":
        return .lineBreak
    default:
        return nil
    }
}

private func markdownApplyHTMLStyles(_ styles: [MarkdownHTMLInlineStyle], to text: RichText) -> RichText {
    var result = text
    for style in styles {
        switch style {
        case .underline:
            result = .underline(result)
        case .subscript:
            result = .subscript(result)
        case .superscript:
            result = .superscript(result)
        case .marked:
            result = .marked(result)
        }
    }
    return result
}

private func markdownAlternateDescription(attributes: [NSAttributedString.Key: Any]) -> String? {
    if let value = attributes[markdownAlternateDescriptionAttribute] as? String, !value.isEmpty {
        return value
    }
    return nil
}

private func markdownImageURL(attributes: [NSAttributedString.Key: Any]) -> String? {
    if let value = attributes[markdownImageURLAttribute] as? URL {
        return value.absoluteString
    }
    if let value = attributes[markdownImageURLAttribute] as? NSURL {
        return (value as URL).absoluteString
    }
    if let value = attributes[markdownImageURLAttribute] as? String, !value.isEmpty {
        return value
    }
    return nil
}

private func markdownResolveImageSource(_ value: String, limits: MarkdownSafetyLimits) -> MarkdownResolvedImageSource {
    if value.hasPrefix("//") {
        return .remote("https:\(value)")
    }
    
    if value.lowercased().hasPrefix("data:") {
        return markdownResolveDataImageSource(value, limits: limits)
    }
    
    guard let url = URL(string: value), let scheme = url.scheme?.lowercased() else {
        return .unsupported
    }
    
    switch scheme {
    case "http", "https":
        return .remote(url.absoluteString)
    case "data":
        return markdownResolveDataImageSource(url.absoluteString, limits: limits)
    default:
        return .unsupported
    }
}

private func markdownResolveDataImageSource(_ value: String, limits: MarkdownSafetyLimits) -> MarkdownResolvedImageSource {
    guard value.lowercased().hasPrefix("data:"),
          let commaIndex = value.firstIndex(of: ",") else {
        return .unsupported
    }

    let header = String(value[value.index(value.startIndex, offsetBy: 5) ..< commaIndex])
    let payloadStart = value.index(after: commaIndex)
    let payload = String(value[payloadStart...])
    let isBase64 = header.lowercased().contains(";base64")

    let data: Data?
    if isBase64 {
        data = Data(base64Encoded: payload, options: [.ignoreUnknownCharacters])
    } else if let decodedPayload = payload.removingPercentEncoding {
        data = decodedPayload.data(using: .utf8)
    } else {
        data = nil
    }

    guard let data = data, data.count <= limits.maxDataImageBytes else {
        return .unsupported
    }

    guard let metadata = ImageDecodeClient.shared.decodeSynchronously(data, options: ImageDecodeOptions(probeOnly: true)) else {
        return .unsupported
    }
    let dimensions = PixelDimensions(width: Int32(metadata.originalSize.width), height: Int32(metadata.originalSize.height))

    let pixelCount = Int64(dimensions.width) * Int64(dimensions.height)
    guard pixelCount <= Int64(limits.maxDataImagePixelCount) else {
        return .unsupported
    }

    return .data(data, dimensions)
}

private func markdownImageCaption(_ title: String?) -> InstantPageCaption {
    if let title, !title.isEmpty {
        return InstantPageCaption(text: .plain(title), credit: .empty)
    } else {
        return InstantPageCaption(text: .empty, credit: .empty)
    }
}

private func markdownInlineImageDimensions(attributes: [NSAttributedString.Key: Any]) -> PixelDimensions {
    guard let font = attributes[.font] as? NSFont else {
        return markdownDefaultInlineImageDimensions
    }

    let lineHeight = font.ascender - font.descender + font.leading
    let side = max(markdownDefaultInlineImageDimensions.width, Int32(ceil(lineHeight)))
    return PixelDimensions(width: side, height: side)
}

func markdownLink(attributes: [NSAttributedString.Key: Any], documentURL: URL, filter: ((String) -> String?)?) -> String? {
    guard let filter else {
        return markdownLink(attributes: attributes, documentURL: documentURL)
    }
    guard let written = markdownWrittenLink(attributes: attributes), let shown = filter(written) else {
        return nil
    }
    guard shown == written else {
        return shown
    }
    guard let resolved = markdownLink(attributes: attributes, documentURL: documentURL) else {
        return nil
    }
    return resolved == written || filter(resolved) != nil ? resolved : nil
}

private func markdownWrittenLink(attributes: [NSAttributedString.Key: Any]) -> String? {
    if let value = attributes[markdownLinkAttribute] as? URL {
        return value.relativeString
    }
    if let value = attributes[markdownLinkAttribute] as? NSURL {
        return (value as URL).relativeString
    }
    if let value = attributes[markdownLinkAttribute] as? String, !value.isEmpty {
        return value
    }
    return nil
}

private func markdownLink(attributes: [NSAttributedString.Key: Any], documentURL: URL) -> String? {
    if let value = attributes[markdownLinkAttribute] as? URL {
        return markdownNormalizedLink(value, documentURL: documentURL)
    }
    if let value = attributes[markdownLinkAttribute] as? NSURL {
        return markdownNormalizedLink(value as URL, documentURL: documentURL)
    }
    if let value = attributes[markdownLinkAttribute] as? String, !value.isEmpty {
        if value.hasPrefix("#") {
            return value
        }
        if let url = URL(string: value) {
            return markdownNormalizedLink(url, documentURL: documentURL)
        }
        return value
    }
    return nil
}

private func markdownNormalizedLink(_ url: URL, documentURL: URL) -> String {
    if url.baseURL != nil {
        let relative = url.relativeString
        if relative.hasPrefix("#") {
            return relative
        }
    }
    if let fragment = url.fragment, markdownMatchesDocument(url, documentURL: documentURL) {
        return "#\(fragment)"
    }
    return url.absoluteString
}

private func markdownMatchesDocument(_ url: URL, documentURL: URL) -> Bool {
    let normalizedUrl = markdownURLWithoutFragment(url)
    let normalizedDocumentURL = markdownURLWithoutFragment(documentURL)
    
    if normalizedUrl.isFileURL && normalizedDocumentURL.isFileURL {
        return normalizedUrl.standardizedFileURL == normalizedDocumentURL.standardizedFileURL
    } else {
        return normalizedUrl == normalizedDocumentURL
    }
}

private func markdownURLWithoutFragment(_ url: URL) -> URL {
    guard var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
        return url
    }
    components.fragment = nil
    return components.url ?? url
}

private func markdownCompact(_ fragments: [RichText]) -> RichText {
    var compacted: [RichText] = []
    for fragment in fragments {
        switch fragment {
        case .empty:
            continue
        case let .plain(text):
            guard !text.isEmpty else {
                continue
            }
            if let last = compacted.last, case let .plain(lastText) = last {
                compacted[compacted.count - 1] = .plain(lastText + text)
            } else {
                compacted.append(fragment)
            }
        case let .concat(items):
            let nested = markdownCompact(items)
            switch nested {
            case .empty:
                continue
            case let .plain(text):
                if let last = compacted.last, case let .plain(lastText) = last {
                    compacted[compacted.count - 1] = .plain(lastText + text)
                } else {
                    compacted.append(.plain(text))
                }
            default:
                compacted.append(nested)
            }
        default:
            compacted.append(fragment)
        }
    }
    if compacted.isEmpty {
        return .empty
    } else if compacted.count == 1 {
        return compacted[0]
    } else {
        return .concat(compacted)
    }
}

private func markdownDroppingPrefixLength(_ length: Int, from text: RichText) -> RichText {
    guard length > 0 else {
        return text
    }
    switch text {
    case .empty:
        return .empty
    case let .plain(string):
        let nsString = string as NSString
        if nsString.length <= length {
            return .empty
        } else {
            return .plain(nsString.substring(from: length))
        }
    case let .bold(inner):
        let dropped = markdownDroppingPrefixLength(length, from: inner)
        return dropped == .empty ? .empty : .bold(dropped)
    case let .italic(inner):
        let dropped = markdownDroppingPrefixLength(length, from: inner)
        return dropped == .empty ? .empty : .italic(dropped)
    case let .underline(inner):
        let dropped = markdownDroppingPrefixLength(length, from: inner)
        return dropped == .empty ? .empty : .underline(dropped)
    case let .strikethrough(inner):
        let dropped = markdownDroppingPrefixLength(length, from: inner)
        return dropped == .empty ? .empty : .strikethrough(dropped)
    case let .fixed(inner):
        let dropped = markdownDroppingPrefixLength(length, from: inner)
        return dropped == .empty ? .empty : .fixed(dropped)
    case let .url(inner, url, webpageId):
        let dropped = markdownDroppingPrefixLength(length, from: inner)
        return dropped == .empty ? .empty : .url(text: dropped, url: url, webpageId: webpageId)
    case let .email(inner, email):
        let dropped = markdownDroppingPrefixLength(length, from: inner)
        return dropped == .empty ? .empty : .email(text: dropped, email: email)
    case let .concat(items):
        var remainingLength = length
        var result: [RichText] = []
        result.reserveCapacity(items.count)
        for item in items {
            if remainingLength > 0 {
                let itemLength = (item.plainText as NSString).length
                if itemLength <= remainingLength {
                    remainingLength -= itemLength
                    continue
                }
                result.append(markdownDroppingPrefixLength(remainingLength, from: item))
                remainingLength = 0
            } else {
                result.append(item)
            }
        }
        return markdownCompact(result)
    case let .subscript(inner):
        let dropped = markdownDroppingPrefixLength(length, from: inner)
        return dropped == .empty ? .empty : .subscript(dropped)
    case let .superscript(inner):
        let dropped = markdownDroppingPrefixLength(length, from: inner)
        return dropped == .empty ? .empty : .superscript(dropped)
    case let .marked(inner):
        let dropped = markdownDroppingPrefixLength(length, from: inner)
        return dropped == .empty ? .empty : .marked(dropped)
    case let .phone(inner, phone):
        let dropped = markdownDroppingPrefixLength(length, from: inner)
        return dropped == .empty ? .empty : .phone(text: dropped, phone: phone)
    case .image:
        return text
    case .textButton:
        // A button is a discrete atom, like `.image` — a prefix drop never reaches inside it.
        return text
    case let .formula(latex):
        let nsLatex = latex as NSString
        if nsLatex.length <= length {
            return .empty
        } else {
            return .plain(nsLatex.substring(from: length))
        }
    case let .anchor(inner, name):
        let dropped = markdownDroppingPrefixLength(length, from: inner)
        return dropped == .empty ? .empty : .anchor(text: dropped, name: name)
    case .textCustomEmoji:
        return text
    case let .textAutoEmail(inner):
        let dropped = markdownDroppingPrefixLength(length, from: inner)
        return dropped == .empty ? .empty : .textAutoEmail(text: dropped)
    case let .textAutoPhone(inner):
        let dropped = markdownDroppingPrefixLength(length, from: inner)
        return dropped == .empty ? .empty : .textAutoPhone(text: dropped)
    case let .textAutoUrl(inner):
        let dropped = markdownDroppingPrefixLength(length, from: inner)
        return dropped == .empty ? .empty : .textAutoUrl(text: dropped)
    case let .textBankCard(inner):
        let dropped = markdownDroppingPrefixLength(length, from: inner)
        return dropped == .empty ? .empty : .textBankCard(text: dropped)
    case let .textTonAddress(inner):
        let dropped = markdownDroppingPrefixLength(length, from: inner)
        return dropped == .empty ? .empty : .textTonAddress(text: dropped)
    case let .textBotCommand(inner):
        let dropped = markdownDroppingPrefixLength(length, from: inner)
        return dropped == .empty ? .empty : .textBotCommand(text: dropped)
    case let .textCashtag(inner):
        let dropped = markdownDroppingPrefixLength(length, from: inner)
        return dropped == .empty ? .empty : .textCashtag(text: dropped)
    case let .textHashtag(inner):
        let dropped = markdownDroppingPrefixLength(length, from: inner)
        return dropped == .empty ? .empty : .textHashtag(text: dropped)
    case let .textMention(inner):
        let dropped = markdownDroppingPrefixLength(length, from: inner)
        return dropped == .empty ? .empty : .textMention(text: dropped)
    case let .textMentionName(inner, peerId):
        let dropped = markdownDroppingPrefixLength(length, from: inner)
        return dropped == .empty ? .empty : .textMentionName(text: dropped, peerId: peerId)
    case let .textSpoiler(inner):
        let dropped = markdownDroppingPrefixLength(length, from: inner)
        return dropped == .empty ? .empty : .textSpoiler(text: dropped)
    case let .textDate(inner, date, format):
        let dropped = markdownDroppingPrefixLength(length, from: inner)
        return dropped == .empty ? .empty : .textDate(text: dropped, date: date, format: format)
    }
}

private func markdownHasDisplayableContent(_ richText: RichText) -> Bool {
    switch richText {
    case .empty:
        return false
    case let .plain(text):
        return !text.isEmpty
    case let .bold(text),
         let .italic(text),
         let .underline(text),
         let .strikethrough(text),
         let .fixed(text),
         let .subscript(text),
         let .superscript(text),
         let .marked(text),
         let .anchor(text, _):
        return markdownHasDisplayableContent(text)
    case let .url(text, _, _),
         let .email(text, _),
         let .phone(text, _):
        return markdownHasDisplayableContent(text)
    case let .concat(items):
        return items.contains(where: markdownHasDisplayableContent)
    case .image:
        return true
    case .textButton:
        return true
    case let .formula(latex):
        return !latex.isEmpty
    case let .textCustomEmoji(_, alt):
        return !alt.isEmpty
    case let .textAutoEmail(text),
         let .textAutoPhone(text),
         let .textAutoUrl(text),
         let .textBankCard(text),
         let .textTonAddress(text),
         let .textBotCommand(text),
         let .textCashtag(text),
         let .textHashtag(text),
         let .textMention(text),
         let .textMentionName(text, _),
         let .textSpoiler(text),
         let .textDate(text, _, _):
        return markdownHasDisplayableContent(text)
    }
}

private func markdownIsWhitespaceOnly(_ richText: RichText) -> Bool {
    switch richText {
    case .empty:
        return true
    case let .plain(text):
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    case let .bold(text),
         let .italic(text),
         let .underline(text),
         let .strikethrough(text),
         let .fixed(text),
         let .subscript(text),
         let .superscript(text),
         let .marked(text),
         let .anchor(text, _):
        return markdownIsWhitespaceOnly(text)
    case let .url(text, _, _),
         let .email(text, _),
         let .phone(text, _):
        return markdownIsWhitespaceOnly(text)
    case let .concat(items):
        return items.allSatisfy(markdownIsWhitespaceOnly)
    case .image:
        return false
    case .textButton:
        return false
    case let .formula(latex):
        return latex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    case .textCustomEmoji:
        return false
    case let .textAutoEmail(text),
         let .textAutoPhone(text),
         let .textAutoUrl(text),
         let .textBankCard(text),
         let .textTonAddress(text),
         let .textBotCommand(text),
         let .textCashtag(text),
         let .textHashtag(text),
         let .textMention(text),
         let .textMentionName(text, _),
         let .textSpoiler(text),
         let .textDate(text, _, _):
        return markdownIsWhitespaceOnly(text)
    }
}


private func markdownTitle(from blocks: [InstantPageBlock], file: FileMediaReference, fileURL: URL) -> String {
    for block in blocks {
        if case let .title(text) = block, !text.plainText.isEmpty {
            return text.plainText
        }
    }
    if let fileName = file.media.fileName, !fileName.isEmpty {
        let baseName = URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
        if !baseName.isEmpty {
            return baseName
        }
        return fileName
    }
    let baseName = fileURL.deletingPathExtension().lastPathComponent
    if !baseName.isEmpty {
        return baseName
    }
    return fileURL.lastPathComponent
}

private func markdownNormalizedCodeBlockLanguage(_ language: String?) -> String? {
    guard let language else {
        return nil
    }
    let normalized = language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return normalized.isEmpty ? nil : normalized
}

private func markdownFirstParagraphText(from blocks: [InstantPageBlock], depth: Int = 0) -> String? {
    guard depth <= markdownSafetyLimits.maxPresentationIntentDepth else {
        return nil
    }

    for block in blocks {
        switch block {
        case let .formula(latex):
            if !latex.isEmpty {
                return latex
            }
        case let .paragraph(text):
            if !text.plainText.isEmpty {
                return text.plainText
            }
        case let .list(items, _):
            for item in items {
                switch item {
                case let .text(text, _, _):
                    if !text.plainText.isEmpty {
                        return text.plainText
                    }
                case let .blocks(blocks, _, _):
                    if let text = markdownFirstParagraphText(from: blocks, depth: depth + 1) {
                        return text
                    }
                default:
                    break
                }
            }
        case let .details(_, blocks, _):
            if let text = markdownFirstParagraphText(from: blocks, depth: depth + 1) {
                return text
            }
        default:
            break
        }
    }
    return nil
}

private func markdownBlocksWithGeneratedAnchors(_ blocks: [InstantPageBlock]) -> [InstantPageBlock] {
    var result: [InstantPageBlock] = []
    var slugCounts: [String: Int] = [:]
    
    for block in blocks {
        if let headingText = markdownHeadingText(from: block), !headingText.isEmpty {
            let baseSlug = markdownAnchorSlug(from: headingText)
            if !baseSlug.isEmpty {
                let count = slugCounts[baseSlug] ?? 0
                slugCounts[baseSlug] = count + 1
                
                let slug: String
                if count == 0 {
                    slug = baseSlug
                } else {
                    slug = "\(baseSlug)-\(count)"
                }
                result.append(.anchor(slug))
            }
        }
        result.append(block)
    }
    
    return result
}

private func markdownHeadingText(from block: InstantPageBlock) -> String? {
    switch block {
    case let .title(text):
        return text.plainText
    case let .header(text):
        return text.plainText
    case let .subheader(text):
        return text.plainText
    case let .heading(text, _):
        return text.plainText
    default:
        return nil
    }
}

private func markdownAnchorSlug(from text: String) -> String {
    let normalized = text
        .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        .lowercased()
    
    let dashScalar = "-".unicodeScalars.first!
    let separatorSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-_"))
    var scalars: [UnicodeScalar] = []
    var previousWasDash = false
    
    for scalar in normalized.unicodeScalars {
        if CharacterSet.alphanumerics.contains(scalar) {
            scalars.append(scalar)
            previousWasDash = false
        } else if separatorSet.contains(scalar) {
            if !scalars.isEmpty && !previousWasDash {
                scalars.append(dashScalar)
                previousWasDash = true
            }
        }
    }
    
    if scalars.last == dashScalar {
        scalars.removeLast()
    }
    
    return String(String.UnicodeScalarView(scalars))
}

private func markdownTrimTrailingCodeBlockNewline(_ attributedString: NSAttributedString) -> NSAttributedString {
    guard attributedString.length > 0 else {
        return attributedString
    }
    let mutable = NSMutableAttributedString(attributedString: attributedString)
    let string = mutable.string
    if string.hasSuffix("\r\n"), mutable.length >= 2 {
        mutable.deleteCharacters(in: NSRange(location: mutable.length - 2, length: 2))
    } else if string.hasSuffix("\n") {
        mutable.deleteCharacters(in: NSRange(location: mutable.length - 1, length: 1))
    }
    return mutable
}

private enum MarkdownIntentKind {
    case table([TableHorizontalAlignment])
    case tableHeaderRow
    case tableRow
    case tableCell(Int)
    case paragraph
    case header(Int)
    case codeBlock(String?)
    case thematicBreak
    case blockQuote
    case unorderedList
    case orderedList
    case listItem(Int)
    case unknown
    
    @available(macOS 12.0, *)
    public init(component: PresentationIntent.IntentType) {
        switch component.kind {
        case let .table(columns):
            self = .table(columns.map(markdownTableColumnAlignment))
        case .tableHeaderRow:
            self = .tableHeaderRow
        case .tableRow(_):
            self = .tableRow
        case let .tableCell(column):
            self = .tableCell(column)
        case .paragraph:
            self = .paragraph
        case let .header(level):
            self = .header(level)
        case let .codeBlock(languageHint):
            self = .codeBlock(languageHint)
        case .thematicBreak:
            self = .thematicBreak
        case .blockQuote:
            self = .blockQuote
        case .unorderedList:
            self = .unorderedList
        case .orderedList:
            self = .orderedList
        case let .listItem(ordinal):
            self = .listItem(ordinal)
        default:
            self = .unknown
        }
    }
}

@available(macOS 12.0, *)
private func markdownTableColumnAlignment(_ column: PresentationIntent.TableColumn) -> TableHorizontalAlignment {
    switch column.alignment {
    case .left:
        return .left
    case .center:
        return .center
    case .right:
        return .right
    @unknown default:
        return .left
    }
}

private final class MarkdownIntentNode {
    public let identity: Int
    public let kind: MarkdownIntentKind
    
    public private(set) var children: [MarkdownIntentNode] = []
    private var childIdentities: Set<Int> = []
    public private(set) var attributedText = NSMutableAttributedString(string: "")
    
    @available(macOS 12.0, *)
    public init(component: PresentationIntent.IntentType) {
        self.identity = component.identity
        self.kind = MarkdownIntentKind(component: component)
    }
    
    public func append(child: MarkdownIntentNode) {
        if self.childIdentities.insert(child.identity).inserted {
            self.children.append(child)
        }
    }
    
    public func append(text: NSAttributedString) {
        self.attributedText.append(text)
    }
}
