import TelegramEngineBackend
import PlatformServices
import LoomTelegramAPI
import ChatHistoryModel
import ChatInputPanel
import AppAnalytics
import Foundation; import Colors
import SwiftSignalKit
import TelegramCore
import RichTextEditorViews
import RichTextEditorCore
import struct RichTextEditorCore.Document
import Strings
import ColorPalette
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMedia
import FoundationUtils
import InputDataUI
import InputTextView
import InstantPageRendering
import InputView
import LoomCore
import LoomUI

private let _richTextEditorLocalizationSetup: Void = {
    RichTextEditorLocalization.localize = { key, fallback in
        let value = _NSLocalizedString(key)
        return value == key ? fallback : value
    }
    RichTextEditorButtonBadges.provider = { button in
        guard !button.isLink else { return nil }
        let pageButton = InstantPageButton(text: .empty,
                                           action: replyMarkupButtonAction(from: button.action),
                                           color: replyMarkupColor(from: button.color),
                                           isLink: button.isLink)
        guard let cg = instantPageButtonActionIcon(InstantPageButtonUIModel(button: pageButton).icon) else { return nil }
        return LoomImage(cg, size: NSSize(width: CGFloat(cg.width) / System.backingScale,
                                          height: CGFloat(cg.height) / System.backingScale))
    }
}()

@available(macOS 12, *)
extension ColorPalette {
    var richTextEditorAppearance: EditorAppearance {
        EditorAppearance {
            $0.caretColor = text
            $0.selectionFocused = accent.withAlphaComponent(0.7)
            $0.selectionUnfocused = accent.withAlphaComponent(0.5)
            $0.background = .clear
            $0.linkColor = link
            $0.inlineCodeBackground = grayBackground
            $0.defaultForeground = text
            $0.secondaryForeground = grayText
            $0.spoilerCoverColor = grayText
            $0.codeAccent = accent
            $0.isDark = isDark
            $0.buttonNeutralFill = accent.withAlphaComponent(0.1)
            $0.buttonNeutralLabel = accent
            $0.buttonNeutralBlockFill = isDark ? accent.withAlphaComponent(0.1) : PlatformColor(rgb: 0x000000, alpha: 0.05)
            $0.buttonNeutralBlockLabel = text
            $0.buttonPrimaryFill = accent
            $0.buttonPrimaryLabel = underSelectedColor
            $0.buttonDanger = redUI
            $0.buttonSuccess = PlatformColor(rgb: isDark ? 0x30cf30 : 0x26972c)
        }
    }
}

@available(macOS 12, *)
final class EditorSession: LoomPageBackend, LoomScreenLibrary {
    struct SendSnapshot {
        let mode: String
        let outgoing: [RichTextOutgoingBlock]
        let composed: ComposedRichMessage
        let silent: Bool
        let schedule: ChatInteraction.Schedule?
    }

    weak var context: (any AccountContextProtocol)?
    weak var modal: LoomScreenModal?
    weak var screen: LoomScreenController?
    private weak var shortcutWindow: HandlerWindow?
    private static let caretDocument = try? LoomScreenSource.bundled(id: "chat.rich_editor.caret", bundle: .module).bundledDocument()
    private lazy var caretRuntime = EditorSession.caretDocument.map { LoomRule(document: $0, trust: .app) }
    let analyticsContext: AnalyticsContext
    let editor: RichTextEditorView = { _ = _richTextEditorLocalizationSetup; return RichTextEditorView() }()
    private let chat: ChatInteraction?
    private let editing: EngineMessage?
    private let priorInput: ChatTextInputState?
    private let refused: SubmittedEdit?
    private let fieldEdit: ChatEditState?
    private let isPasted: Bool
    private var opened: ComposedRichMessage?
    var isEditing: Bool { editing != nil }
    var isSecretChat: Bool { chat?.peerId.namespace == Namespaces.Peer.SecretChat }

    private let emojiFileCache = EmojiFileCache()
    private let mediaFileCache = MediaFileCache()
    private let mediaInteraction: ChatInteraction
    private let appearanceDisposable = MetaDisposable()
    private let mediaDisposable = MetaDisposable()
    private let autosaveDisposable = MetaDisposable()
    private let messageDisposable = MetaDisposable()

    private var initialDraft: (blocks: [RichTextOutgoingBlock], media: [String: EngineMedia])?
    private var didFocusInitial = false
    private var lastAutosavedPage: InstantPage?
    private var isConfirmingSend = false
    private var isClosed = false
    private var isGone = false

    private(set) var contentHeight: Int = 0
    private var nextSnapshotId = 1
    private var snapshots: [Int: SendSnapshot] = [:]
    private var emojiPopover: LoomPopoverHandle?

