import Foundation
import AppAnalytics
import ChatCore
import ChatInputPanel
import InlineStickerLayer
import InAppSettings
import InputDataUI
import InputView
import Localization
import LoomCore
import PlatformServices
import LoomUI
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
    private var mediaCache: [String: EngineMedia] = [:]
    private var configured = false
    private var publishedViewport: Value = .null

    var maxContentHeight: () -> CGFloat = { 180 }
    var onSend: (() -> Void)?
    var onEditorHeightChange: (() -> Void)?
    var onEditorContentChange: (() -> Void)?

    var editorResponder: AnyObject? { editor.inputResponder }
    var isInlineEditing: Bool { true }
    var richDraftVInset: CGFloat { CGFloat(screen.view.value(of: "verticalInset")?.asDouble ?? 0) }

    init?() {
        let control = LoomHostedControl(editor.view)
        let environment = InputDataUIHooks.loomEnvironment(theme) ?? LoomUIEnvironment {
            LoomUIContext(theme: .light, localize: { translate(key: $0, []) })
        }
        guard let screen = LoomEmbeddedScreen(Self.source, environment: environment, account: nil, frame: .zero,
                                              media: { element, _ in
            element.style.image == "chat.rich-draft.editor" ? control : nil
        }, automaticallyUpdatesAppearance: false, prefetchImages: false, rendersInitially: false) else { return nil }
        self.screen = screen
    }

    func currentOutgoing() -> [RichTextOutgoingBlock]? { editor.canvas.outgoingBlocks() }
    func currentMedia() -> [String: EngineMedia] { mediaCache }
    func reseedEditorOnNextUpdate() { _ = screen.view.dispatch("requestReseed", []) }
    func undoInline() { editor.canvas.undoManager?.undo() }
    func redoInline() { editor.canvas.undoManager?.redo() }

    func update(instantPage: InstantPage, width: CGFloat, chatInteraction: ChatInteraction?, theme presentationTheme: TelegramPresentationTheme) -> CGFloat {
        self.chatInteraction = chatInteraction
        self.presentationTheme = presentationTheme
        screen.presentationOverride = presentationTheme
        if !configured {
            configured = true
            configure()
        }
        editor.canvas.editorAppearance = presentationTheme.colors.richTextEditorAppearance
        if screen.view.dispatch("prepareSeed", [.double(width), .double(editor.view.frame.height)]),
           let size = screen.view.value(of: "seedSize")?.asList,
           size.count == 2, let width = size[0].asDouble, let height = size[1].asDouble {
            editor.view.setFrameSize(NSSize(width: width, height: height))
        }
        let focused = screen.view.hostWindow?.hasFocus(in: editor.view) == true
        if screen.view.dispatch("receiveDraft", [.bool(focused)]), let seed = screen.view.value(of: "seed")?.asString, seed != "keep" {
            let (blocks, media) = richTextOutgoing(from: instantPage)
            mediaCache = media
            editor.setOutgoingBlocks(blocks)
            if seed == "reset" { editor.canvas.undoManager?.removeAllActions() }
            editor.canvas.moveCaretToEnd()
        }
        return relayout(width: width)
    }

    func relayout(width: CGFloat) -> CGFloat {
        guard screen.view.dispatch("layoutDraft", [.double(width), .double(editor.contentHeight), .double(maxContentHeight())]),
              let viewport = screen.view.value(of: "viewport"),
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
        editor.canvas.showsTableControls = false
        editor.canvas.hostPasteFragmentProvider = { richTextBlocksFromInAppPasteboard() }
        editor.canvas.withPasteContext = { [weak self] paste in
            let presentation = Analytics.shared.unresolvedContext().beginPresentation()
            defer { presentation.end() }
            self?.chatInteraction?.excludeRichTextDraftAnalytics()
            paste()
        }
        editor.canvas.hostPasteFallback = { [weak self] in
            guard let chat = self?.chatInteraction else { return }
            _ = InputPasteboardParser.proccess(pasteboard: Platform.current.pasteboard, chatInteraction: chat, window: chat.interactionContext.window)
        }
        editor.canvas.onReturnKey = { [weak self] in
            guard let self, let event = Platform.current.input.currentEvent, InterfaceRules.checkSendingAbility(for: event) else { return false }
            self.onSend?()
            return true
        }
        editor.onContentHeightChange = { [weak self] in self?.onEditorHeightChange?() }
        editor.canvas.onSelectionOrFormatChange = { [weak self] in self?.onEditorContentChange?() }
        if let context = chatInteraction?.interactionContext {
            editor.canvas.emojiLayerProvider = { id, size in
                guard let fileId = Int64(id) else { return nil }
                let emoji = TextInputTextCustomEmojiAttribute(fileId: fileId, file: nil, emoji: "")
                let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: emoji, size: size)
                return EditorEmojiLayer(layer, hosted: { layer.superview = $0 as? PlatformHost }, setPlayable: { layer.isPlayable = $0 })
            }
        }
        RichTextEditorCoordinator.installSyntaxHighlighter(on: editor, theme: { [weak self] in
            self?.presentationTheme ?? theme
        })
        if let interaction = chatInteraction {
            let context = interaction.interactionContext
            RichTextEditorCoordinator.installMediaTiles(on: editor, context: context, allowsBlank: false, media: { [weak self] in
                self?.mediaCache[$0]?._asMedia()
            })
            editor.registerMediaGroupSliderProvider { [weak self] mediaIDs, _, width, _ in
                RichTextEditorCoordinator.makeSliderView(mediaIDs: mediaIDs, width: width, media: { self?.mediaCache[$0]?._asMedia() }, context: context)
            }
        }

        editor.canvas.spoilerEffectProvider = { _ in RichEditorSpoilerEffect() }
        editor.contentMargin = 0
    }
}
