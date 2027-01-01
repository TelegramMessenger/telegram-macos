import Foundation
import AppAnalytics
import ChatCore
import ChatInputPanel
import InAppSettings
import InputDataUI
import InputView
import PlatformServices
import LoomUI
import RichTextEditorCore
import RichTextEditorViews
import TelegramCore
import TelegramTheme

@available(macOS 12, *)
final class ChatRichDraftEditorMount: ChatRichDraftMount, ChatInputRichDraftPreview {
    private let editor = RichTextEditorView(frame: .zero)
    private var mediaCache: [String: EngineMedia] = [:]
    private var configured = false

    var editorResponder: AnyObject? { editor.inputResponder }
    var isInlineEditing: Bool { true }

    init?() {
        super.init("chat.input.rich-draft", showing: "chat.rich-draft.editor", LoomHostedControl(editor.view))
    }

    func currentOutgoing() -> [RichTextOutgoingBlock]? { editor.canvas.outgoingBlocks() }
    func currentMedia() -> [String: EngineMedia] { mediaCache }
    func reseedEditorOnNextUpdate() { _ = screen.platformView.dispatch("requestReseed", []) }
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
        if screen.platformView.dispatch("prepareSeed", [.double(width), .double(editor.view.frame.height)]),
           let size = screen.platformView.value(of: "seedSize")?.asList,
           size.count == 2, let width = size[0].asDouble, let height = size[1].asDouble {
            editor.view.setFrameSize(NSSize(width: width, height: height))
        }
        let focused = screen.platformView.hostWindow?.hasFocus(in: editor.view) == true
        if screen.platformView.dispatch("receiveDraft", [.bool(focused)]), let seed = screen.platformView.value(of: "seed")?.asString, seed != "keep" {
            let (blocks, media) = richTextOutgoing(from: instantPage)
            mediaCache = media
            editor.setOutgoingBlocks(blocks)
            if seed == "reset" { editor.canvas.undoManager?.removeAllActions() }
            editor.canvas.moveCaretToEnd()
        }
        return relayout(width: width)
    }

    func relayout(width: CGFloat) -> CGFloat {
        guard screen.platformView.dispatch("layoutDraft", [.double(width), .double(editor.contentHeight), .double(maxContentHeight())]),
              let viewport = screen.platformView.value(of: "viewport"),
              case let .record(metrics) = viewport else { return 0 }
        publish(viewport)
        return CGFloat(metrics["height"]?.asDouble ?? 0)
    }

    private func configure() {
        editor.isScrollEnabled = true
        editor.showsScroller = false
        editor.canvas.showsTableControls = false
        editor.canvas.withPasteContext = { [weak self] paste in
            Analytics.shared.unresolvedContext().withChatPresentation {
                self?.chatInteraction?.excludeRichTextDraftAnalytics()
                paste()
            }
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
        RichTextEditorCoordinator.install(on: editor, context: chatInteraction?.interactionContext, inField: true, theme: { [weak self] in
            self?.presentationTheme ?? theme
        }, media: { [weak self] in
            self?.mediaCache[$0]?._asMedia()
        })
        editor.contentMargin = 0
    }
}