    init(
        context: any AccountContextProtocol,
        initialDocument: Document?,
        initialDraft: (blocks: [RichTextOutgoingBlock], media: [String: EngineMedia])?,
        chat: ChatInteraction? = nil,
        editing: EngineMessage? = nil,
        priorInput: ChatTextInputState? = nil,
        refused: SubmittedEdit? = nil,
        isPasted: Bool = false,
        analyticsContext: AnalyticsContext? = nil
    ) {
        let (captured, presentationGuard) = context.beginPresentation(inheriting: analyticsContext ?? Analytics.shared.unresolvedContext())
        defer { presentationGuard.end() }

        self.context = context
        self.analyticsContext = captured
        self.chat = chat
        self.editing = editing
        self.priorInput = priorInput
        self.refused = refused
        self.fieldEdit = chat?.presentation.interfaceState.editState.flatMap { isPasted && $0.message.id == editing?.id ? $0 : nil }
        self.isPasted = isPasted
        self.initialDraft = initialDraft
        self.lastAutosavedPage = initialDraft.flatMap { richTextInstantPage(from: $0.blocks, media: $0.media) }
        self.mediaInteraction = ChatInteraction(chatLocation: .peer(EnginePeer.Id(0)), context: context)
        self.mediaInteraction.inheritedAnalyticsContext = captured

        let editor = self.editor
        let emojiCache = self.emojiFileCache
        let mediaCache = self.mediaFileCache
        let mediaDisposable = self.mediaDisposable

        editor.canvas.withPasteContext = { [analyticsContext = captured] paste in
            analyticsContext.scope?.exclude()
            Analytics.shared.unresolvedContext().withChatPresentation(paste)
        }

        RichTextEditorCoordinator.install(on: editor, context: context, theme: { theme }, emoji: { emojiCache.files[$0] }, media: {
            mediaCache.media[$0]?._asMedia()
        }, teardownOtherMedia: {
            ArticleSlides.of($0)?.clean()
        })
        let mediaControlImages = RichMediaControls.images(tint: presentation.colors.text)
        editor.registerMediaControlsProvider { [weak editor, weak context] ctx in
            guard editor != nil, context != nil else { return nil }
            return RichMediaControls.make(context: ctx, presentation: presentation, images: mediaControlImages) { [weak editor, weak context] name, args in
                guard let editor, let context else { return }
                switch name {
                case "more":
                    guard let index = args.first?.asInt else { return }
                    RichTextEditorCoordinator.presentMediaTileMenu(editor, context: ctx, tileIndex: index, event: Platform.current.input.currentEvent,
                                                                   accountContext: context, cache: mediaCache,
                                                                   disposable: mediaDisposable, analyticsContext: captured)
                case "add":
                    guard args.count == 2 else { return }
                    RichTextEditorCoordinator.presentAddToGroupPicker(editor, context: context, cache: mediaCache,
                                                                      disposable: mediaDisposable, groupID: args[0].asString,
                                                                      convertBlockID: args[1].asString, analyticsContext: captured)
                case "toggle":
                    guard let kind = args.first?.asString else { return }
                    editor.setMediaGroupKind(groupID: ctx.blockID, kind: kind)
                default:
                    break
                }
            }
        }

        editor.canvas.contextMenuRequested = { [weak editor, weak context] _, media, hasSelection, event in
            guard let editor, let context else { return false }
            RichTextEditorCoordinator.presentEditorContextMenu(editor, media: media, hasSelection: hasSelection,
                                                               event: event, context: context, cache: mediaCache,
                                                               disposable: mediaDisposable, analyticsContext: captured)
            return true
        }

        editor.canvas.menuPresenter = { [weak editor] request in
            guard let editor else { return }
            RichTextEditorCoordinator.presentEditorMenu(editor, request: request)
        }

        editor.canvas.buttonEditRequested = { [weak editor, weak context] button, isBlockPill, completion in
            guard let editor, let context else { return }
            RichTextEditorCoordinator.presentButtonEditor(editor, button: button, isBlockPill: isBlockPill,
                                                          context: context, completion: completion)
        }

        editor.isScrollEnabled = false
        editor.onWindowChange = { [weak self] window in
            self?.setShortcutWindow(window as? HandlerWindow)
        }
        editor.onScrollToVisible = { [weak self] rect in
            self?.revealEditorCaret(rect) ?? false
        }
        editor.canvas.onCodeCopied = { [weak editor, weak context] in
            if let window = editor?.view.window as? PlatformWindow ?? context?.window {
                LoomAppUI.toast(localizedString("Share.Link.Copied"), for: window)
            }
        }
        editor.canvas.onCodeHeaderClicked = toolbarPrompt(context, RichTextEditorCoordinator.presentCodeLanguagePrompt)
        editor.document = Document(blocks: [])

        applyTheme()
        appearanceDisposable.set((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.applyTheme()
        }))

        if initialDraft == nil, let initialDocument {
            editor.document = initialDocument
            editor.view.frame = NSRect(x: 0, y: 0, width: 380, height: 300)
            editor.view.layoutSubtreeIfNeeded()
            contentHeight = Int(ceil(editor.contentHeight))
        }

        editor.onContentHeightChange = { [weak self] in
            guard let self, self.editor.view.frame.width > 0 else { return }
            let next = Int(ceil(self.editor.contentHeight))
            guard next != self.contentHeight else { return }
            self.contentHeight = next
            self.publishStatus()
        }

