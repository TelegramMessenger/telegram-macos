import AppKit
import LoomCore
import LoomUI
import PlatformServices
import RichTextEditorCore
import struct RichTextEditorCore.Document

@available(macOS 12, *)
public struct EditorMediaContext {
    public let blockID: String
    public let kind: String
}

@available(macOS 12, *)
public struct EditorEmojiLayer {
    let layer: CALayer
    let hosted: (NSView?) -> Void
    let setPlayable: (Bool) -> Void

    public init(_ layer: CALayer, hosted: @escaping (NSView?) -> Void = { _ in }, setPlayable: @escaping (Bool) -> Void = { _ in }) {
        self.layer = layer
        self.hosted = hosted
        self.setPlayable = setPlayable
    }
}

@available(macOS 12, *)
public final class RichTextEditorView {
    private static let viewportDocument = RichEditorLoom.requiredDocument("rich.editor.viewport")

    public let view: LoomView
    private let scrollView = NSScrollView()
    let canvas = DocumentCanvasSession()
    private var hostedTopClip: CGFloat = 0
    private var previousMaskBounds: Bool?
    private var viewport: Value = .null

    public init(frame: NSRect = .zero) {
        view = LoomView(document: Self.viewportDocument, frame: frame, trust: .app, rendersInitially: false)
        view.backgroundToken = Self.viewportDocument.meta["background"]?.asString ?? "clear"
        view.acceptsFocus = false
        view.usesAppKitAccessibility = true
        view.media = { [weak self] element, _ in
            guard let self else { return nil }
            switch element.style.image {
            case "rich.editor.scroll": return ViewportControl(self.scrollView)
            case "rich.editor.canvas": return ViewportControl(self.canvas.view)
            default: return nil
            }
        }
        view.onHostLayout = { [weak self] in self?.layoutViewport() }
        view.onFrameSizeChange = { [weak self] _, _ in self?.view.needsLayout = true }
        view.onWindowWillChange = { [weak self] _ in self?.onWindowChange?(nil) }
        view.onWindowChange = { [weak self] change in
            if case let .attachment(window) = change { self?.onWindowChange?(window) }
        }

        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        canvas.onContentSizeChange = { [weak self] in
            self?.view.needsLayout = true
            self?.onContentHeightChange?()
        }
        canvas.onCaretMoved = { [weak self] in self?.scrollCaretToVisible() }
        layoutViewport()
    }

    public var frame: NSRect {
        get { view.frame }
        set { view.frame = newValue }
    }
    public var bounds: NSRect { view.bounds }
    public var window: NSWindow? { view.window }

    public func setFrameSize(_ size: NSSize) { view.setFrameSize(size) }
    public func layoutSubtreeIfNeeded() { view.layoutSubtreeIfNeeded() }
    public func convert(_ rect: NSRect, to target: NSView?) -> NSRect { view.convert(rect, to: target) }

    public var onWindowChange: ((NSWindow?) -> Void)?
    public var onScrollToVisible: ((NSRect) -> Bool)?

    public var editorAppearance: EditorAppearance {
        get { canvas.editorAppearance }
        set { canvas.editorAppearance = newValue }
    }

    public var contentMargin: CGFloat {
        get { canvas.contentMargin }
        set { canvas.contentMargin = newValue; view.needsLayout = true }
    }

    public var isScrollEnabled: Bool = true {
        didSet {
            guard oldValue != isScrollEnabled else { return }
            layoutViewport()
        }
    }

    public var showsScroller: Bool = true {
        didSet {
            guard oldValue != showsScroller else { return }
            layoutViewport()
        }
    }

    public var contentHeight: CGFloat { max(canvas.documentHeight, 0) }

    public var onContentHeightChange: (() -> Void)?

    public var inputResponder: NSResponder { canvas.view }

    public var onReturnKey: (() -> Bool)? {
        get { canvas.onReturnKey }
        set { canvas.onReturnKey = newValue }
    }

