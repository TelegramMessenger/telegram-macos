import Foundation
import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
enum PendingFormatToggle { case bold, italic, strikethrough, underline, inlineCode, spoiler }

@available(macOS 12, *)
func makeBox(for block: Block, mapper: AttributedStringMapper, width: CGFloat) -> CanvasBlock? {
    switch block {
    case .paragraph(let p):  return BlockBox(paragraph: p, mapper: mapper, width: width)
    case .media:             return nil
    case .table(let t):      return TableBlockBox(table: t, mapper: mapper, width: width)
    case .code(let c):       return CodeBlockBox(code: c, mapper: mapper, width: width)
    case .pullQuote(let pq): return PullQuoteBox(pullQuote: pq, mapper: mapper, width: width)
    case .blockQuote(let bq): return BlockQuoteBox(blockQuote: bq, mapper: mapper, width: width)
    case .details:           return nil
    case .buttonRow(let r):  return ButtonRowBox(row: r, mapper: mapper, width: width)
    }
}

@available(macOS 12, *)
public class DocumentEditor {
    let root = BlockStack()
    var boxes: [CanvasBlock] { get { root.boxes } set { root.boxes = newValue } }
    var mapper: AttributedStringMapper

    var explicitAccessibilityLabel: String?

    public var editorAppearance: EditorAppearance = .default {
        didSet {
            let paletteToken = richTextSyntaxPaletteToken(editorAppearance)
            guard editorAppearance != oldValue || syntaxHighlightPaletteToken != paletteToken else { return }
            mapper = AttributedStringMapper(styleSheet: mapper.styleSheet, appearance: editorAppearance, emojiScale: mapper.emojiScale)
            syntaxHighlightPaletteToken = paletteToken
            if !boxes.isEmpty {
                rebuildBoxes(currentModelBlocks(), width: lastLayoutWidth)
                if let start = markedTextState?.range.location, let (region, local) = leafRegion(containingGlobal: start), local < region.length {
                    markedTextState?.attributes = region.layout.attributedString.attributes(at: local, effectiveRange: nil)
                }
            }
            appearanceDidChange()
            needsDisplay = true
        }
    }

    var onContentSizeChange: (() -> Void)?

    public var onReturnKey: (() -> Bool)?

    var anchor = 0
    var head = 0
    var verticalGoal: CGFloat?
    typealias EditSnapshot = (blocks: [CanvasModelBlock], anchor: Int, head: Int)
    var markedTextState: (
        range: NSRange,
        attributes: [NSAttributedString.Key: Any],
        original: EditSnapshot
    )?
    var isUpdatingTextInput = false

    var documentHasSpoilers = false
    public var mediaGroupMosaic: ((_ mediaIDs: [String], _ width: CGFloat) -> [CGRect])?
    var selectedCollageTile: (group: BlockID, index: Int)?

    var lastLayoutWidth: CGFloat = 0
    var effectiveWidth: CGFloat { lastLayoutWidth > 0 ? lastLayoutWidth : (hostWidth > 0 ? hostWidth : 320) }

    private(set) var documentSize = 0
    public var hasSelection: Bool { anchor != head }
    public var hasStructuralTableSelection: Bool { tableSelection != nil }
    var selFrom: Int { min(anchor, head) }
    var selTo: Int { max(anchor, head) }

    var tableSelection: (table: BlockID, kind: TableStructuralSelection)? {
        didSet { needsDisplay = true }
    }
    var pasteboard: TextPasteboard = PlatformPasteboardAdapter()
    lazy var tokenizer = DocumentTokenizer(canvas: self)
    var undoManagerOverride: UndoManager?
    private let ownUndoManager = UndoManager()
    var effectiveUndoManager: UndoManager? { undoManagerOverride ?? ownUndoManager }
    public var undoManager: UndoManager? { effectiveUndoManager }

    enum UndoCoalescing { case typing, deleting, none }
    var openUndoRun: (kind: UndoCoalescing, caret: Int)?
    func breakUndoCoalescing() { openUndoRun = nil }