        editor.canvas.onSelectionOrFormatChange = { [weak self] in
            guard let self else { return }
            self.publishStatus()
            if !self.isEditing, self.chat != nil {
                self.autosaveDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(0.5, queue: .mainQueue())).start(completed: { [weak self] in
                    self?.storeDraftNow()
                }))
            }
        }

        if !isEditing { chat?.storePendingRichTextEditorDraft = { [weak self] in self?.storeDraftNow() } }
    }

    deinit {
        dispose()
    }

    private func dispose() {
        [appearanceDisposable, mediaDisposable, autosaveDisposable, messageDisposable].forEach { $0.dispose() }
        emojiPopover?.close()
        emojiPopover = nil
        snapshots.removeAll()
        setShortcutWindow(nil)
        editor.onWindowChange = nil
        editor.onScrollToVisible = nil
        editor.canvas.onSelectionOrFormatChange = nil
        editor.onContentHeightChange = nil
        editor.canvas.buttonEditRequested = nil
        editor.canvas.onCodeCopied = nil
        editor.canvas.onCodeHeaderClicked = nil
        editor.canvas.withPasteContext = nil
    }

    private func revealEditorCaret(_ rect: CGRect) -> Bool {
        guard let caretRuntime, let view = screen?.loomView, let element = view.element(withId: "editor"),
              view.nativeView(for: element) === editor.view else { return false }

        var ancestor = element.layoutParent
        while let parent = ancestor, parent.kind != .scroll {
            ancestor = parent.layoutParent
        }
        guard let scroll = ancestor else { return false }

        let viewport = view.rect(of: scroll)
        let caret = editor.view.convert(rect, to: view.appKitView)
        let canvas = editor.view.convert(editor.view.bounds, to: view.appKitView)
        let clipTop = RichTextEditorCanvasControl.clipTop(element.style.image)
        let geometry: Value = .record([
            "caretTop": .double(Double(caret.minY)),
            "caretBottom": .double(Double(caret.maxY)),
            "canvasTop": .double(Double(canvas.minY)),
            "viewportTop": .double(Double(viewport.minY)),
            "viewportHeight": .double(Double(viewport.height)),
            "offset": .double(Double(scroll.scrollOffset.y)),
            "contentHeight": .double(Double(scroll.contentSize.height)),
            "clipTop": clipTop.map { .double(Double($0)) } ?? .null,
        ])
        guard let target = caretRuntime.run("reveal", [geometry], reading: "target")?.asFiniteDouble else { return false }
        view.scroll(scroll, toOffset: CGFloat(target), animated: false)
        return true
    }

    private func setShortcutWindow(_ window: HandlerWindow?) {
        guard shortcutWindow !== window else { return }
        shortcutWindow?.removeAllHandlers(for: editor.view)
        shortcutWindow = window
        guard let window else { return }
        let editor = self.editor
        func register(_ key: KeyboardKey, _ flags: PlatformModifierFlags, _ action: @escaping (DocumentEditor) -> Void) {
            window.set(key, flags, with: editor.view, priority: .modal) { [weak editor] _ -> KeyHandlerResult in
                guard let editor else { return .rejected }
                editor.makeEditorFirstResponder()
                action(editor.canvas)
                return .invoked
            }
        }
        register(.B, [.command]) { $0.toggleBold() }
        register(.I, [.command]) { $0.toggleItalic() }
        register(.U, [.command]) { $0.toggleUnderline() }
        register(.M, [.command, .shift]) { $0.toggleInlineCode() }
        register(.X, [.command, .shift]) { $0.toggleStrikethrough() }
        register(.P, [.command, .shift]) { $0.toggleSpoiler() }
        register(.Z, [.command]) { $0.undoManager?.undo() }
        register(.Z, [.command, .shift]) { $0.undoManager?.redo() }
    }

    func applyTheme() {
        editor.canvas.editorAppearance = presentation.colors.richTextEditorAppearance
    }

    func contentNeedsPremium() -> Bool {
        guard !isSecretChat, let context, !context.isPremium, case .rich = composed else { return false }
        return true
    }

    func currentStatusValue() -> Value {
        .record([
            "contentHeight": .int(contentHeight),
            "needsPremium": .bool(contentNeedsPremium()),
        ])
    }

    func publishStatus() { screen?.set("status", currentStatusValue()) }

    func bind(_ screen: inout LoomScreenConfiguration) {
        screen.media = { [weak editor] element, _ in
            guard let editor, RichTextEditorCanvasControl.clipTop(element.style.image) != nil else { return nil }
            return RichTextEditorCanvasControl(editor: editor)
        }
    }

    func attach(_ screen: LoomScreenController) {
        guard let modal = screen.hostModal else { return }
        (self.modal, self.screen) = (modal, screen)
        _ = screen.hostObject("page") { self }
        screen.analyticsContext = analyticsContext
        modal.analyticsContext = analyticsContext
        modal.onAppear = { [weak self] _ in self?.handleAppear() }
        screen.hostedTextInputResponder = { [weak editor] in editor?.view.window == nil ? nil : editor?.inputResponder }
        screen.onPublish = { [weak self, weak screen] command in
            guard let self, let screen, let view = screen.loomView else { return }
            let selected: (Int, String) -> Void = { [weak screen] id, kind in screen?.handle("sendReady", [.int(id), .string(kind)]) }
            switch command {
            case "return": self.handleReturnKey(onSelected: selected)
            case "close":
                if !self.handleCloseComposition() {
                    screen.handle("closeRequested", [.bool((self.isEditing || self.priorInput?.inputText.isEmpty == false) && self.isUnchanged(self.composed))])
                }
            case "discard", "cancel": self.cancel(discard: command == "discard")
            case "sendMenu": self.showSendMenu(elementId: "send", in: view, onSelected: selected)
            case "delete": self.deleteMessage()
            case "link": if let context = self.context { RichTextEditorCoordinator.presentLinkPrompt(self.editor, context: context) }
            case "emoji": self.openEmoji(elementId: "emoji", in: view)
            case "ai": self.openAI()
            case "format", "list", "quote", "table", "attach": self.showToolbarMenu(kind: command.text, in: view)
            default: break
            }
        }
        guard refused != nil, let editing, let context else { return }
        var wasThere = false
        messageDisposable.set((context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: editing.id)) |> deliverOnMainQueue).start(next: { [weak self] message in
            guard message == nil, let self else { return wasThere = true }
            isGone = true
            if !wasThere || composed == .empty { cancel(discard: true) }
        }))
    }

    private var composed: ComposedRichMessage { compose((editor.canvas.outgoingBlocks(), mediaFileCache.media)) }

    private func compose(_ draft: (blocks: [RichTextOutgoingBlock], media: [String: EngineMedia])) -> ComposedRichMessage {
        richTextOutgoingHasContent(draft.blocks) ? composeRichMessage(from: draft.blocks, media: draft.media) : .empty
    }

    private var begun: ChatEditState? { refused?.edit ?? fieldEdit }

    private func isUnchanged(_ content: ComposedRichMessage) -> Bool {
        guard content == opened else { return false }
        guard let editing, begun != nil, let (text, attributes) = outgoing(content) else { return true }
        return !edit(editing, text, attributes).changesLook
    }

    func setDraft(_ draft: (blocks: [RichTextOutgoingBlock], media: [String: EngineMedia])) {
        mediaFileCache.media.merge(draft.media) { _, new in new }
        editor.setOutgoingBlocks(draft.blocks)
    }

    func handleAppear() {
        if let initialDraft {
            setDraft(initialDraft)
            self.initialDraft = nil
            publishStatus()
        }
        if opened == nil {
            let sent = isPasted || refused != nil ? editing : nil
            opened = sent.map { message in
                compose(message.richText.map { richTextOutgoing(from: $0.fullInstantPage ?? $0.instantPage) } ?? (outgoingBlocks(fromSelection: richTextDocument(from: message).blocks), [:]))
            } ?? composed
            editor.canvas.moveCaretToEnd()
        }
        if !didFocusInitial, editor.view.window != nil {
            didFocusInitial = true
            editor.makeEditorFirstResponder()
        }
    }

    private func storeDraftNow() {
        autosaveDisposable.set(nil)
        guard let chat, !isEditing, !isClosed, initialDraft == nil, !contentNeedsPremium() else {
            return
        }
        let outgoing = editor.canvas.outgoingBlocks()
        let page = richTextOutgoingHasContent(outgoing) ? richTextInstantPage(from: outgoing, media: mediaFileCache.media) : nil
        guard page != lastAutosavedPage else {
            return
        }
        lastAutosavedPage = page
        chat.persistRichTextDraft(page)
    }

    func handleCloseComposition() -> Bool {
        guard let event = Platform.current.input.currentEvent, event.kind == .keyDown else { return false }
        return editor.handleKeyDuringComposition(event)
    }

    func handleReturnKey(onSelected: @escaping (Int, String) -> Void) {
        guard let event = Platform.current.input.currentEvent, event.kind == .keyDown else { return }
        guard ChatSilentSendShortcut.matches(event) else { return editor.keyDown(with: event) }
        guard let window = editor.view.window as? PlatformWindow, let host = editor.view as? PlatformHost, window.hasFocus(in: host) else {
            screen?.passKey()
            return
        }
        if (window as? HandlerWindow)?.isComposingText == true { return editor.keyDown(with: event) }
        if !event.isARepeat {
            ChatSilentSendShortcut.invoke(in: makeSendMenuItems(onSelected: onSelected))
        }
    }

    func cancel(discard: Bool) {
        guard !isClosed else { return }
        finalizeCancelIfNeeded(discard: discard)
        modal?.closeDirectly()
    }

    func close() {
        finalizeCancelIfNeeded(discard: false)
        dispose()
    }

    private func finalizeCancelIfNeeded(discard: Bool) {
        guard !isClosed else { return }
        isClosed = true
        autosaveDisposable.set(nil)
        if let chat, let editing, let refused {
            let engine = chat.interactionContext.engine
            if discard || isGone {
                RefusedEdits.shared.forget(refused, in: engine)
            } else {
                RefusedEdits.shared.putBack(refused, as: outgoing(composed).map { edit(editing, $0, $1) } ?? refused.edit, in: engine)
            }
        }
        guard let chat, !isEditing else { return }
        chat.storePendingRichTextEditorDraft = nil
        let origin = chat.captureAnalyticsContext(inherited: analyticsContext)
        origin.withChatPresentation {
            chat.setDraft(discard ? .empty : composed, fencesCode: true, analyticsContext: origin)
            if discard, let priorInput, !priorInput.inputText.isEmpty, chat.presentation.effectiveInput.inputText.isEmpty {
                chat.update { $0.updatedInterfaceState { $0.withUpdatedInputState(priorInput) } }
            }
        }
    }

    func openAI() {
        guard !isSecretChat, let context, context.isPremium else { return }
        let (origin, analyticsPresentation) = context.beginPresentation(inheriting: analyticsContext)
        defer { analyticsPresentation.end() }
        if editor.canvas.hasSelection {
            let selection = editor.canvas.selectedFragment()
            let page = richTextInstantPage(from: outgoingBlocks(fromSelection: selection), media: [:])
            if let page {
                let (text, entities) = richTextPlainPreview(from: page)
                ChatInputAppActions.presentRichTranslation(context, nil, appAppearance.languageCode, text, entities, selection, analyticsContext: origin, onUse: { [weak self, weak context] blocks, sourceContext in
                    guard let self, let context else { return }
                    let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: self.analyticsContext)
                    if sourceContext.isExcluded || sourceContext.scope?.isValid != true || current.isExcluded || current.scope?.isValid != true {
                        self.analyticsContext.scope?.exclude()
                    }
                    current.withChatPresentation {
                        self.editor.canvas.insertFragment(blocks)
                        self.editor.makeEditorFirstResponder()
                    }
                })
                return
            }
        }
        let draft = RichMessageDraft(context, origin)
        LoomScreens.open("chat.rich_editor.ai_compose", context: context, native: ["draft": draft]) { [weak self, weak context] result in
            guard let self, let context, let (id, page) = draft.page.swap(nil), id == result.asInt else { return }
            withChatPresentation(context, context.peerId, inherited: draft.origin) { _ in
                withChatPresentation(context, context.peerId, inherited: self.analyticsContext) { _ in
                    let (blocks, _) = richTextOutgoing(from: page)
                    self.editor.canvas.insertFragment(extractingAIFormulas(coreBlocks(fromOutgoing: blocks)))
                    self.editor.makeEditorFirstResponder()
                }
            }
        }
    }

    func openEmoji(elementId: String, in view: LoomView) {
        guard let context, view.element(id: elementId) != nil else { return }
        if let popover = RichTextEditorCoordinator.presentEmojiPicker(editor, context: context, cache: emojiFileCache,
                                                                       in: view, element: elementId, analyticsContext: analyticsContext) {
            emojiPopover = popover
        }
    }

    func perform(_ action: LoomActionRequest, _ call: LoomCall, _: LoomAppDataAccountBackend) -> Bool {
        switch action.fields {
        case let .prepareDraft(event):
            let (id, kind) = prepareSend(silent: false, schedule: nil)
            call.send(event, [.int(id), .string(kind)])
        case let .commitDraft(id, mode): commitSend(snapshotId: id, mode: mode)
        default: return false
        }
        return true
    }

    func prepareSend(silent: Bool, schedule: ChatInteraction.Schedule?) -> (Int, String) {
        guard !isClosed, let context else { return (0, "ignore") }
        return withChatPresentation(context, context.peerId, inherited: analyticsContext) { _ in
            let outgoing = editor.canvas.outgoingBlocks()
            let content = richTextOutgoingHasContent(outgoing)
            let composed: ComposedRichMessage = content ? composeRichMessage(from: outgoing, media: mediaFileCache.media) : .empty
            if refused == nil, let rich = editing?.richText, !(rich.fullInstantPage ?? rich.instantPage).isComplete {
                if isUnchanged(composed) { closeAfterSend() }
                else { LoomAppUI.toast(L.unscoped.unknownError, for: context.window) }
                return (0, "ignore")
            }
            let rich = if case .rich = composed { true } else { false }
            if rich, isEditing, let chat, isUnchanged(composed) {
                finishEdit(in: chat)
                closeAfterSend()
                return (0, "ignore")
            }
            let fallback = rich && isSecretChat && secretChatRichTextFallback(from: outgoing) != nil
            guard let kind = ChatSendPresentation.output("editorSend", fields: [
                "editing": .bool(isEditing), "content": .bool(content), "rich": .bool(rich),
                "secret": .bool(isSecretChat), "fallback": .bool(fallback), "premium": .bool(context.isPremium)
            ])?.asString else { return (0, "ignore") }
            guard content, kind != "secretEmpty" else { return (0, kind) }
            let id = nextSnapshotId
            nextSnapshotId += 1
            snapshots[id] = SendSnapshot(mode: kind == "needsPremium" ? "stripFormatting" : kind, outgoing: outgoing, composed: composed, silent: silent, schedule: schedule)
            return (id, kind)
        }
    }

    func showSendMenu(elementId: String, in view: LoomView, onSelected: @escaping (Int, String) -> Void) {
        guard let items = makeSendMenuItems(onSelected: onSelected), !items.isEmpty else { return }
        showContextMenu(items, elementId: elementId, in: view)
    }

    private func makeSendMenuItems(onSelected: @escaping (Int, String) -> Void) -> [ContextMenuItem]? {
        guard !isClosed, !isEditing, let chat, let context else { return nil }
        return withChatPresentation(context, context.peerId, inherited: analyticsContext) { origin in
            let outgoing = editor.canvas.outgoingBlocks()
            let media = mediaFileCache.media
            let action = ChatDeferredSendAction { [weak self] in
                guard let self, !self.isClosed, self.editor.canvas.outgoingBlocks() == outgoing else { return false }
                return self.mediaFileCache.media == media
            }
            guard let menu = sendMessageMenuFacts(chatInteraction: chat, analyticsContext: chat.captureAnalyticsContext(inherited: origin), send: { [weak self, weak chat] silent, schedule in
                guard let self, let chat, action.takeIfCurrent() else { return }
                chat.captureAnalyticsContext(inherited: self.analyticsContext).withChatPresentation {
                    let (id, kind) = self.prepareSend(silent: silent, schedule: schedule)
                    onSelected(id, kind)
                }
            }) else { return nil }
            return chatSendMenuItems(facts: menu.facts, actions: menu.actions)
        }
    }

    func commitSend(snapshotId: Int, mode: String) {
        guard !isClosed, let snapshot = snapshots.removeValue(forKey: snapshotId), snapshot.mode == mode else { return }
        switch mode {
        case "secretFallback":
            guard editor.canvas.outgoingBlocks() == snapshot.outgoing,
                  let fallback = secretChatRichTextFallback(from: snapshot.outgoing) else { return }
            deliver(.plain(text: fallback.text, entities: fallback.entities), silent: snapshot.silent, schedule: nil)
        case "stripFormatting":
            guard case let .rich(instantPage) = snapshot.composed else { return }
            let (text, marks) = richTextPlainPreview(from: instantPage)
            let entities = marks.filter { if case .CustomEmoji = $0.type { return false } else { return true } }
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            deliver(.plain(text: text, entities: entities), silent: snapshot.silent, schedule: snapshot.schedule)
        case "direct":
            deliver(snapshot.composed, silent: snapshot.silent, schedule: snapshot.schedule)
        default:
            break
        }
    }

    private func outgoing(_ composed: ComposedRichMessage) -> (String, [EngineMessage.Attribute])? {
        switch composed {
        case let .rich(page):
            ("", [RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)])
        case let .plain(text, entities):
            (text, entities.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: entities)])
        case .empty:
            nil
        }
    }

    private func edit(_ message: EngineMessage, _ text: String, _ attributes: [EngineMessage.Attribute]) -> ChatEditState {
        let state = begun ?? ChatEditState(message: message._asMessage())
        let marks = (attributes.first as? TextEntitiesMessageAttribute).map { chatTextAttributes(from: $0) } ?? []
        let input = Updated_ChatTextInputState(string: text, attributes: marks).textInputState()
        let fieldPreview = fieldEdit.flatMap { chat?.presentation.interfaceState.editState === $0 ? chat?.presentation.urlPreview : nil }
        let preview = context.flatMap { context in
            [fieldPreview, state.preview].compactMap { $0 }.first { matchesPreviewURL($0.0, input: input, context: context) }
        }
        return state.withUpdated(state: analyticsContext.isExcluded || analyticsContext.scope?.isValid != true ? input.excludingAnalytics : input,
                                 article: (attributes.first as? RichTextMessageAttribute)?.instantPage, preview: preview)
    }

    func deleteMessage() {
        guard !isClosed, let editing, let chat else { return }
        if refused == nil { closeAfterSend() }
        chat.captureAnalyticsContext(inherited: analyticsContext).withChatPresentation { chat.deleteMessages([editing.id], nil) }
    }

    private func deliver(_ content: ComposedRichMessage, silent: Bool, schedule: ChatInteraction.Schedule?) {
        guard let chat, let context, !isClosed, !isConfirmingSend else { return }
        guard let (text, attributes) = outgoing(content) else { return closeAfterSend() }
        if !isEditing, let offer = chat.presentation.interfaceState.suggestPost, offer.amount == nil { return chat.editPostSuggestion(offer) }
        let origin = chat.captureAnalyticsContext(inherited: analyticsContext)
        let outgoing = editor.canvas.outgoingBlocks()
        let commit: (ChatInteraction.Schedule?) -> Void = { [weak self] selected in
            guard let self, !self.isClosed, !self.isConfirmingSend else { return }
            let current = chat.captureAnalyticsContext(inherited: origin)
            let finish = { [weak self] in
                guard let self else { return }
                self.isConfirmingSend = false
                guard !self.isClosed, self.editor.canvas.outgoingBlocks() == outgoing else { return }
                self.isClosed = true
                let source = chat.captureAnalyticsContext(inherited: current)
                source.withChatPresentation {
                    let isUnchanged = self.isUnchanged(content)
                    if let message = self.editing, isUnchanged || !message._asMessage().isScheduledMessage {
                        if !isUnchanged {
                            let edit = RefusedEdits.shared.includingPendingMedia(self.edit(message, text, attributes), account: context.peerId)
                            let link = chat.linkPreview(of: edit)
                            chat.submitEdit(edit.withPreview(link.preview), text: text, entities: (attributes.first as? TextEntitiesMessageAttribute)?.entities ?? [], media: link.media, webpagePreview: link.look, disableUrlPreview: link.isHidden, source)
                        }
                        self.finishEdit(in: chat)
                    } else if let message = self.editing {
                        let id = message.id, raw = message._asMessage()
                        let schedule = OutgoingScheduleInfoMessageAttribute(scheduleTime: raw.scheduleTime ?? message.timestamp, repeatPeriod: raw.scheduleRepeatPeriod)
                        let edit = (context as? any LoomAppDataAccountProviding)?.loomAppData.draftMessages().edit(id, text, attributes, schedule) ?? .complete()
                        _ = source.preservingPresentation(edit).start(next: { [weak chat, fieldEdit = self.fieldEdit] result in
                            guard case .done(true) = result, let fieldEdit else { return }
                            chat?.update { state in
                                state.interfaceState.editState === fieldEdit ? state.updatedInterfaceState { $0.withoutEditMessage() } : state
                            }
                        }, error: { _ in LoomAppUI.toast(L.unscoped.unknownError, for: context.window) })
                    } else {
                        chat.storePendingRichTextEditorDraft = nil
                        chat.setRichTextDraft(nil)
                        chat.submitDraft(text, attributes, silent: silent, schedule: selected, source)
                    }
                }
                self.closeAfterSend()
            }
            if self.isEditing { finish(); return }
            self.isConfirmingSend = true
            current.withChatPresentation {
                confirmChatPaidMessages(chat, count: 1, analyticsContext: current, invoke: finish, cancelled: { [weak self] in self?.isConfirmingSend = false })
            }
        }
        if schedule == nil, !isEditing, case .scheduled = chat.mode, let peer = chat.peer {
            origin.withChatPresentation {
                showDateSelector(context: context, mode: .schedule(peer.id), analyticsContext: origin, selectedAt: { date, period in
                    commit(.init(date: date, repeatPeriod: period))
                })
            }
        } else { commit(schedule) }
    }

    private func finishEdit(in chat: ChatInteraction) {
        isClosed = true
        if let refused { RefusedEdits.shared.forget(refused, in: chat.interactionContext.engine) }
        if let fieldEdit, chat.presentation.interfaceState.editState === fieldEdit { chat.beginEditingMessage(nil) }
    }

    private func closeAfterSend() {
        isClosed = true
        autosaveDisposable.set(nil)
        modal?.modal?.close(animationType: .noMorph)
    }

    func showToolbarMenu(kind: String, in view: LoomView) {
        guard let context else { return }
        let items: [ContextMenuItem]
        func button(_ block: Bool) -> () -> Void {
            toolbarPrompt(context) { RichTextEditorCoordinator.presentNewButtonSheet($0, isBlockPill: block, context: $1) }
        }
        switch kind {
        case "format":
            items = RichTextEditorCoordinator.formatMenuItems(editor, premium: context.isPremium, action: formatAction, prompts: [
                "formula": toolbarPrompt(context, RichTextEditorCoordinator.presentLatexPrompt),
                "inlineButton": button(false), "buttonRow": button(true)
            ])
        case "list":
            items = RichTextEditorCoordinator.listMenuItems(editor, premium: context.isPremium, action: formatAction)
        case "quote":
            items = RichTextEditorCoordinator.quoteMenuItems(editor, action: formatAction)
        case "table":
            items = RichTextEditorCoordinator.tableMenuItems(editor, premium: context.isPremium, action: formatAction)
        case "attach":
            items = attachMenuItems(context: context)
        default:
            return
        }
        showContextMenu(items, elementId: kind, in: view)
    }

    private func formatAction(_ apply: @escaping () -> Void) -> () -> Void {
        let editor = self.editor
        return { [weak editor] in
            guard let editor else { return }
            let selection = editor.canvas.selectedGlobalRange
            editor.makeEditorFirstResponder()
            if editor.canvas.selectedGlobalRange != selection { editor.canvas.selectedGlobalRange = selection }
            apply()
        }
    }

    private func toolbarPrompt(_ context: any AccountContextProtocol,
                               _ present: @escaping (RichTextEditorView, any AccountContextProtocol) -> Void) -> () -> Void {
        { [weak editor, weak context] in
            guard let editor, let context else { return }
            present(editor, context)
        }
    }

    private func attachMenuItems(context: any AccountContextProtocol) -> [ContextMenuItem] {
        let mediaCache = self.mediaFileCache
        let mediaDisposable = self.mediaDisposable
        let mediaInteraction = self.mediaInteraction
        let analyticsContext = self.analyticsContext
        func picker(_ present: @escaping (RichTextEditorView, any AccountContextProtocol, MediaFileCache, MetaDisposable, AnalyticsContext) -> Void) -> () -> Void {
            toolbarPrompt(context) { present($0, $1, mediaCache, mediaDisposable, analyticsContext) }
        }
        return RichTextEditorCoordinator.attachMenuItems(editor, premium: context.isPremium, actions: [
            "photoOrVideo": picker(RichTextEditorCoordinator.presentImagePicker),
            "file": picker(RichTextEditorCoordinator.presentFilePicker),
            "location": toolbarPrompt(context) { editor, context in
                RichTextEditorCoordinator.presentLocationPicker(editor, context: context, cache: mediaCache, interaction: mediaInteraction, analyticsContext: analyticsContext)
            },
            "music": picker(RichTextEditorCoordinator.presentAudioPicker)
        ])
    }

    private func showContextMenu(_ items: [ContextMenuItem], elementId: String, in view: LoomView) {
        guard !items.isEmpty, let window = view.hostWindow else { return }
        let rect = view.pageRect(id: elementId) ?? NSRect(x: 0, y: 0, width: 30, height: 30)
        guard let event = Platform.current.input.pressEvent(in: window, at: view.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)) else { return }
        LoomMenuHost.present(items, event: event, for: view, presentation: presentation.colors)
    }
}

