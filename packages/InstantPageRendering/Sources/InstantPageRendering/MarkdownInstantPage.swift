import ImageDecodeXPC
import Foundation
import SwiftSignalKit
import DocumentXPC
import Postbox
import TelegramCore
import TelegramMediaResources
import TelegramTheme
import TelegramUtils
import TelegramContext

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
    let maxAttributedStringLength = 400_000
    let maxAttributeRuns = 20_000
    let maxPresentationIntentDepth = 128
    let maxIntentNodes = 10_000
    let maxEmittedBlocks = 5_000
    let maxTableColumns = 32
    let maxTableCells = 2_000
    let maxMediaItems = 100
    let maxInlineHTMLStyleDepth = 32
    let maxDataImageBytes = 2_097_152
    let maxDataImagePixelCount = 12_000_000
}

private let markdownSafetyLimits = MarkdownSafetyLimits()

private final class MarkdownConversionBudget {
    let limits: MarkdownSafetyLimits

    private(set) var isExceeded = false

    private var attributeRunCount = 0
    private var intentNodeCount = 0
    private var tableCellCount = 0
    private var mediaItemCount = 0

    init(limits: MarkdownSafetyLimits) {
        self.limits = limits
    }

    @discardableResult
    func fail() -> Bool {
        self.isExceeded = true
        return false
    }

    private func check(_ count: Int, limit: Int) -> Bool {
        return count <= limit || self.fail()
    }

    func registerAttributedStringLength(_ length: Int) -> Bool {
        return check(length, limit: limits.maxAttributedStringLength)
    }

    private func increment(_ count: inout Int, by amount: Int = 1, limit: Int) -> Bool {
        count += amount
        return check(count, limit: limit)
    }

    func registerAttributeRun() -> Bool {
        return increment(&attributeRunCount, limit: limits.maxAttributeRuns)
    }

    func registerPresentationIntentDepth(_ depth: Int) -> Bool {
        return check(depth, limit: limits.maxPresentationIntentDepth)
    }

    func registerIntentNode() -> Bool {
        return increment(&intentNodeCount, limit: limits.maxIntentNodes)
    }

    func registerTableColumns(_ count: Int) -> Bool {
        return check(count, limit: limits.maxTableColumns)
    }

    func registerTableCells(_ count: Int) -> Bool {
        return increment(&tableCellCount, by: count, limit: limits.maxTableCells)
    }

    func registerMediaItem() -> Bool {
        return increment(&mediaItemCount, limit: limits.maxMediaItems)
    }

    func registerInlineHTMLStyleDepth(_ depth: Int) -> Bool {
        return check(depth, limit: limits.maxInlineHTMLStyleDepth)
    }

    @discardableResult
    func validateFinalBlocks(_ blocks: [InstantPageBlock]) -> Bool {
        var count = 0
        return self.validate(blocks: blocks, depth: 0, count: &count)
    }

