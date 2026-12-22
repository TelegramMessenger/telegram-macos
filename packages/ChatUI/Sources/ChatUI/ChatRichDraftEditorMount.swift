import AppAnalytics
import ChatCore
import ChatInputPanel
import Cocoa
import InlineStickerLayer
import InAppSettings
import InputDataUI
import InputView
import Localization
import LoomCore
import LoomAppKit
import LoomUI
import Postbox
import RichTextEditorCore
import RichTextEditorViews
import TelegramCore
import TelegramTheme

@available(macOS 12, *)
final class ChatRichDraftEditorMount: ChatInputRichDraftPreview {
    private static let source = LoomScreenSource.bundled(id: "chat.input.rich-draft", bundle: .module)
    let screen: LoomEmbeddedScreen
    private let editor = RichTextEditorView(frame: .zero)
    private var presentationTheme = theme
    private weak var chatInteraction: ChatInteraction?
    private var mediaCache: [String: Media] = [:]
    private var configured = false
    private var publishedViewport: Value = .null

    var maxContentHeight: CGFloat = ChatRichDraftPreviewDefaults.maximumHeight
    var onSend: (() -> Void)?
    var onEditorHeightChange: (() -> Void)?
    var onEditorContentChange: (() -> Void)?

    var editorResponder: NSResponder? { editor.inputResponder }
    var isInlineEditing: Bool { true }
    var richDraftVInset: CGFloat { CGFloat(screen.view.runtime.value(of: "verticalInset")?.asDouble ?? 0) }

    init?() {
        let control = ChatInputHostedView(editor.view)
        let environment = InputDataUIHooks.shared.loomEnvironment(theme) ?? LoomUIEnvironment {
            LoomUIContext(theme: .light, localize: { translate(key: $0, []) })
        }
        guard let screen = LoomEmbeddedScreen(Self.source, environment: environment, account: nil, frame: .zero,
                                              media: { element, _ in
            element.style.image == "chat.rich-draft.editor" ? control : nil
        }, automaticallyUpdatesAppearance: false, prefetchImages: false, rendersInitially: false) else { return nil }
        self.screen = screen
    }

    func currentOutgoing() -> [RichTextOutgoingBlock]? { editor.outgoingBlocks() }
    func currentMedia() -> [String: Media] { mediaCache }
    func reseedEditorOnNextUpdate() { _ = screen.view.runtime.handle("requestReseed", []) }
    func undoInline() { editor.undo() }
    func redoInline() { editor.redo() }

    func update(instantPage: InstantPage, width: CGFloat, chatInteraction: ChatInteraction?, theme presentationTheme: TelegramPresentationTheme) -> CGFloat {
        self.chatInteraction = chatInteraction
        self.presentationTheme = presentationTheme
        screen.presentationOverride = presentationTheme
        if !configured {
            configured = true
            configure()
        }
        editor.editorAppearance = presentationTheme.colors.richTextEditorAppearance
        let runtime = screen.view.runtime
        if runtime.handle("prepareSeed", [.double(width), .double(editor.frame.height)]),
           let size = runtime.value(of: "seedSize")?.asList,
           size.count == 2, let width = size[0].asDouble, let height = size[1].asDouble {
            editor.setFrameSize(NSSize(width: width, height: height))
        }
        let focused = (screen.view.window?.firstResponder as? NSView).map { $0 === editor.view || $0.isDescendant(of: editor.view) } ?? false
        if runtime.handle("receiveDraft", [.bool(focused)]), let seed = runtime.value(of: "seed")?.asString, seed != "keep" {
            let (blocks, media) = richTextOutgoing(from: instantPage)
            mediaCache = media
            editor.setOutgoingBlocks(blocks)
            if seed == "reset" { editor.removeAllUndoActions() }
            editor.moveCaretToEnd()
        }
        return relayout(width: width)
    }

    func relayout(width: CGFloat) -> CGFloat {
        let runtime = screen.view.runtime
        guard runtime.handle("layoutDraft", [.double(width), .double(editor.contentHeight), .double(maxContentHeight)]),
              let viewport = runtime.value(of: "viewport"),
              case let .record(metrics) = viewport else { return 0 }
        if viewport != publishedViewport {
            publishedViewport = viewport
            screen.view.updateNow()
        }
        return CGFloat(metrics["height"]?.asDouble ?? 0)
    }

    private func configure() {
        editor.isScrollEnabled = true
        editor.showsScroller = false
        editor.showsTableControls = false
        editor.pasteFragmentProvider = { richTextBlocksFromInAppPasteboard() }
        editor.withPasteContext = { [weak self] paste in
            let presentation = Analytics.shared.unresolvedContext().beginPresentation()
            defer { presentation.end() }
            self?.chatInteraction?.excludeRichTextDraftAnalytics()
            paste()
        }
        editor.onReturnKey = { [weak self] in
            guard let self, let event = Platform.current.input.nativeEvent, FastSettings.checkSendingAbility(keyCode: event.keyCode, modifierFlags: event.modifierFlags.rawValue, isKeyEvent: event.type == .keyDown || event.type == .keyUp) else { return false }
            self.onSend?()
            return true
        }
        editor.onContentHeightChange = { [weak self] in self?.onEditorHeightChange?() }
        editor.onFormatStateChange = { [weak self] in self?.onEditorContentChange?() }
        if let context = chatInteraction?.interactionContext {
            editor.registerEmojiLayerProvider { id, size in
                guard let fileId = Int64(id) else { return nil }
                let emoji = TextInputTextCustomEmojiAttribute(fileId: fileId, file: nil, emoji: "")
                let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: emoji, size: size)
                return EditorEmojiLayer(layer, hosted: { layer.superview = $0 }, setPlayable: { layer.isPlayable = $0 })
            }
        }
        RichTextEditorCoordinator.installSyntaxHighlighter(on: editor, theme: { [weak self] in
            self?.presentationTheme ?? theme
        })
        if let interaction = chatInteraction {
            let context = interaction.interactionContext
            RichTextEditorCoordinator.installMediaTiles(on: editor, context: context, allowsBlank: false, media: { [weak self] in
                self?.mediaCache[$0]
            })
            editor.registerMediaGroupSliderProvider { [weak self] mediaIDs, width in
                RichTextEditorCoordinator.makeSliderView(mediaIDs: mediaIDs, width: width, media: { self?.mediaCache[$0] }, context: context)
            }
        }

        editor.spoilerEffectProvider = { _ in RichEditorSpoilerEffect() }
        editor.contentMargin = 0
    }
}
