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
import InlineStickerLayer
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
final class EditorSession: LoomDraftSession, LoomScreenLibrary {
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
    private var editing: EngineMessage?
    private let priorInput: ChatTextInputState?
    private var refused: SubmittedEdit?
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
    private var gather: (() -> Void)?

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

        editor.canvas.emojiLayerProvider = { [weak context] id, size in
            guard let context, let fileId = Int64(id) else { return nil }
            let emoji = TextInputTextCustomEmojiAttribute(fileId: fileId, file: emojiCache.files[id], emoji: "")
            let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: emoji, size: size)
            return EditorEmojiLayer(layer, hosted: { layer.superview = $0 as? PlatformHost }, setPlayable: { layer.isPlayable = $0 })
        }

        RichTextEditorCoordinator.installSyntaxHighlighter(on: editor, theme: { theme })

        RichTextEditorCoordinator.installMediaTiles(on: editor, context: context, allowsBlank: true, media: {
            mediaCache.media[$0]?._asMedia()
        }, teardownOtherMedia: {
            ArticleSlides.of($0)?.clean()
        })
        editor.registerMediaGroupSliderProvider { [weak context] mediaIDs, spoilers, width, view in
            guard let context else { return nil }
            return RichTextEditorCoordinator.makeSliderView(mediaIDs: mediaIDs, width: width,
                                                            media: { mediaCache.media[$0]?._asMedia() }, context: context,
                                                            spoilers: spoilers, view: view as? LoomView)
        }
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
        editor.canvas.spoilerEffectProvider = { _ in RichEditorSpoilerEffect() }
        editor.canvas.hostPasteFragmentProvider = { richTextBlocksFromInAppPasteboard() }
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
        chat?.leaveGoneArticle = { [weak self] message in if self?.editing?.id == message { self?.leaveGoneMessage(isNews: true) } }
    }

    deinit {
        dispose()
    }

    private func dispose() {
        appearanceDisposable.dispose()
        mediaDisposable.dispose()
        autosaveDisposable.dispose()
        messageDisposable.dispose()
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
        guard let view = screen?.loomView, let element = view.element(withId: "editor"),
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
        guard let caretRuntime else { return false }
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
        guard !isSecretChat, let context, !context.isPremium else { return false }
        let outgoing = editor.canvas.outgoingBlocks()
        guard richTextOutgoingHasContent(outgoing), case .rich = composeRichMessage(from: outgoing, media: mediaFileCache.media) else { return false }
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
        _ = screen.hostObject("messages.draft") { self }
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
        guard let editing, let context else { return }
        var wasThere = false
        messageDisposable.set((context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: editing.id)) |> deliverOnMainQueue).start(next: { [weak self] message in
            guard message == nil else { return wasThere = true }
            if let self, wasThere || self.refused != nil { self.leaveGoneMessage(isNews: wasThere) }
        }))
    }

    private var composed: ComposedRichMessage { composeRichMessage(from: editor.canvas.outgoingBlocks(), media: mediaFileCache.media) }

    private func compose(_ message: EngineMessage) -> ComposedRichMessage {
        let (blocks, media) = message.richText.map { richTextOutgoing(from: $0.instantPage) } ?? (outgoingBlocks(fromSelection: richTextDocument(from: message).blocks), [:])
        return composeRichMessage(from: blocks, media: media)
    }

    private var begun: ChatEditState? { refused?.edit ?? chat?.presentation.interfaceState.editState.flatMap { $0.message.id == editing?.id ? $0 : nil } }

    private func isUnchanged(_ content: ComposedRichMessage) -> Bool { content == opened && begun?.changesLook != true }

    private func leaveGoneMessage(isNews: Bool) {
        guard !isClosed, let chat, let context, let editing else { return }
        handleAppear()
        guard !isUnchanged(composed), composed != .empty else { return cancel(discard: true) }
        RefusedEdits.shared.drop([editing.id], account: context.peerId, in: context.account.postbox)
        (self.editing, refused, isConfirmingSend) = (nil, nil, true)
        gather = { [weak self] in
            guard let self else { return }
            gather = nil
            chat.storePendingRichTextDraft?()
            let input = chat.presentation.interfaceState.inputState
            let typed = outgoingBlocks(fromSelection: richTextDocument(text: input.inputText, entities: input.messageTextEntities()).blocks)
            let pages = [richTextInstantPage(from: editor.canvas.outgoingBlocks(), media: mediaFileCache.media), chat.richTextDraft, richTextInstantPage(from: typed, media: [:])].compactMap { $0 }
            let (blocks, media) = richTextOutgoing(from: InstantPage(blocks: pages.flatMap(\.blocks), media: pages.reduce(into: [:]) { $0.merge($1.media) { own, _ in own } }, isComplete: true, rtl: false, url: "", views: nil))
            mediaFileCache.media = media
            editor.setOutgoingBlocks(blocks)
            chat.update { $0.updatedInterfaceState { $0.withUpdatedDraft(.init()) } }
            finalizeCancelIfNeeded(discard: false)
            chat.saveState()
        }
        chat.leaveEditOfGoneMessage(editing.id, keepsText: !isPasted) { [weak self] in
            self?.cancel(discard: false)
            if isNews { LoomAppUI.toast(L.chat.openMessageNotExist, for: context.window) }
        }
    }

    func handleAppear() {
        if let initialDraft {
            for (id, m) in initialDraft.media { mediaFileCache.media[id] = m }
            editor.setOutgoingBlocks(initialDraft.blocks)
            self.initialDraft = nil
            publishStatus()
        }
        if opened == nil {
            opened = (isPasted || refused != nil ? editing : nil).map(compose) ?? composed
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
        if ChatSilentSendShortcut.matches(event) {
            guard let window = editor.view.window as? PlatformWindow, let host = editor.view as? PlatformHost, window.hasFocus(in: host) else {
                screen?.passKey()
                return
            }
            if (window as? HandlerWindow)?.isComposingText == true {
                editor.keyDown(with: event)
                return
            }
            if !event.isARepeat {
                ChatSilentSendShortcut.invoke(in: makeSendMenuItems(onSelected: onSelected))
            }
            return
        }
        editor.keyDown(with: event)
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
        if let gather { return gather() }
        isClosed = true
        autosaveDisposable.set(nil)
        if let chat, let editing, let refused {
            let postbox = chat.interactionContext.account.postbox
            if discard {
                RefusedEdits.shared.forget(refused, in: postbox)
            } else {
                RefusedEdits.shared.putBack(refused, as: outgoing(composed).map { edit(editing, $0, $1) } ?? refused.edit, in: postbox)
            }
        }
        guard let chat, !isEditing else { return }
        chat.storePendingRichTextEditorDraft = nil
        let origin = chat.captureAnalyticsContext(inherited: analyticsContext)
        origin.withChatPresentation {
            let content = discard || !richTextOutgoingHasContent(editor.canvas.outgoingBlocks()) ? .empty : composed
            switch content {
            case let .rich(page): chat.setRichTextDraft(page, analyticsContext: origin)
            case let .plain(text, entities):
                chat.setRichTextDraft(nil)
                guard !text.isEmpty else { return }
                let attributes = chatTextAttributes(from: TextEntitiesMessageAttribute(entities: entities))
                let input = Updated_ChatTextInputState(string: text, attributes: attributes).fencingPreBlocks
                let restored = origin.isExcluded || origin.scope?.isValid != true ? input.excludingAnalytics : input
                chat.update { $0.updatedInterfaceState { $0.withUpdatedDraft(restored.textInputState()) } }
            case .empty:
                chat.setRichTextDraft(nil)
                if discard, let priorInput, !priorInput.inputText.isEmpty, chat.presentation.effectiveInput.inputText.isEmpty {
                    chat.update { $0.updatedInterfaceState { $0.withUpdatedInputState(priorInput) } }
                }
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
                    let analyticsPresentation = current.beginPresentation()
                    defer { analyticsPresentation.end() }
                    self.editor.canvas.insertFragment(blocks)
                    self.editor.makeEditorFirstResponder()
                })
                return
            }
        }
        let draft = RichMessageDraft(context, origin)
        LoomScreens.open("chat.rich_editor.ai_compose", context: context, native: ["draft": draft]) { [weak self, weak context] result in
            guard let self, let context, let (id, page) = draft.page.swap(nil), id == result.asInt else { return }
            withChatPresentation(context, context.peerId, inherited: draft.origin) { _ in
                let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: self.analyticsContext)
                current.withChatPresentation {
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

    func prepareDraft() -> (Int, String) { prepareSend(silent: false, schedule: nil) }

    func prepareSend(silent: Bool, schedule: ChatInteraction.Schedule?) -> (Int, String) {
        guard !isClosed, let context else { return (0, "ignore") }
        let (origin, analyticsPresentation) = context.beginPresentation(inheriting: analyticsContext)
        defer { analyticsPresentation.end() }
        let outgoing = editor.canvas.outgoingBlocks()
        let content = richTextOutgoingHasContent(outgoing)
        let composed: ComposedRichMessage = content ? composeRichMessage(from: outgoing, media: mediaFileCache.media) : .empty
        let rich: Bool
        if case .rich = composed { rich = true } else { rich = false }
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

    func showSendMenu(elementId: String, in view: LoomView, onSelected: @escaping (Int, String) -> Void) {
        guard let items = makeSendMenuItems(onSelected: onSelected), !items.isEmpty else { return }
        showContextMenu(items, elementId: elementId, in: view)
    }

    private func makeSendMenuItems(onSelected: @escaping (Int, String) -> Void) -> [ContextMenuItem]? {
        guard !isClosed, !isEditing, let chat, let context else { return nil }
        let (origin, analyticsPresentation) = context.beginPresentation(inheriting: analyticsContext)
        defer { analyticsPresentation.end() }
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
        case let .rich(page): ("", [RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)])
        case let .plain(text, entities): (text, entities.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: entities)])
        case .empty: nil
        }
    }

    private func edit(_ message: EngineMessage, _ text: String, _ attributes: [EngineMessage.Attribute]) -> ChatEditState {
        let raw = message._asMessage(), typed = raw.withUpdatedText(text).withUpdatedAttributes(attributes)
        return (begun ?? ChatEditState(message: raw)).withUpdated(state: ChatEditState(message: typed).inputState, article: typed.richText?.instantPage)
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
                            let edit = self.edit(message, text, attributes)
                            let link = chat.linkPreview(of: edit)
                            chat.submitEdit(edit, text: text, entities: (attributes.first as? TextEntitiesMessageAttribute)?.entities ?? [], media: link.media, webpagePreview: link.look, disableUrlPreview: link.isHidden, source)
                        } else if let refused = self.refused {
                            RefusedEdits.shared.forget(refused, in: context.account.postbox)
                        }
                        if chat.presentation.interfaceState.editState?.message.id == message.id { chat.beginEditingMessage(nil) }
                    } else if let message = self.editing {
                        let id = message.id, raw = message._asMessage()
                        let schedule = OutgoingScheduleInfoMessageAttribute(scheduleTime: raw.scheduleTime ?? message.timestamp, repeatPeriod: raw.scheduleRepeatPeriod)
                        let edit = (context as? any LoomAppDataAccountProviding)?.loomAppData.draftMessages().edit(id, text, attributes, schedule) ?? .complete()
                        _ = source.preservingPresentation(edit).start(next: { [weak chat] result in
                            guard case .done(true) = result else { return }
                            chat?.update { state in
                                state.interfaceState.editState?.message.id == id ? state.updatedInterfaceState { $0.withoutEditMessage() } : state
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

    private func closeAfterSend() {
        isClosed = true
        autosaveDisposable.set(nil)
        modal?.modal?.close(animationType: .noMorph)
    }

    func showToolbarMenu(kind: String, in view: LoomView) {
        guard let context else { return }
        let items: [ContextMenuItem]
        switch kind {
        case "format":
            items = RichTextEditorCoordinator.formatMenuItems(editor, premium: context.isPremium, action: formatAction, prompts: [
                "formula": toolbarPrompt(context, RichTextEditorCoordinator.presentLatexPrompt),
                "inlineButton": toolbarPrompt(context) { editor, context in
                    RichTextEditorCoordinator.presentNewButtonSheet(editor, isBlockPill: false, context: context)
                },
                "buttonRow": toolbarPrompt(context) { editor, context in
                    RichTextEditorCoordinator.presentNewButtonSheet(editor, isBlockPill: true, context: context)
                }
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
            if let page {
                if target == nil { draft = richTextOutgoing(from: page) }
                else { document = richTextDocument(from: page) }
            }
            if plan["merge"] == .bool(true) {
                let parts = RichTextComposerPasteMerge.surroundingBlocks(input)
                if let blocks = document?.blocks {
                    document?.blocks = RichTextComposerPasteMerge.merge(fragment: blocks, before: parts.before, after: parts.after)
                } else if let blocks = draft?.blocks {
                    draft?.blocks = outgoingBlocks(fromSelection: parts.before) + blocks + outgoingBlocks(fromSelection: parts.after)
                }
            }
        case "edit":
            guard let target else { return }
            if let page = refused == nil ? target.richText?.instantPage : refused?.edit.article { draft = richTextOutgoing(from: page) }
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
        present(editing.map { $0._asMessage().containsSecretMedia ? Analytics.shared.unresolvedContext() : chat.captureAnalyticsContext(sourcePeerId: $0.id.peerId) } ?? chat.captureAnalyticsContext())
    case let .seeding(document): present(Analytics.shared.unresolvedContext(), fragment: document)
    case let .refetching(id):
        let original = chat.presentation.interfaceState.editState?.message.id
        let origin = chat.captureAnalyticsContext(sourcePeerId: id.peerId)
        _ = origin.preservingPresentation((context as? any LoomAppDataAccountProviding)?.loomAppData.draftMessages().load(id) ?? .complete()).start(next: { message in
            guard let message, message.id == id, original == chat.presentation.interfaceState.editState?.message.id,
                  let rich = message.richText else { return }
            let current = message.containsSecretMedia ? Analytics.shared.unresolvedContext() : chat.captureAnalyticsContext(inherited: origin).restricting(peerId: id.peerId)
            current.withChatPresentation { present(current, page: rich.instantPage) }
        })
    }
}