    private func validate(blocks: [InstantPageBlock], depth: Int, count: inout Int) -> Bool {
        guard self.registerPresentationIntentDepth(depth) else {
            return false
        }
        for block in blocks {
            count += 1
            guard check(count, limit: limits.maxEmittedBlocks) else { return false }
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
        guard self.registerPresentationIntentDepth(depth) else {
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
    let blocks: [InstantPageBlock]
    let media: [MediaId: Media]
}

private enum MarkdownFormulaMode {
    case inline
    case block
}

private struct MarkdownFormulaDescriptor {
    let placeholder: String
    let latex: String
    let mode: MarkdownFormulaMode
    let raster: DocumentFormulaRaster?
}

private struct MarkdownPreparedSource {
    let formulasByPlaceholder: [String: MarkdownFormulaDescriptor]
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
    let fragments: [MarkdownInlineFragment]
    
    var richText: RichText {
        return markdownCompact(fragments.map { fragment in
            switch fragment {
            case let .richText(text), let .formula(_, text):
                return text
            case let .image(image):
                let text = RichText.image(id: image.mediaId, dimensions: image.inlineDimensions)
                return image.linkUrl.map { .url(text: text, url: $0, webpageId: nil) } ?? text
            }
        })
    }

    var standaloneBlockFormula: MarkdownFormulaDescriptor? {
        return standalone { fragment in
            guard case let .formula(formula, _) = fragment, formula.mode == .block else { return nil }
            return formula
        }
    }

    var standaloneImage: MarkdownResolvedImage? {
        return standalone { fragment in
            guard case let .image(image) = fragment else { return nil }
            return image
        }
    }

    private func standalone<T>(_ match: (MarkdownInlineFragment) -> T?) -> T? {
        var result: T?
        for fragment in fragments {
            if case let .richText(text) = fragment, markdownIsWhitespaceOnly(text) {
                continue
            }
            guard result == nil, let value = match(fragment) else { return nil }
            result = value
        }
        return result
    }
}

private struct MarkdownResolvedImage {
    let mediaId: MediaId
    let inlineDimensions: PixelDimensions
    let caption: InstantPageCaption
    let linkUrl: String?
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

    private(set) var media: [MediaId: Media] = [:]

    init(context: any AccountContextProtocol, documentURL: URL, formulasByPlaceholder: [String: MarkdownFormulaDescriptor], budget: MarkdownConversionBudget, link: ((String) -> String?)? = nil) {
        self.context = context
        self.documentURL = documentURL
        self.formulasByPlaceholder = formulasByPlaceholder
        self.budget = budget
        self.link = link
    }

    func makePageResult(blocks: [InstantPageBlock]) -> MarkdownPageResult {
        return MarkdownPageResult(blocks: blocks, media: self.media)
    }

    func resolveFormula(_ formula: MarkdownFormulaDescriptor) -> MarkdownResolvedImage? {
        if let image = renderedFormulas[formula.placeholder] { return image }
        guard let raster = formula.raster, raster.isValid, self.budget.registerMediaItem() else { return nil }
        let id = self.nextMediaId(namespace: Namespaces.Media.LocalImage)
        self.media[id] = InstantPageFormulaMedia(id: id, latex: formula.latex, raster: raster)
        let result = MarkdownResolvedImage(mediaId: id, inlineDimensions: PixelDimensions(width: Int32(ceil(raster.image.size.width)), height: Int32(ceil(raster.image.size.height))), caption: .init(text: .empty, credit: .empty), linkUrl: nil)
        renderedFormulas[formula.placeholder] = result
        return result
    }

    @available(macOS 12.0, *)
    func resolveImage(_ run: DocumentMarkdownText.Run) -> MarkdownResolvedImage? {
        guard let imageUrl = run.image.flatMap({ URL(string: $0)?.absoluteString }) else { return nil }
        let inlineDimensions = markdownDefaultInlineImageDimensions
        let caption = markdownImageCaption(run.alternate)
        let linkUrl = markdownLink(run.link.flatMap { URL(string: $0) }, documentURL: self.documentURL, filter: self.link)

        let resource: TelegramMediaResource
        let dimensions: PixelDimensions
        let namespace: Int32
        switch markdownResolveImageSource(imageUrl, limits: budget.limits) {
        case let .remote(url):
            guard budget.registerMediaItem() else { return nil }
            resource = InstantPageExternalMediaResource(url: url)
            dimensions = markdownDefaultBlockImageDimensions
            namespace = Namespaces.Media.CloudImage
        case let .data(data, size):
            guard budget.registerMediaItem() else { return nil }
            let local = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max), size: Int64(data.count), isSecretRelated: false)
            self.context.engine.resources.storeResourceData(id: EngineMediaResource.Id(local.id), data: data)
            resource = local
            dimensions = size
            namespace = Namespaces.Media.LocalImage
        case .unsupported:
            return nil
        }
        let id = nextMediaId(namespace: namespace)
        let representation = TelegramMediaImageRepresentation(dimensions: dimensions, resource: resource,
                                                               progressiveSizes: [], immediateThumbnailData: nil)
        media[id] = TelegramMediaImage(imageId: id, representations: [representation], immediateThumbnailData: nil,
                                      reference: nil, partialReference: nil, flags: [])
        return MarkdownResolvedImage(mediaId: id, inlineDimensions: inlineDimensions, caption: caption, linkUrl: linkUrl)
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

func markdownWebpageId(fileId: MediaId) -> MediaId {
    MediaId(namespace: Namespaces.Media.LocalWebpage, id: fileId.id)
}

public func markdownWebpage(context: any AccountContextProtocol, file: FileMediaReference) -> Signal<(webPage: TelegramMediaWebpage, fileURL: URL)?, NoError> {
    guard #available(macOS 12.0, *) else {
        return .single(nil)
    }
    return Signal { subscriber in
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
            guard let value, value.markdown.isValid else { return .single(nil) }
            let preparedSource = MarkdownPreparedSource(formulasByPlaceholder: Dictionary(uniqueKeysWithValues: value.formulas.map {
                ($0.placeholder, MarkdownFormulaDescriptor(placeholder: $0.placeholder, latex: $0.latex, mode: $0.block ? .block : .inline, raster: $0.raster))
            }))
            let webPage = markdownWebpage(context: context, file: file, fileURL: fileURL, markdown: value.markdown, preparedSource: preparedSource)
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
            guard let value, value.markdown.isValid else { return .single(nil) }
            let preparedSource = MarkdownPreparedSource(formulasByPlaceholder: Dictionary(uniqueKeysWithValues: value.formulas.map {
                ($0.placeholder, MarkdownFormulaDescriptor(placeholder: $0.placeholder, latex: $0.latex, mode: $0.block ? .block : .inline, raster: $0.raster))
            }))
            let page: InstantPage? = {
                let budget = MarkdownConversionBudget(limits: limits)
                let conversionContext = MarkdownConversionContext(context: context, documentURL: documentURL, formulasByPlaceholder: preparedSource.formulasByPlaceholder, budget: budget, link: link)
                guard let pageResult = markdownPageResult(from: value.markdown, context: conversionContext) else { return nil }
                let blocks = markdownBlocksWithGeneratedAnchors(pageResult.blocks)
                guard !blocks.isEmpty, budget.validateFinalBlocks(blocks) else { return nil }
                return InstantPage(blocks: blocks, media: pageResult.media.mapValues(EngineMedia.init), isComplete: true, rtl: false, url: documentURL.absoluteString, views: nil)
            }()
            return .single(page)
        }).start(next: { subscriber.putNext($0) }, completed: { subscriber.putCompletion() })
    } |> runOn(Queue.concurrentDefaultQueue())
}