    var contentMargin: CGFloat = CanvasMetrics.pageMargin {
        didSet { guard oldValue != contentMargin else { return }; needsLayout = true }
    }

    public var hostPasteFragmentProvider: (() -> [Block]?)?
    public var withPasteContext: ((() -> Void) -> Void)?
    public var hostPasteFallback: (() -> Void)?

    var pendingFormatToggles: Set<PendingFormatToggle> = []
    var isCollapsedTextCaret: Bool { tableSelection == nil && selFrom == selTo }
    public var onSelectionOrFormatChange: (() -> Void)?
    var onCaretMoved: (() -> Void)?

    var syntaxHighlighter: ((String, String, @escaping ([RichTextSyntaxToken]?) -> Void) -> Void)?
    var syntaxHighlightCache: [CodeHighlightSpec: CachedSyntaxHighlight] = [:]
    var inFlightSyntaxHighlightSpecs: [CodeHighlightSpec: String] = [:]
    var syntaxHighlightPaletteToken: String = richTextSyntaxPaletteToken(.default)
    var syntaxHighlightDebounceInterval: TimeInterval = 0.3
    var pendingSyntaxHighlightWork: DispatchWorkItem?
    var codeHighlightRepaintCount: Int = 0
    public var buttonEditRequested: ((_ button: ButtonRef, _ isBlockPill: Bool, _ completion: @escaping (ButtonRef?) -> Void) -> Void)? {
        didSet { stampButtonRowAffordances() }
    }

    init(mapper: AttributedStringMapper = AttributedStringMapper()) {
        self.mapper = mapper
        self.editorAppearance = mapper.appearance
        ownUndoManager.levelsOfUndo = 100
    }

    var hostWidth: CGFloat { 0 }
    var countedMarkers: (markers: [[Int]], extraCharacters: [Int]) = ([], [])
    var needsLayout = false
    var needsDisplay = false
    func appearanceDidChange() {}
    func takeFocus() {}
    func discardMarkedText() {}
    func selectionWillBeReported() {}
    func postAccessibilitySelectionChanged() {}
    func postAccessibilityValueChanged() {}
    func dropHostedMedia(_ block: String, tile: Int?, controls: Bool) {}
    func syncHostedMedia() {}

    func recomputeDocumentHasSpoilers() {
        documentHasSpoilers = root.containsTextLayout(where: { $0.hasSpoilers })
    }

    func layoutBlocks() -> CGFloat {
        if hostWidth > 0 { lastLayoutWidth = hostWidth }
        for case let media as MediaControlsProviding in boxes { media.contentMargin = contentMargin }
        indentTextBehindLongNumbers()
        let contentHeight = root.layout(origin: CGPoint(x: contentMargin, y: 0),
                                        width: max(hostWidth - contentMargin * 2, 1))
        for case let t as TableBlockBox in boxes { t.recompute() }
        for case let bq as BlockQuoteBox in boxes { bq.recompute() }
        return contentHeight
    }

    func clampGlobal(_ n: Int) -> Int { min(max(n, 0), documentSize) }

    func resolveBox(at pos: Int) -> (box: CanvasBlock, local: Int, index: Int)? {
        guard let first = boxes.first else { return nil }
        guard let index = root.lastNodeIndex(startingAtOrBefore: pos) else { return (first, 0, 0) }
        let box = boxes[index]
        if pos > box.textStart + box.textLength {
            if index + 1 < boxes.count { return (boxes[index + 1], 0, index + 1) }
            return (box, box.textLength, index)
        }
        return (box, max(0, pos - box.textStart), index)
    }

    private func autoScrollCaretTableIntoView() {
        guard let index = root.lastNodeIndex(startingAtOrBefore: head),
              let table = boxes[index] as? TableBlockBox,
              table.maxScrollX > 0,
              let loc = table.cellLocation(containing: head) else {
            return
        }
        if table.scrollToReveal(column: loc.column) {
            table.recompute()
            needsLayout = true
            needsDisplay = true
        }
    }