    public func outgoingBlocks() -> [RichTextOutgoingBlock] { canvas.outgoingBlocks() }

    public var document: Document {
        get { Document(blocks: canvas.currentBlocks()) }
        set {
            var blocks = newValue.blocks
            if blocks.isEmpty { blocks = [.paragraph(ParagraphBlock(id: BlockID.generate()))] }
            canvas.setBlocks(blocks, width: bounds.width)
            view.needsLayout = true
        }
    }

    public func setOutgoingBlocks(_ blocks: [RichTextOutgoingBlock]) {
        canvas.setOutgoingBlocks(blocks, width: bounds.width)
        view.needsLayout = true
    }

    public func setHostedTopClip(_ clip: CGFloat) {
        guard hostedTopClip != clip else { return }
        hostedTopClip = clip
        view.needsLayout = true
    }

    private func layoutViewport() {
        let width = bounds.width
        canvas.setParagraphsWidthIfNeeded(width)
        if canvas.bounds.width != width {
            canvas.setFrameSize(CGSize(width: width, height: canvas.frame.height))
        }
        canvas.layoutSubtreeIfNeeded()
        let runtime = view.runtime
        guard runtime.handle("layoutViewport", [
            .double(width), .double(bounds.height), .double(canvas.documentHeight),
            .bool(isScrollEnabled), .bool(showsScroller), .double(hostedTopClip)
        ]), let next = runtime.value(of: "viewport"), case let .record(metrics) = next else { return }

        let scrolls = metrics["scrolls"]?.isTruthy == true
        if scrolls {
            scrollView.hasVerticalScroller = metrics["scroller"]?.isTruthy == true
        } else if scrollView.documentView === canvas.view {
            scrollView.documentView = nil
        }

        if next != viewport {
            viewport = next
            updateMask(clips: metrics["clips"]?.isTruthy == true)
            view.updateNow()
        }

        if scrolls {
            if scrollView.documentView !== canvas.view { scrollView.documentView = canvas.view }
            let canvasHeight = metrics["canvasHeight"]?.asFiniteDouble ?? 0
            canvas.frame = CGRect(x: 0, y: 0, width: width, height: canvasHeight)
        }
        canvas.layoutSubtreeIfNeeded()
    }

    private func updateMask(clips: Bool) {
        if clips, previousMaskBounds == nil {
            previousMaskBounds = view.layer?.masksToBounds ?? false
            view.layer?.masksToBounds = true
        } else if !clips, let previousMaskBounds {
            view.layer?.masksToBounds = previousMaskBounds
            self.previousMaskBounds = nil
        }
    }

    public func toggleBold() { canvas.toggleBold() }
    public func toggleItalic() { canvas.toggleItalic() }
    public func toggleStrikethrough() { canvas.toggleStrikethrough() }
    public func toggleUnderline() { canvas.toggleUnderline() }
    public func toggleInlineCode() { canvas.toggleInlineCode() }
    public func toggleSpoiler() { canvas.toggleSpoiler() }
    public var spoilerEffectProvider: ((CGSize) -> SpoilerEffect)? {
        get { canvas.spoilerEffectProvider }
        set { canvas.spoilerEffectProvider = newValue }
    }
    public func setParagraphStyle(_ name: ParagraphStyleName) { canvas.setParagraphStyle(name) }
    public func makeCodeBlock() { canvas.makeCodeBlock() }
    public var isCaretInCodeBlock: Bool { canvas.isCaretInCodeBlock() }
    public var caretCodeBlockLanguage: String? { canvas.caretCodeBlockLanguage() }
    public func setCodeBlockLanguage(_ language: String?) { canvas.setCodeBlockLanguage(language) }
    public var onCodeCopied: (() -> Void)? {
        get { canvas.onCodeCopied }
        set { canvas.onCodeCopied = newValue }
    }
    public var onCodeHeaderClicked: (() -> Void)? {
        get { canvas.onCodeHeaderClicked }
        set { canvas.onCodeHeaderClicked = newValue }
    }
    public func registerSyntaxHighlighter(
        _ provider: ((_ language: String, _ text: String,
                      _ completion: @escaping ([RichTextSyntaxToken]?) -> Void) -> Void)?
    ) {
        canvas.syntaxHighlighter = provider
        canvas.scheduleSyntaxHighlightPass()
    }
    public func wrapInBlockQuote() { canvas.wrapInBlockQuote() }
    public func makePullQuote() { canvas.makePullQuote() }
    public func setList(_ marker: ListMarker?) { canvas.setList(marker) }
    public func undo() { canvas.effectiveUndoManager?.undo() }
    public func redo() { canvas.effectiveUndoManager?.redo() }
    public func removeAllUndoActions() { canvas.effectiveUndoManager?.removeAllActions() }

