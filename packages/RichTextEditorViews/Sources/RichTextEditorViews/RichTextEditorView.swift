import Colors; import Foundation; import LoomCore; import LoomUI; import PlatformServices
import RichTextEditorCore
import struct RichTextEditorCore.Document

@available(macOS 12, *)
public struct EditorEmojiFrame {
    public let key: String
    public let mode: String
    public let tint: String?
    public let placeholder: Bool
    public let dimensions: CGSize?
    public let registration: FrameSourceRegistration?

    public init(key: String, mode: String = "loop", tint: String? = nil, placeholder: Bool = false,
                dimensions: CGSize? = nil, registration: FrameSourceRegistration? = nil) {
        (self.key, self.mode, self.tint, self.placeholder, self.dimensions, self.registration) = (key, mode, tint, placeholder, dimensions, registration)
    }
}

@available(macOS 12, *)
public final class RichTextEditorView {
    private static let viewportDocument = RichEditorLoom.requiredDocument("rich.editor.viewport")

    private let page: LoomApplicationPage
    public let view: LoomView
    public let canvas = DocumentCanvasSession()
    private var hostedTopClip: CGFloat = 0
    private var previousMaskBounds: Bool?
    private var viewport: Value = .null

    public init(frame: NSRect = .zero) {
        page = LoomApplicationPage(id: nil, document: Self.viewportDocument, context: .init(theme: .light, localize: { $0 }),
                                   initialState: [:], frame: frame, trust: .app, mountsPlatformView: false)
        view = page.view
        page.startSources()
        view.backgroundToken = Self.viewportDocument.meta["background"]?.asString ?? "clear"
        view.acceptsFocus = false
        view.usesAppKitAccessibility = true
        view.hostedViewsFollowScroll = true
        view.media = { [weak self] element, _ in
            element.style.image == "rich.editor.canvas" ? self.map { ViewportControl($0.canvas.view) } : nil
        }
        view.onHostLayout = { [weak self] in self?.layoutViewport() }
        view.onFrameSizeChange = { [weak self] _, _ in self?.view.needsLayout = true }
        view.onWindowWillChange = { [weak self] _ in self?.onWindowChange?(nil) }
        view.onWindowChange = { [weak self] change in
            if case let .attachment(window) = change { self?.onWindowChange?(window) }
        }

        canvas.onContentSizeChange = { [weak self] in
            self?.view.needsLayout = true
            self?.onContentHeightChange?()
        }
        canvas.onCaretMoved = { [weak self] in self?.scrollCaretToVisible() }
        layoutViewport()
    }

    public var onWindowChange: ((LoomHostWindow?) -> Void)?
    public var onScrollToVisible: ((NSRect) -> Bool)?

    public var contentMargin: CGFloat {
        get { canvas.contentMargin }
        set { canvas.contentMargin = newValue; view.needsLayout = true }
    }

    public var isScrollEnabled: Bool = true {
        didSet { if oldValue != isScrollEnabled { layoutViewport() } }
    }

    public var showsScroller: Bool = true {
        didSet { if oldValue != showsScroller { layoutViewport() } }
    }

    public var contentHeight: CGFloat { max(canvas.documentHeight, 0) }

    public var onContentHeightChange: (() -> Void)?

    public var inputResponder: LoomFocusTarget { canvas.view }

    public var document: Document {
        get { Document(blocks: canvas.currentBlocks()) }
        set {
            var blocks = newValue.blocks
            if blocks.isEmpty { blocks = [.paragraph(ParagraphBlock(id: BlockID.generate()))] }
            canvas.setBlocks(blocks, width: view.bounds.width)
        }
    }

    public func setOutgoingBlocks(_ blocks: [RichTextOutgoingBlock]) {
        canvas.setOutgoingBlocks(blocks, width: view.bounds.width)
    }

    public func setHostedTopClip(_ clip: CGFloat) {
        guard hostedTopClip != clip else { return }
        hostedTopClip = clip
        view.needsLayout = true
    }

    private func layoutViewport() {
        let width = view.bounds.width
        canvas.setParagraphsWidthIfNeeded(width)
        if canvas.bounds.width != width {
            canvas.setFrameSize(CGSize(width: width, height: canvas.frame.height))
        }
        canvas.layoutSubtreeIfNeeded()
        guard view.dispatch("layoutViewport", [
            .double(width), .double(view.bounds.height), .double(canvas.documentHeight),
            .bool(isScrollEnabled), .bool(showsScroller), .double(hostedTopClip)
        ]), let next = view.value(of: "viewport"), case let .record(metrics) = next else { return }

        if next != viewport {
            viewport = next
            let clips = metrics["clips"]?.isTruthy == true
            if clips, previousMaskBounds == nil {
                previousMaskBounds = view.layer?.masksToBounds ?? false
                view.layer?.masksToBounds = true
            } else if !clips, let previousMaskBounds {
                view.layer?.masksToBounds = previousMaskBounds
                self.previousMaskBounds = nil
            }
            view.updateNow()
        }
        canvas.layoutSubtreeIfNeeded()
    }

    public func registerSyntaxHighlighter(
        _ provider: ((_ language: String, _ text: String,
                      _ completion: @escaping ([RichTextSyntaxToken]?) -> Void) -> Void)?
    ) {
        canvas.syntaxHighlighter = provider
        canvas.scheduleSyntaxHighlightPass()
    }
    public func setTableCellHighlight(_ color: PlatformColor) { canvas.setTableCellBackground(color.rgba) }
    public func removeTableCellHighlight() { canvas.setTableCellBackground(nil) }
    public var isCaretTableBordered: Bool { canvas.activeTable()?.box.bordered ?? true }
    public var isCaretTableCompact: Bool { canvas.activeTable()?.box.compact ?? false }
    public var isCaretInTable: Bool { canvas.activeTable() != nil }