    func currentCaretRect() -> CGRect { caretRect(forGlobal: head) }

    func setBlocks(_ blocks: [Block], width: CGFloat) {
        setModelBlocks(blocks.map { .core($0) }, width: width)
    }

    func setModelBlocks(_ blocks: [CanvasModelBlock], width: CGFloat) {
        unmark()
        rebuildBoxes(blocks, width: width)
    }

    func rebuildBoxes(_ blocks: [CanvasModelBlock], width: CGFloat) {
        if width > 0 { lastLayoutWidth = width }
        breakUndoCoalescing()
        boxes = blocks.compactMap { modelBlock -> CanvasBlock? in
            switch modelBlock {
            case .core(let block):
                return makeBox(for: block, mapper: mapper, width: width)
            case .media(let m):
                return MediaBlockBox(media: m, mapper: mapper, width: width)
            case .mediaGroup(let g):
                let box = MediaGroupBlockBox(group: g, mapper: mapper, width: width)
                box.mosaicProvider = mediaGroupMosaic
                return box
            }
        }
        recomputeSpans()
        anchor = min(anchor, documentSize); head = min(head, documentSize)
        recomputeDocumentHasSpoilers()
        reapplyCachedSyntaxHighlights()
        scheduleSyntaxHighlightPass()
        invalidateIntrinsicContentSize(); needsLayout = true; needsDisplay = true
    }

    func setOutgoingBlocks(_ blocks: [RichTextOutgoingBlock], width: CGFloat) {
        let model: [CanvasModelBlock] = blocks.compactMap { block in
            switch block {
            case .paragraph, .table, .code, .pullQuote, .blockQuote, .buttonRow:
                return block.coreBlock.map(CanvasModelBlock.core)
            case let .media(kind, mediaID, caption, spoiler):
                guard let k = MediaKind(rawValue: kind) else { return nil }
                return .media(MediaBlock(id: BlockID.generate(), kind: k, mediaID: mediaID, caption: caption, spoiler: spoiler))
            case let .mediaGroup(kind, mediaIDs, caption, spoilers):
                guard let k = MediaGroupKind(rawValue: kind) else { return nil }
                return .mediaGroup(MediaGroupBlock(id: BlockID.generate(), kind: k, mediaIDs: mediaIDs, caption: caption, spoilers: spoilers))
            }
        }
        setModelBlocks(model.isEmpty ? [.core(.paragraph(ParagraphBlock(id: BlockID.generate())))] : model, width: width)
    }

    func currentModelBlocks() -> [CanvasModelBlock] { boxes.map { $0.currentModelBlock() } }

    func currentBlocks() -> [Block] {
        currentModelBlocks().compactMap { if case .core(let b) = $0 { return b } else { return nil } }
    }

    public func outgoingBlocks() -> [RichTextOutgoingBlock] {
        currentModelBlocks().compactMap { block in
            switch block {
            case .core(let core):
                return RichTextOutgoingBlock(core: core)
            case .media(let m):
                return .media(kind: m.kind.rawValue, mediaID: m.mediaID, caption: m.caption, spoiler: m.spoiler)
            case .mediaGroup(let g):
                return .mediaGroup(kind: g.kind.rawValue, mediaIDs: g.mediaIDs, caption: g.caption, spoilers: g.spoilers)
            }
        }
    }

    func recomputeSpans() {
        documentSize = root.recompute(baseOffset: 0)
        for case let t as TableBlockBox in boxes { t.recompute() }
        for case let bq as BlockQuoteBox in boxes { bq.recompute() }
        stampButtonRowAffordances()
    }

    func recomputeSpans(afterEditing box: CanvasBlock) {
        if box is BlockBox, let editedIndex = root.boxes.firstIndex(where: { $0 === box }) {
            var pos = box.nodeStart - 1
            for index in editedIndex ..< root.boxes.count {
                let current = root.boxes[index]
                let expectedStart = pos + 1
                if current.nodeStart != expectedStart {
                    current.nodeStart = expectedStart
                    if let t = current as? TableBlockBox {
                        t.recompute()
                    } else if let bq = current as? BlockQuoteBox {
                        bq.recompute()
                    }
                }
                pos += current.nodeSize
            }
            documentSize = pos
        } else {
            recomputeSpans()
        }
    }