    public var hasSelection: Bool { canvas.selFrom != canvas.selTo }
    public func selectedBlocks() -> [Block] { canvas.selectedFragment() }
    public func replaceSelection(with blocks: [Block]) { canvas.insertFragment(blocks) }

    public func insertTableRowAbove() { canvas.insertTableRowAbove() }
    public func insertTableRowBelow() { canvas.insertTableRowBelow() }
    public func deleteTableRow() { canvas.deleteTableRow() }
    public func insertTableColumnLeft() { canvas.insertTableColumnLeft() }
    public func insertTableColumnRight() { canvas.insertTableColumnRight() }
    public func deleteTableColumn() { canvas.deleteTableColumn() }
    public func setTableColumnAlignment(_ alignment: TextAlignment) { canvas.setTableColumnAlignment(alignment) }
    public func setTableCellHighlight(_ color: NSColor) { canvas.setTableCellBackground(color.rgba) }
    public func removeTableCellHighlight() { canvas.setTableCellBackground(nil) }
    public func toggleTableBordered() { canvas.toggleTableBordered() }
    public func toggleTableCompact() { canvas.toggleTableCompact() }
    public var isCaretTableBordered: Bool { canvas.activeTable()?.box.bordered ?? true }
    public var isCaretTableCompact: Bool { canvas.activeTable()?.box.compact ?? false }
    public var isCaretInTable: Bool { canvas.activeTable() != nil }

    public var showsTableControls: Bool {
        get { canvas.showsTableControls }
        set { canvas.showsTableControls = newValue }
    }

    public var pasteFragmentProvider: (() -> [Block]?)? {
        get { canvas.hostPasteFragmentProvider }
        set { canvas.hostPasteFragmentProvider = newValue }
    }

    public var withPasteContext: ((() -> Void) -> Void)? {
        get { canvas.withPasteContext }
        set { canvas.withPasteContext = newValue }
    }

    public func insertTable(rows: Int, cols: Int) { canvas.insertTable(rows: rows, columns: cols) }

    public func insertButtonRow(with button: ButtonRef) { canvas.insertButtonRow(with: button) }
    public var canInsertButtonRow: Bool { canvas.canInsertButtonRow }
    public func insertInlineButton(with button: ButtonRef) { canvas.insertInlineButton(with: button) }
    public var canInsertInlineButton: Bool { canvas.canInsertInlineButton }
    public var onEditButtonRequested: ((_ button: ButtonRef, _ isBlockPill: Bool, _ completion: @escaping (ButtonRef?) -> Void) -> Void)? {
        get { canvas.buttonEditRequested }
        set { canvas.buttonEditRequested = newValue }
    }

    public func currentLink() -> String? { canvas.currentLink() }
    public func selectedText() -> String { canvas.selectedText() }
    public func applyLink(text: String, url: String?) { canvas.applyLink(text: text, url: url) }
    public var hasStructuralTableSelection: Bool { canvas.tableSelection != nil }

    public func indent() { canvas.indent() }
    public func outdent() { canvas.outdent() }