@available(macOS 12, *)
final class RichTextEditorCanvasControl: LoomSlotView {
    static func clipTop(_ name: String) -> CGFloat? {
        let source = "richTextEditor.canvas:"
        return name.hasPrefix(source) ? Double(name.dropFirst(source.count)).map { CGFloat($0) } : nil
    }
    private let editor: RichTextEditorView
    private var legacyClipTop: CGFloat?

    init(editor: RichTextEditorView) {
        self.editor = editor
        super.init(editor.view)
    }

    override func updateSlot(_ slot: any LoomMediaSlot, theme: LoomTheme, animated: Bool) {
        legacyClipTop = RichTextEditorCanvasControl.clipTop(slot.image)
    }

    override func frame(for rect: CGRect) -> CGRect {
        let top = min(rect.height, max(0, (legacyClipTop ?? rect.minY) - rect.minY))
        editor.setHostedTopClip(top)
        return CGRect(x: rect.minX, y: rect.minY + top, width: rect.width, height: rect.height - top)
    }
}

@available(macOS 12, *)
private enum RichMediaControls {
    #if DEBUG
    private static var document: LoomCore.Document? { try? LoomScreenSource.bundled(id: "chat.richtext.mediacontrols", bundle: .module).developmentDocument() }
    #else
    private static let document: LoomCore.Document? = try? LoomScreenSource.bundled(id: "chat.richtext.mediacontrols", bundle: .module).bundledDocument()
    #endif