    func stampButtonRowAffordances() {
        let shows = buttonEditRequested != nil
        forEachButtonRow { $0.showsMenuAffordance = shows }
    }

    func allLeafRegions() -> [LeafTextRegion] { root.leafRegions() }

    func forEachTextRange(from: Int, to: Int, _ visit: (LeafTextRegion, Range<Int>) -> Void) {
        guard from < to else { return }
        let first = root.lastNodeIndex(startingAtOrBefore: from) ?? 0
        for index in first ..< boxes.count {
            let box = boxes[index]
            if box.nodeStart >= to { break }
            for region in box.leafRegions() {
                if let range = region.localRange(from: from, to: to) { visit(region, range) }
            }
        }
    }

    func leafRegion(containingGlobal pos: Int) -> (region: LeafTextRegion, local: Int)? {
        guard let index = root.lastNodeIndex(startingAtOrBefore: pos) else { return nil }
        for r in boxes[index].leafRegions() where pos >= r.globalStart && pos <= r.globalStart + r.length {
            return (r, pos - r.globalStart)
        }
        return nil
    }

    func isCodeLanguagePosition(_ pos: Int) -> Bool {
        guard let ref = leafRegion(containingGlobal: pos)?.region.ref else { return false }
        if case .codeLanguage = ref { return true }
        return false
    }

    func boxIndex(of box: CanvasBlock) -> Int? { boxes.firstIndex { $0 === box } }

    func setParagraphsWidthIfNeeded(_ width: CGFloat) {
        let content = max(width - contentMargin * 2, 1)
        guard let first = boxes.first, abs(first.frame.width - content) > 0.5 || first.frame.width == 0 else { return }
        for box in boxes { box.setWidth(content) }
        recomputeSpans()
        needsLayout = true
    }

    func invalidateIntrinsicContentSize() {
        if hostWidth > 0 { _ = layoutBlocks() }
        onContentSizeChange?()
    }

    func selectionRects(globalFrom: Int, globalTo: Int) -> [CGRect] {
        var rects: [CGRect] = []
        forEachTextRange(from: globalFrom, to: globalTo) { r, range in
            for seg in r.layout.selectionRects(start: range.lowerBound, end: range.upperBound) {
                rects.append(seg.offsetBy(dx: r.canvasOrigin.x, dy: r.canvasOrigin.y))
            }
        }
        return rects
    }

    func closestGlobalPosition(to point: CGPoint) -> Int { root.closestPosition(toCanvasPoint: point) }

    func isGapPosition(_ pos: Int) -> Bool {
        imageBox(atGap: pos) != nil
    }

    func imageBox(atGap pos: Int) -> (box: MediaBlockBox, index: Int)? {
        guard let index = root.lastNodeIndex(startingAtOrBefore: pos) else { return nil }
        let box = boxes[index]
        guard box.nodeStart == pos, let media = box as? MediaBlockBox else { return nil }
        return (media, index)
    }

    func setCaret(global pos: Int) {
        clearTableSelection()
        pendingFormatToggles.removeAll()
        anchor = pos; head = pos
        needsDisplay = true; notifySelectionChanged()
    }

    func setSelectionHead(global pos: Int) {
        clearTableSelection()
        pendingFormatToggles.removeAll()
        head = pos
        needsDisplay = true; notifySelectionChanged()
    }

    var documentSizeValue: Int { documentSize }
    var documentHeight: CGFloat { root.currentHeight }

    func notifySelectionChanged(caretMoved: Bool = true) {
        verticalGoal = nil
        if !isUpdatingTextInput {
            unmark()
        }
        selectionWillBeReported()
        onSelectionOrFormatChange?()
        postAccessibilitySelectionChanged()
        if caretMoved {
            autoScrollCaretTableIntoView()
            onCaretMoved?()
        }
    }
}