    public func insertText(_ text: String) { canvas.commitText(text) }
    public func insertEmoji(id: String, altText: String? = nil) { canvas.insertEmoji(id: id, altText: altText) }
    public func insertFormula(latex: String) { canvas.insertFormula(latex: latex) }
    public func currentFormula() -> String? { canvas.currentFormula() }
    public func registerEmojiLayerProvider(_ provider: @escaping (_ id: String, _ size: CGSize) -> EditorEmojiLayer?) { canvas.emojiLayerProvider = provider }

    public func insertMediaBlock(kind: String, mediaID: String) {
        guard let k = MediaKind(rawValue: kind) else { return }
        canvas.insertMediaBlock(kind: k, mediaID: mediaID)
    }
    public func registerMediaBlockViewProvider(_ provider: @escaping (_ kind: String, _ mediaID: String, _ spoiler: Bool, _ width: CGFloat) -> NSView?) {
        canvas.mediaBlockViewProvider = { kind, mediaID, spoiler, width in
            provider(kind, mediaID, spoiler, width).map { HostedMediaBlock(view: $0) }
        }
    }
    public func registerMediaBlockViewResize(_ resize: @escaping (_ view: NSView, _ width: CGFloat, _ maxHeight: CGFloat) -> Bool) {
        canvas.mediaBlockViewResize = { hosted, width, maxHeight in resize(hosted.view, width, maxHeight) }
    }
    public func registerMediaBlockViewTeardown(_ teardown: @escaping (NSView) -> Void) {
        canvas.mediaBlockViewWillRemove = { teardown($0.view) }
    }

    public func insertMediaGroup(kind: String, mediaIDs: [String]) {
        guard let k = MediaGroupKind(rawValue: kind) else { return }
        canvas.insertMediaGroup(kind: k, mediaIDs: mediaIDs)
    }
    public func registerMediaGroupMosaic(_ mosaic: @escaping (_ mediaIDs: [String], _ width: CGFloat) -> [CGRect]) {
        canvas.mediaGroupMosaic = mosaic
    }
    public func registerMediaGroupTileProvider(_ provider: @escaping (_ mediaID: String, _ spoiler: Bool, _ size: CGSize) -> NSView?) {
        canvas.mediaGroupTileProvider = { mediaID, spoiler, size in
            provider(mediaID, spoiler, size).map { HostedMediaBlock(view: $0) }
        }
    }
    public func registerMediaGroupSliderProvider(_ provider: @escaping (_ mediaIDs: [String], _ width: CGFloat) -> NSView?) {
        canvas.mediaGroupSliderUpdateProvider = { ids, _, width, current in
            provider(ids, width).map { view in current.flatMap { $0.view === view ? $0 : nil } ?? HostedMediaBlock(view: view) }
        }
    }
    public func registerMediaGroupSliderProvider(_ provider: @escaping (_ mediaIDs: [String], _ spoilers: [Bool], _ width: CGFloat, _ view: NSView?) -> NSView?) {
        canvas.mediaGroupSliderUpdateProvider = { ids, spoilers, width, current in
            provider(ids, spoilers, width, current?.view).map { view in current.flatMap { $0.view === view ? $0 : nil } ?? HostedMediaBlock(view: view) }
        }
    }
    public func registerMediaControlsProvider(_ provider: @escaping (MediaControlsContext) -> NSView?) {
        canvas.mediaControlsProvider = { context in provider(context).map { HostedMediaControls(view: $0, context: context) } }
    }
    public func addMediaToGroup(groupID: String, mediaIDs: [String]) {
        canvas.addMediaToGroup(groupID: BlockID(groupID), mediaIDs: mediaIDs)
    }
    public func replaceGroupMedia(groupID: String, index: Int, newMediaID: String) {
        canvas.replaceGroupMedia(groupID: groupID, index: index, newMediaID: newMediaID)
    }
    public func replaceMedia(blockID: String, newMediaID: String) {
        canvas.replaceMedia(blockID: blockID, newMediaID: newMediaID)
    }
    public func setMediaGroupKind(groupID: String, kind: String) {
        guard let k = MediaGroupKind(rawValue: kind) else { return }
        canvas.setMediaGroupKind(groupID: BlockID(groupID), kind: k)
    }
    public func convertMediaToGroup(blockID: String, kind: String = "collage", addingMediaIDs: [String]) {
        guard let k = MediaGroupKind(rawValue: kind) else { return }
        canvas.convertMediaToGroup(blockID: BlockID(blockID), kind: k, addingMediaIDs: addingMediaIDs)
    }
    public func removeMediaBlock(blockID: String) { canvas.removeMediaBlock(id: BlockID(blockID)) }