    static func images(tint: PlatformColor) -> LoomClosureImageSource {
        let resources: [String: TelegramThemeImage] = [
            "richMedia:more": .iconRichMediaMore,
            "richMedia:add": .iconRichMediaPlus,
            "richMedia:stack": .iconRichMediaStack,
            "richMedia:grid": .iconRichMediaGrid,
        ]
        var rendered: [String: LoomPixelImage] = [:]
        return LoomClosureImageSource(prefix: "richMedia:") { name in
            if let image = rendered[name] { return image }
            guard let resource = resources[name] else { return nil }
            let image = themeImage(resource).precomposed(tint)
            rendered[name] = image
            return image
        }
    }

    static func make(context: MediaControlsContext, presentation: PresentationTheme, images: LoomClosureImageSource,
                     onEvent: @escaping (String, [Value]) -> Void) -> LoomView? {
        guard let document else { return nil }
        let state: [String: Value] = [
            "w": .double(Double(context.areaSize.width)),
            "h": .double(Double(context.areaSize.height)),
            "tiles": .list(context.tileFrames.map { .record(["x": .double(Double($0.minX)), "y": .double(Double($0.minY))]) }),
            "kind": .string(context.kind.rawValue),
            "blockID": .string(context.blockID),
        ]
        let view = LoomView(document: document, context: LoomImageButton.makeContext(for: presentation), initialState: state,
                            frame: CGRect(origin: .zero, size: context.areaSize), images: images, trust: .app)
        view.backgroundToken = document.meta["background"]?.asString ?? "clear"
        view.acceptsFocus = document.meta["acceptsFocus"]?.isTruthy ?? false
        view.passesThroughUnpainted = true
        view.layer?.masksToBounds = false
        view.onEmit = onEvent
        return view
    }
}