    public func insertMediaBlock(kind: String, mediaID: String) {
        guard let k = MediaKind(rawValue: kind) else { return }
        canvas.insertMediaBlock(kind: k, mediaID: mediaID)
    }
    public func registerMediaBlockViewProvider(_ provider: @escaping (_ kind: String, _ mediaID: String, _ spoiler: Bool, _ width: CGFloat) -> LoomHost?) {
        canvas.mediaBlockViewProvider = { kind, mediaID, spoiler, width in
            provider(kind, mediaID, spoiler, width).map { HostedMediaBlock(view: $0) }
        }
    }
    public func registerMediaBlockViewResize(_ resize: @escaping (_ view: LoomHost, _ width: CGFloat, _ maxHeight: CGFloat) -> Bool) {
        canvas.mediaBlockViewResize = { hosted, width, maxHeight in resize(hosted.view, width, maxHeight) }
    }
    public func registerMediaBlockViewTeardown(_ teardown: @escaping (LoomHost) -> Void) { canvas.mediaBlockViewWillRemove = { teardown($0.view) } }

    public func insertMediaGroup(kind: String, mediaIDs: [String]) {
        guard let k = MediaGroupKind(rawValue: kind) else { return }
        canvas.insertMediaGroup(kind: k, mediaIDs: mediaIDs)
    }
    public func registerMediaGroupTileProvider(_ provider: @escaping (_ mediaID: String, _ spoiler: Bool, _ size: CGSize) -> LoomHost?) {
        canvas.mediaGroupTileProvider = { mediaID, spoiler, size in
            provider(mediaID, spoiler, size).map { HostedMediaBlock(view: $0) }
        }
    }
    public func registerMediaGroupSliderIndex(_ index: @escaping (LoomHost) -> Int?) { canvas.mediaGroupSliderIndex = index }
    public func registerMediaGroupSliderProvider(_ provider: @escaping (_ mediaIDs: [String], _ spoilers: [Bool], _ width: CGFloat, _ view: LoomHost?) -> LoomHost?) {
        canvas.mediaGroupSliderUpdateProvider = { ids, spoilers, width, current in
            provider(ids, spoilers, width, current?.view).map { view in current.flatMap { $0.view === view ? $0 : nil } ?? HostedMediaBlock(view: view) }
        }
    }
    public func registerMediaControlsProvider(_ provider: @escaping (MediaControlsContext) -> (view: LoomHost, owner: AnyObject)?) {
        canvas.mediaControlsProvider = { context in provider(context).map { HostedMediaControls(view: $0.view, context: context, owner: $0.owner) } }
    }
    public func addMediaToGroup(groupID: String, mediaIDs: [String]) { canvas.addMediaToGroup(groupID: BlockID(groupID), mediaIDs: mediaIDs) }
    public func setMediaGroupKind(groupID: String, kind: String) {
        guard let k = MediaGroupKind(rawValue: kind) else { return }
        canvas.setMediaGroupKind(groupID: BlockID(groupID), kind: k)
    }
    public func convertMediaToGroup(blockID: String, kind: String = "collage", addingMediaIDs: [String]) {
        guard let k = MediaGroupKind(rawValue: kind) else { return }
        canvas.convertMediaToGroup(blockID: BlockID(blockID), kind: k, addingMediaIDs: addingMediaIDs)
    }
    public func removeMediaBlock(blockID: String) { canvas.removeMediaBlock(id: BlockID(blockID)) }

    public func removeCollageTile(groupID: String, index: Int) { canvas.removeCollageTile(group: BlockID(groupID), index: index) }
    public func mediaID(forBlock blockID: String, tileIndex: Int?) -> String? { canvas.mediaID(forBlock: BlockID(blockID), tileIndex: tileIndex) }

    public func mediaTileIndex(forBlock blockID: String, controlIndex: Int) -> Int? { canvas.mediaTileIndex(forBlock: BlockID(blockID), controlIndex: controlIndex) }

    public func isMediaSpoiler(blockID: String, tileIndex: Int?) -> Bool { canvas.isMediaSpoiler(blockID: BlockID(blockID), tileIndex: tileIndex) }
    public func setMediaSpoiler(blockID: String, tileIndex: Int?, spoiler: Bool) { canvas.setMediaSpoiler(blockID: BlockID(blockID), tileIndex: tileIndex, spoiler: spoiler) }

    public func selectAll() { canvas.selectedGlobalRange = (0, canvas.documentSizeValue) }

    public func makeEditorFirstResponder() { _ = view.window?.makeFirstResponder(canvas.view) }

    public func handleKeyDuringComposition(_ event: PlatformInputEvent) -> Bool {
        guard canvas.hasMarkedText() else { return false }
        keyDown(with: event)
        return true
    }

    public func keyDown(with event: PlatformInputEvent) { (canvas.view as? PlatformHost)?.deliver(event) }

    public func scrollCaretToVisible() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.view.window != nil else { return }
            self.view.layoutSubtreeIfNeeded()
            let rect = self.canvas.view.convert(self.canvas.currentCaretRect(), to: self.view)
            guard rect.height > 0 else { return }
            let target = rect.insetBy(dx: 0, dy: -10)
            guard self.onScrollToVisible?(target) == nil else { return }
            let caret = self.view.convert(target, to: self.canvas.view)
            self.page.handle("reveal", [.double(caret.minY), .double(caret.maxY)])
        }
    }
}

final class ViewportControl: LoomHostedControl {}