@available(macOS 12.0, *)
private func markdownWebpage(context: any AccountContextProtocol, file: FileMediaReference, fileURL: URL, markdown: DocumentMarkdownText, preparedSource: MarkdownPreparedSource) -> TelegramMediaWebpage? {
    let limits = markdownSafetyLimits
    let budget = MarkdownConversionBudget(limits: limits)
    let conversionContext = MarkdownConversionContext(context: context, documentURL: fileURL, formulasByPlaceholder: preparedSource.formulasByPlaceholder, budget: budget)
    guard let pageResult = markdownPageResult(from: markdown, context: conversionContext) else {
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
        webpageId: markdownWebpageId(fileId: file.media.fileId),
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
private func markdownPageResult(from markdown: DocumentMarkdownText, context: MarkdownConversionContext) -> MarkdownPageResult? {
    guard markdown.isValid, context.budget.registerAttributedStringLength(markdown.text.utf16.count) else {
        return nil
    }

    var nodesByIdentity: [Int: MarkdownIntentNode] = [:]
    var rootNodes: [MarkdownIntentNode] = []
    var rootIdentities: Set<Int> = []

    let source = markdown.text as NSString
    for run in markdown.runs {
        guard context.budget.registerAttributeRun() else { return nil }
        let components = run.components
        guard !components.isEmpty else { continue }
        guard context.budget.registerPresentationIntentDepth(components.count) else { return nil }

        var orderedNodes: [MarkdownIntentNode] = []
        for component in components.reversed() {
            let node: MarkdownIntentNode
            if let current = nodesByIdentity[component.identity] {
                node = current
            } else {
                guard context.budget.registerIntentNode(), let kind = component.nativeKind else { return nil }
                let created = MarkdownIntentNode(identity: component.identity, kind: kind)
                nodesByIdentity[component.identity] = created
                node = created
            }
            orderedNodes.append(node)
        }
        
        if let rootNode = orderedNodes.first, rootIdentities.insert(rootNode.identity).inserted {
            rootNodes.append(rootNode)
        }
        for (parent, child) in zip(orderedNodes, orderedNodes.dropFirst()) {
            parent.append(child: child)
        }
        orderedNodes.last?.spans.append(MarkdownSpan(text: source.substring(with: NSRange(location: run.location, length: run.length)), run: run))
    }
    
    guard !context.budget.isExceeded,
          let blocks = markdownBlocks(from: rootNodes, context: context, depth: 0),
          !context.budget.isExceeded else {
        return nil
    }
    return context.makePageResult(blocks: blocks)
}

@available(macOS 12.0, *)
private func markdownBlocks(from nodes: [MarkdownIntentNode], context: MarkdownConversionContext, depth: Int) -> [InstantPageBlock]? {
    guard context.budget.registerPresentationIntentDepth(depth), !context.budget.isExceeded else {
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
    guard context.budget.registerPresentationIntentDepth(depth), !context.budget.isExceeded else {
        return nil
    }

    switch node.kind {
    case let .table(columns):
        let alignments = columns.map(markdownTableColumnAlignment)
        guard let rows = markdownTableRows(from: node.children, alignments: alignments, context: context, depth: depth + 1) else { return nil }
        return rows.isEmpty ? [] : [.table(title: .empty, rows: rows, bordered: true, striped: false, compact: false)]
    case let .header(level):
        guard let text = markdownRichText(from: node.spans, context: context) else {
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
        guard let inlineContent = markdownInlineContent(from: node.spans, context: context) else {
            return nil
        }
        if let formula = inlineContent.standaloneBlockFormula {
            if let image = context.resolveFormula(formula) {
                return [.image(id: image.mediaId, caption: image.caption, url: nil, webpageId: nil, spoiler: false)]
            }
            return [.paragraph(.plain(formula.latex))]
        }
        if let image = inlineContent.standaloneImage {
            return [.image(id: image.mediaId, caption: image.caption, url: image.linkUrl, webpageId: nil, spoiler: false)]
        }
        let text = inlineContent.richText
        return markdownHasDisplayableContent(text) ? [.paragraph(text)] : []
    case let .codeBlock(languageHint):
        guard let text = markdownRichText(from: markdownTrimTrailingCodeBlockNewline(node.spans), context: context) else {
            return nil
        }
        return markdownHasDisplayableContent(text) ? [.preformatted(text: text, language: markdownNormalizedCodeBlockLanguage(languageHint))] : []
    case .thematicBreak: return [.divider]
    case .blockQuote:
        var blocks: [InstantPageBlock] = []
        for child in node.children {
            guard let childBlocks = markdownBlocks(from: child, context: context, depth: depth + 1) else {
                return nil
            }
            blocks.append(contentsOf: childBlocks)
        }
        return blocks.isEmpty ? [] : [.blockQuote(blocks: blocks, caption: .empty, collapsed: nil)]
    case .orderedList, .unorderedList:
        let ordered: Bool
        if case .orderedList = node.kind { ordered = true } else { ordered = false }
        guard let items = markdownListItems(from: node.children, ordered: ordered, context: context, depth: depth + 1) else { return nil }
        return items.isEmpty ? [] : [.list(items: items, ordered: ordered)]
    default: return markdownBlocks(from: node.children, context: context, depth: depth + 1)
    }
}

@available(macOS 12.0, *)
private func markdownListItems(from nodes: [MarkdownIntentNode], ordered: Bool, context: MarkdownConversionContext, depth: Int) -> [InstantPageListItem]? {
    guard context.budget.registerPresentationIntentDepth(depth), !context.budget.isExceeded else {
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
            let label = number != nil && markdownIsWhitespaceOnly(text) ? .plain(" ") : text
            result.append(.text(label, number, checked))
        } else {
            result.append(.blocks(blocks, number, checked))
        }
    }
    return result
}

private func markdownTaskListNumber(for state: MarkdownTaskListState) -> String {
    switch state {
    case .unchecked: return markdownTaskListUncheckedNumber
    case .checked: return markdownTaskListCheckedNumber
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
    case _ where plainText.hasPrefix("[ ] "): return (.unchecked, 4)
    case "[ ]": return (.unchecked, 3)
    case _ where plainText.hasPrefix("[x] "), _ where plainText.hasPrefix("[X] "): return (.checked, 4)
    case "[x]", "[X]": return (.checked, 3)
    default: return nil
    }
}

@available(macOS 12.0, *)
private func markdownTableRows(from nodes: [MarkdownIntentNode], alignments: [TableHorizontalAlignment], context: MarkdownConversionContext, depth: Int) -> [InstantPageTableRow]? {
    guard context.budget.registerPresentationIntentDepth(depth), !context.budget.isExceeded else {
        return nil
    }

    var result: [InstantPageTableRow] = []
    for node in nodes {
        let header: Bool
        switch node.kind {
        case .tableHeaderRow: header = true
        case .tableRow: header = false
        default: continue
        }
        guard let cells = markdownTableCells(from: node.children, alignments: alignments, header: header,
                                             context: context, depth: depth + 1) else { return nil }
        if !cells.isEmpty {
            result.append(.init(cells: cells))
        }
    }
    return context.budget.isExceeded ? nil : result
}

@available(macOS 12.0, *)
func markdownSubstituteTaskMarkerPrefix(_ text: RichText) -> RichText {
    guard text.plainText.range(of: "^\\[[ xX]?\\](\\s|$)", options: .regularExpression) != nil else { return text }
    switch text {
    case let .plain(s): return .plain(markdownReplaceLeadingTaskMarker(in: s))
    case let .concat(items):
        guard let first = items.first else { return text }
        let substituted = markdownSubstituteTaskMarkerPrefix(first)
        return .concat([substituted] + Array(items.dropFirst()))
    case let .bold(inner): return .bold(markdownSubstituteTaskMarkerPrefix(inner))
    case let .italic(inner): return .italic(markdownSubstituteTaskMarkerPrefix(inner))
    case let .underline(inner): return .underline(markdownSubstituteTaskMarkerPrefix(inner))
    case let .strikethrough(inner): return .strikethrough(markdownSubstituteTaskMarkerPrefix(inner))
    case let .marked(inner): return .marked(markdownSubstituteTaskMarkerPrefix(inner))
    case let .anchor(inner, name): return .anchor(text: markdownSubstituteTaskMarkerPrefix(inner), name: name)
    default: return text
    }
}

private func markdownReplaceLeadingTaskMarker(in s: String) -> String {
    let patterns = [("[ ]", "\u{2610}"), ("[]", "\u{2610}"), ("[x]", "\u{2611}"), ("[X]", "\u{2611}")]
    for (needle, replacement) in patterns where s.hasPrefix(needle) {
        return replacement + s.dropFirst(needle.count)
    }
    return s
}

@available(macOS 12.0, *)
private func markdownTableCells(from nodes: [MarkdownIntentNode], alignments: [TableHorizontalAlignment], header: Bool, context: MarkdownConversionContext, depth: Int) -> [InstantPageTableCell]? {
    guard context.budget.registerPresentationIntentDepth(depth), !context.budget.isExceeded else {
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
    guard columnCount > 0 else { return [] }
    guard context.budget.registerTableColumns(columnCount) else { return nil }

    var result: [InstantPageTableCell] = []
    var nextColumn = 0
    func append(_ text: RichText, at column: Int) {
        let alignment = alignments.indices.contains(column) ? alignments[column] : .left
        result.append(.init(text: text, header: header, alignment: alignment, verticalAlignment: .top, colspan: 1, rowspan: 1))
    }

    for node in nodes {
        guard case let .tableCell(column) = node.kind else { continue }
        while nextColumn < column {
            append(.empty, at: nextColumn)
            nextColumn += 1
        }
        guard let text = markdownRichText(from: node.spans, context: context) else { return nil }
        append(markdownSubstituteTaskMarkerPrefix(text), at: column)
        nextColumn = max(nextColumn, column + 1)
    }
    while nextColumn < columnCount {
        append(.empty, at: nextColumn)
        nextColumn += 1
    }

    guard context.budget.registerTableCells(result.count) else {
        return nil
    }
    return result
}

@available(macOS 12.0, *)
private func markdownRichText(from spans: [MarkdownSpan], context: MarkdownConversionContext) -> RichText? {
    return markdownInlineContent(from: spans, context: context)?.richText
}

@available(macOS 12.0, *)
private func markdownInlineContent(from spans: [MarkdownSpan], context: MarkdownConversionContext) -> MarkdownInlineContent? {
    var fragments: [MarkdownInlineFragment] = []
    var htmlStyles: [MarkdownHTMLInlineStyle] = []
    var consumeNextSoftBreak = false

    for span in spans {
        guard !context.budget.isExceeded else { return nil }
        let text = span.text
        let inlineIntent = span.run.inline == 0 ? nil : InlinePresentationIntent(rawValue: span.run.inline)

        if let inlineIntent, inlineIntent.contains(markdownInlineHTMLInlineIntent), let directive = markdownHTMLDirective(for: text) {
            switch directive {
            case let .open(style):
                htmlStyles.append(style)
                guard context.budget.registerInlineHTMLStyleDepth(htmlStyles.count) else {
                    return nil
                }
            case let .close(style):
                if let index = htmlStyles.lastIndex(of: style) {
                    htmlStyles.remove(at: index)
                }
            case .lineBreak:
                fragments.append(.richText(markdownApplyHTMLStyles(htmlStyles, to: .plain("\n"))))
                consumeNextSoftBreak = true
            }
            continue
        }

        if consumeNextSoftBreak {
            consumeNextSoftBreak = false
            if inlineIntent?.contains(markdownSoftBreakInlineIntent) == true, text == " " { continue }
        }

        if let image = context.resolveImage(span.run) {
            fragments.append(.image(image))
            continue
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
            if let url = markdownLink(span.run.link.flatMap { URL(string: $0) }, documentURL: context.documentURL, filter: context.link) {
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

    guard !context.budget.isExceeded else {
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
    guard let inlineIntent else { return text }
    if inlineIntent.contains(markdownHardBreakInlineIntent) { return .plain("\n") }
    var result = text
    if inlineIntent.contains(.stronglyEmphasized) { result = .bold(result) }
    if inlineIntent.contains(.emphasized) { result = .italic(result) }
    if inlineIntent.contains(.strikethrough) { result = .strikethrough(result) }
    if inlineIntent.contains(.code) { result = .fixed(result) }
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

private let markdownHTMLDirectives: [String: MarkdownHTMLDirective] = [
    "<u>": .open(.underline), "</u>": .close(.underline),
    "<sub>": .open(.subscript), "</sub>": .close(.subscript),
    "<sup>": .open(.superscript), "</sup>": .close(.superscript),
    "<mark>": .open(.marked), "</mark>": .close(.marked),
    "<br>": .lineBreak, "<br/>": .lineBreak, "<br />": .lineBreak
]

private func markdownHTMLDirective(for text: String) -> MarkdownHTMLDirective? {
    return markdownHTMLDirectives[text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()]
}

private func markdownApplyHTMLStyles(_ styles: [MarkdownHTMLInlineStyle], to text: RichText) -> RichText {
    var result = text
    for style in styles {
        switch style {
        case .underline: result = .underline(result)
        case .subscript: result = .subscript(result)
        case .superscript: result = .superscript(result)
        case .marked: result = .marked(result)
        }
    }
    return result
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
    case "http", "https": return .remote(url.absoluteString)
    case "data": return markdownResolveDataImageSource(url.absoluteString, limits: limits)
    default: return .unsupported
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

func markdownLink(_ url: URL?, documentURL: URL, filter: ((String) -> String?)?) -> String? {
    guard let url else { return nil }
    let written = url.relativeString

    if let filter {
        guard let shown = filter(written) else { return nil }
        if shown != written { return shown }
    }

    let resolved = markdownNormalizedLink(url, documentURL: documentURL)
    if resolved != written, let filter, filter(resolved) == nil { return nil }
    return resolved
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
        let item: RichText
        if case let .concat(children) = fragment {
            item = markdownCompact(children)
        } else {
            item = fragment
        }
        switch item {
        case .empty, .plain(""):
            continue
        case let .plain(text):
            if case let .plain(last)? = compacted.last {
                compacted[compacted.count - 1] = .plain(last + text)
            } else {
                compacted.append(item)
            }
        default:
            compacted.append(item)
        }
    }
    switch compacted.count {
    case 0: return .empty
    case 1: return compacted[0]
    default: return .concat(compacted)
    }
}

func markdownDroppingPrefixLength(_ length: Int, from text: RichText) -> RichText {
    guard length > 0 else {
        return text
    }
    @inline(__always)
    func dropAndWrap(_ child: RichText, _ wrap: (RichText) -> RichText) -> RichText {
        switch markdownDroppingPrefixLength(length, from: child) {
        case .empty: return .empty
        case let remaining: return wrap(remaining)
        }
    }
    switch text {
    case .empty: return .empty
    case let .plain(string), let .formula(string):
        let nsString = string as NSString
        return nsString.length <= length ? .empty : .plain(nsString.substring(from: length))
    case .image, .textButton, .textCustomEmoji: return text
    case let .bold(inner): return dropAndWrap(inner, RichText.bold)
    case let .italic(inner): return dropAndWrap(inner, RichText.italic)
    case let .underline(inner): return dropAndWrap(inner, RichText.underline)
    case let .strikethrough(inner): return dropAndWrap(inner, RichText.strikethrough)
    case let .fixed(inner): return dropAndWrap(inner, RichText.fixed)
    case let .url(inner, url, webpageId): return dropAndWrap(inner) { .url(text: $0, url: url, webpageId: webpageId) }
    case let .email(inner, email): return dropAndWrap(inner) { .email(text: $0, email: email) }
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
    case let .subscript(inner): return dropAndWrap(inner, RichText.subscript)
    case let .superscript(inner): return dropAndWrap(inner, RichText.superscript)
    case let .marked(inner): return dropAndWrap(inner, RichText.marked)
    case let .phone(inner, phone): return dropAndWrap(inner) { .phone(text: $0, phone: phone) }
    case let .anchor(inner, name): return dropAndWrap(inner) { .anchor(text: $0, name: name) }
    case let .textAutoEmail(inner): return dropAndWrap(inner, RichText.textAutoEmail)
    case let .textAutoPhone(inner): return dropAndWrap(inner, RichText.textAutoPhone)
    case let .textAutoUrl(inner): return dropAndWrap(inner, RichText.textAutoUrl)
    case let .textBankCard(inner): return dropAndWrap(inner, RichText.textBankCard)
    case let .textTonAddress(inner): return dropAndWrap(inner, RichText.textTonAddress)
    case let .textBotCommand(inner): return dropAndWrap(inner, RichText.textBotCommand)
    case let .textCashtag(inner): return dropAndWrap(inner, RichText.textCashtag)
    case let .textHashtag(inner): return dropAndWrap(inner, RichText.textHashtag)
    case let .textMention(inner): return dropAndWrap(inner, RichText.textMention)
    case let .textMentionName(inner, peerId): return dropAndWrap(inner) { .textMentionName(text: $0, peerId: peerId) }
    case let .textSpoiler(inner): return dropAndWrap(inner, RichText.textSpoiler)
    case let .textDate(inner, date, format): return dropAndWrap(inner) { .textDate(text: $0, date: date, format: format) }
    }
}

func markdownHasDisplayableContent(_ text: RichText) -> Bool {
    return markdownContainsContent(text, policy: MarkdownDisplayableContent.self)
}

func markdownIsWhitespaceOnly(_ text: RichText) -> Bool {
    return !markdownContainsContent(text, policy: MarkdownNonWhitespaceContent.self)
}

private protocol MarkdownContentPolicy {
    static var ignoresWhitespace: Bool { get }
}
private enum MarkdownDisplayableContent: MarkdownContentPolicy {
    static let ignoresWhitespace = false
}
private enum MarkdownNonWhitespaceContent: MarkdownContentPolicy {
    static let ignoresWhitespace = true
}

private func markdownContainsContent<Policy: MarkdownContentPolicy>(_ text: RichText, policy: Policy.Type) -> Bool {
    switch text {
    case .empty: return false
    case let .plain(string), let .formula(string): return Policy.ignoresWhitespace ? !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : !string.isEmpty
    case let .bold(child), let .italic(child), let .underline(child), let .strikethrough(child),
         let .fixed(child), let .subscript(child), let .superscript(child), let .marked(child),
         let .anchor(child, _), let .url(child, _, _), let .email(child, _), let .phone(child, _),
         let .textAutoEmail(child), let .textAutoPhone(child), let .textAutoUrl(child),
         let .textBankCard(child), let .textTonAddress(child), let .textBotCommand(child),
         let .textCashtag(child), let .textHashtag(child), let .textMention(child),
         let .textMentionName(child, _), let .textSpoiler(child), let .textDate(child, _, _):
        return markdownContainsContent(child, policy: policy)
    case let .concat(items): return items.contains { markdownContainsContent($0, policy: policy) }
    case .image, .textButton: return true
    case let .textCustomEmoji(_, alt): return Policy.ignoresWhitespace || !alt.isEmpty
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
        return baseName.isEmpty ? fileName : baseName
    }
    let baseName = fileURL.deletingPathExtension().lastPathComponent
    return baseName.isEmpty ? fileURL.lastPathComponent : baseName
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
    case let .title(text), let .header(text), let .subheader(text), let .heading(text, _): return text.plainText
    default: return nil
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

@available(macOS 12.0, *)
private struct MarkdownSpan {
    var text: String
    let run: DocumentMarkdownText.Run
}

@available(macOS 12.0, *)
private func markdownTrimTrailingCodeBlockNewline(_ spans: [MarkdownSpan]) -> [MarkdownSpan] {
    guard let last = spans.last, last.text.utf16.last == 10 else { return spans }
    var result = spans
    let trim = last.text.hasSuffix("\r\n") || last.text.utf16.count == 1 && result.dropLast().last?.text.utf16.last == 13
    for _ in 0 ..< (trim ? 2 : 1) {
        let index = result.count - 1
        let source = result[index].text as NSString
        result[index].text = source.substring(to: source.length - 1)
        if result[index].text.isEmpty { result.removeLast() }
    }
    return result
}

@available(macOS 12.0, *)
private func markdownTableColumnAlignment(_ column: PresentationIntent.TableColumn) -> TableHorizontalAlignment {
    switch column.alignment {
    case .left: return .left
    case .center: return .center
    case .right: return .right
    @unknown default:
        return .left
    }
}

@available(macOS 12.0, *)
private final class MarkdownIntentNode {
    let identity: Int
    let kind: PresentationIntent.Kind
    
    private(set) var children: [MarkdownIntentNode] = []
    private var childIdentities: Set<Int> = []
    var spans: [MarkdownSpan] = []

    init(identity: Int, kind: PresentationIntent.Kind) {
        self.identity = identity
        self.kind = kind
    }

    func append(child: MarkdownIntentNode) {
        if self.childIdentities.insert(child.identity).inserted {
            self.children.append(child)
        }
    }
    

}