@available(macOS 12, *)
func showRichTextEditor(chatInteraction chat: ChatInteraction, editing: EngineMessage? = nil, refused: SubmittedEdit? = nil, seed: ChatInputRichTextEditorSeed = .empty, morphRegion: (() -> ModalMorphRegion?)? = nil) {
    let context = chat.interactionContext
    func present(_ origin: AnalyticsContext, fragment: Document? = nil, page: InstantPage? = nil) {
        let paste = fragment != nil || page != nil
        let target = paste ? chat.presentation.interfaceState.editState.map { EngineMessage($0.message) } : editing
        if !paste, target == nil { chat.storePendingRichTextDraft?() }
        let input = chat.presentation.effectiveInput
        guard case let .record(plan) = ChatSendPresentation.output("editorSeed", fields: [
            "paste": .bool(paste), "editing": .bool(target != nil), "draft": .bool(chat.richTextDraft != nil)
        ]) else { return }
        var document = fragment
        var draft: (blocks: [RichTextOutgoingBlock], media: [String: EngineMedia])?
        switch plan["source"]?.asString {
        case "paste":
            if let page { draft = richTextOutgoing(from: page) }
            if plan["merge"] == .bool(true) {
                let parts = RichTextComposerPasteMerge.surroundingBlocks(input)
                if let blocks = document?.blocks {
                    document?.blocks = RichTextComposerPasteMerge.merge(fragment: blocks, before: parts.before, after: parts.after)
                } else if let blocks = draft?.blocks {
                    draft?.blocks = RichTextComposerPasteMerge.merge(outgoing: blocks, before: parts.before, after: parts.after, joiningParagraphs: target != nil)
                }
            }
        case "edit":
            guard let target else { return }
            if let page = refused == nil ? target.richText.map({ $0.fullInstantPage ?? $0.instantPage }) : refused?.edit.article { draft = richTextOutgoing(from: page) }
            else if let input = refused?.edit.inputState { document = richTextDocument(text: input.inputText, entities: input.messageTextEntities()) }
            else { document = richTextDocument(from: target) }
        case "draft": if let page = chat.richTextDraft { draft = richTextOutgoing(from: page) }
        case "text":
            if !input.inputText.isEmpty {
                let parsed = input.subInputState(from: NSMakeRange(0, input.inputText.length))
                document = richTextDocument(text: parsed.inputText, entities: parsed.messageTextEntities())
            }
        default: return
        }
        let session = EditorSession(context: context, initialDocument: document, initialDraft: draft, chat: chat, editing: target,
                                    priorInput: plan["restore"] == .bool(true) ? input : nil, refused: refused, isPasted: paste, analyticsContext: origin)
        guard LoomScreens.open("chat.rich_editor", context: context, state: ["isEditing": .bool(session.isEditing),
            "isSecretChat": .bool(session.isSecretChat), "status": session.currentStatusValue()], native: ["session": session],
            source: morphRegion.map { .region($0) } ?? (refused == nil ? .automatic : .region { nil })) != nil else { return }
        if plan["source"] == .string("draft") { chat.setRichTextDraft(nil, persist: false) }
        if plan["clear"] == .bool(true) { RichTextComposerPasteMerge.clearComposer(chat) }
    }
    switch seed {
    case .empty:
        present(editing.map { refused != nil || $0._asMessage().containsSecretMedia ? Analytics.shared.unresolvedContext() : chat.captureAnalyticsContext(sourcePeerId: $0.id.peerId) } ?? chat.captureAnalyticsContext())
    case let .seeding(document): present(Analytics.shared.unresolvedContext(), fragment: document)
    case let .refetching(id):
        let original = chat.presentation.interfaceState.editState, place = chat.editPlace
        let origin = chat.captureAnalyticsContext(sourcePeerId: id.peerId)
        _ = origin.preservingPresentation((context as? any LoomAppDataAccountProviding)?.loomAppData.draftMessages().load(id) ?? .complete()).start(next: { message in
            guard let message, message.id == id, place == chat.editPlace, original === chat.presentation.interfaceState.editState,
                  let rich = message.richText else { return }
            let current = message.containsSecretMedia ? Analytics.shared.unresolvedContext() : chat.captureAnalyticsContext(inherited: origin).restricting(peerId: id.peerId)
            current.withChatPresentation { present(current, page: rich.fullInstantPage ?? rich.instantPage) }
        })
    }
}