    public func removeCollageTile(groupID: String, index: Int) {
        canvas.removeCollageTile(group: BlockID(groupID), index: index)
    }
    public func mediaID(forBlock blockID: String, tileIndex: Int?) -> String? {
        canvas.mediaID(forBlock: BlockID(blockID), tileIndex: tileIndex)
    }

    public func mediaTileIndex(forBlock blockID: String, controlIndex: Int) -> Int? {
        canvas.mediaTileIndex(forBlock: BlockID(blockID), controlIndex: controlIndex)
    }

    public func isMediaSpoiler(blockID: String, tileIndex: Int?) -> Bool {
        canvas.isMediaSpoiler(blockID: BlockID(blockID), tileIndex: tileIndex)
    }
    public func setMediaSpoiler(blockID: String, tileIndex: Int?, spoiler: Bool) {
        canvas.setMediaSpoiler(blockID: BlockID(blockID), tileIndex: tileIndex, spoiler: spoiler)
    }

    public func selectAll() {
        canvas.selectedGlobalRange = (0, canvas.documentSizeValue)
    }
    public func cut() { canvas.cut(nil) }
    public func copySelection() { canvas.copy(nil) }
    public func paste() { canvas.paste(nil) }

    public func registerContextMenuHandler(_ handler: @escaping (_ location: CGPoint, _ media: EditorMediaContext?, _ hasSelection: Bool, _ event: PlatformInputEvent) -> Bool) {
        canvas.contextMenuRequested = handler
    }

    public var menuPresenter: ((RichTextEditorMenuRequest) -> Void)? {
        get { canvas.menuPresenter }
        set { canvas.menuPresenter = newValue }
    }

    public func makeEditorFirstResponder() {
        _ = window?.makeFirstResponder(canvas.view)
    }

    public func handleKeyDuringComposition(_ event: PlatformInputEvent) -> Bool {
        guard canvas.hasMarkedText(), let event = event as? NSEvent else { return false }
        canvas.view.keyDown(with: event)
        return true
    }

    public func scrollCaretToVisible() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.window != nil else { return }
            let rect = self.canvas.view.convert(self.canvas.currentCaretRect(), to: self.view)
            guard rect.height > 0 else { return }
            let target = rect.insetBy(dx: 0, dy: -10)
            _ = self.onScrollToVisible?(target) ?? self.view.scrollToVisible(target)
        }
    }

    public func moveCaretToEnd() { canvas.moveCaretToEnd() }

    public var selectedRange: (Int, Int) {
        get { canvas.selectedGlobalRange }
        set { canvas.selectedGlobalRange = newValue }
    }

    public func currentFormatState() -> CharacterFormatState { canvas.currentCharacterFormatState() }
    public func currentParagraphFormatState() -> ParagraphFormatState { canvas.currentParagraphFormatState() }

    public var onFormatStateChange: (() -> Void)? {
        get { canvas.onSelectionOrFormatChange }
        set { canvas.onSelectionOrFormatChange = newValue }
    }
}

private final class ViewportControl: LoomNativeControl {
    let view: NSView

    init(_ view: NSView) { self.view = view }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}
