import Cocoa
import AppAnalytics
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import RichTextEditorViews
import RichTextEditorCore
import struct RichTextEditorCore.Document
import InAppSettings
import KeyboardKey
import ColorPalette
import Localization
import TelegramContext
import InlineStickers
import TelegramTheme
import TelegramUtils
import TelegramMedia
import MessageUtils
import FoundationUtils
import ChatHistoryModel
import AlertsUI
import FeatureNavigation
import InputDataUI
import InputTextView
import InstantPageRendering
import LocalAnimations
import InlineStickerLayer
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
        return NSImage(cgImage: cg, size: NSSize(width: CGFloat(cg.width) / System.backingScale,
                                                 height: CGFloat(cg.height) / System.backingScale))
    }
}()

@available(macOS 12, *)
final class EditorSession {
    struct SendSnapshot {
        let outgoing: [RichTextOutgoingBlock]
        let composed: ComposedRichMessage
        let silent: Bool
        let schedule: ChatInteraction.Schedule?
    }

    weak var context: (any AccountContextProtocol)?
    weak var modal: LoomModalController?
    weak var screen: LoomScreenController?
    let analyticsContext: AnalyticsContext
    let editor: RichTextEditorView = { _ = _richTextEditorLocalizationSetup; return RichTextEditorView() }()
    let isEditing: Bool
    let isSecretChat: Bool
    private let requestScheduleDate: ((@escaping (Date, Int32?) -> Void) -> Void)?
    private let sendMenuItems: ((@escaping (Bool, ChatInteraction.Schedule?) -> Void) -> [ContextMenuItem]?)?
    private let onDeleteMessage: (() -> Void)?
    private let onCancel: ((ComposedRichMessage) -> Void)?
    private let autosaveDraft: ((InstantPage?) -> Void)?
    private weak var flushDraft: ActionBox?
    private let confirmSend: ((@escaping () -> Void, @escaping () -> Void) -> Void)?
    private let sendHandler: (_ text: String, _ attributes: [MessageAttribute]) -> Void

    private let emojiFileCache = EmojiFileCache()
    private let mediaFileCache = MediaFileCache()
    private let mediaInteraction: ChatInteraction
    private let appearanceDisposable = MetaDisposable()
    private let mediaDisposable = MetaDisposable()
    private let autosaveDisposable = MetaDisposable()

    private var initialDraft: (blocks: [RichTextOutgoingBlock], media: [String: Media])?
    private var didSeedInitial = false
    private var didPositionInitialCaret = false
    private var didFocusInitial = false
    private var awaitsInitialDraft = false
    private var lastAutosavedPage: InstantPage?
    private var didSend = false
    private var isConfirmingSend = false
    private var isClosed = false
    private var didFinalizeCancel = false
    private var discardPremiumFormatting = false

    private(set) var contentHeight: Int = 0
    private var statusListeners: [UUID: (Value) -> Void] = [:]
    private var nextSnapshotId = 1
    private var snapshots: [Int: SendSnapshot] = [:]
    private var anchorView: Control?

    init(
        context: any AccountContextProtocol,
        initialDocument: Document?,
        initialDraft: (blocks: [RichTextOutgoingBlock], media: [String: Media])?,
        isEditing: Bool,
        isSecretChat: Bool,
        requestScheduleDate: ((@escaping (Date, Int32?) -> Void) -> Void)?,
        sendMenuItems: ((@escaping (Bool, ChatInteraction.Schedule?) -> Void) -> [ContextMenuItem]?)?,
        onDeleteMessage: (() -> Void)?,
        onCancel: ((ComposedRichMessage) -> Void)?,
        autosaveDraft: ((InstantPage?) -> Void)?,
        flushDraft: ActionBox?,
        confirmSend: ((@escaping () -> Void, @escaping () -> Void) -> Void)?,
        analyticsContext: AnalyticsContext?,
        send: @escaping (_ text: String, _ attributes: [MessageAttribute]) -> Void
    ) {
        let captured = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
        let presentationGuard = captured.beginPresentation()
        defer { presentationGuard.end() }

        self.context = context
        self.analyticsContext = captured
        self.isEditing = isEditing
        self.isSecretChat = isSecretChat
        self.requestScheduleDate = requestScheduleDate
        self.sendMenuItems = sendMenuItems
        self.onDeleteMessage = onDeleteMessage
        self.onCancel = onCancel
        self.autosaveDraft = autosaveDraft
        self.flushDraft = flushDraft
        self.confirmSend = confirmSend
        self.sendHandler = send
        self.initialDraft = initialDraft
        self.awaitsInitialDraft = initialDraft != nil
        self.lastAutosavedPage = initialDraft.flatMap { richTextInstantPage(from: $0.blocks, media: $0.media) }
        self.mediaInteraction = ChatInteraction(chatLocation: .peer(PeerId(0)), context: context)
        self.mediaInteraction.inheritedAnalyticsContext = captured

        let editor = self.editor
        let emojiCache = self.emojiFileCache
        let mediaCache = self.mediaFileCache
        let mediaInteraction = self.mediaInteraction
        let mediaDisposable = self.mediaDisposable

        editor.withPasteContext = { [analyticsContext = captured] paste in
            analyticsContext.scope?.exclude()
            let analyticsPresentation = Analytics.shared.unresolvedContext().beginPresentation()
            defer { analyticsPresentation.end() }
            paste()
        }

        editor.registerEmojiViewProvider { [weak context] id, size in
            guard let context, let fileId = Int64(id) else { return nil }
            let emoji = TextInputTextCustomEmojiAttribute(fileId: fileId, file: emojiCache.files[id], emoji: "")
            return InlineStickerView(account: context.account, inlinePacksContext: context.inlinePacksContext,
                                     emoji: emoji, size: size)
        }

        RichTextEditorCoordinator.installSyntaxHighlighter(on: editor, theme: { theme })

        editor.registerMediaBlockViewProvider { [weak context] _, mediaID, spoiler, width in
            guard let context, let media = mediaCache.media[mediaID] else { return nil }
            return RichTextEditorCoordinator.makeMediaContentView(media: media, width: width, spoiler: spoiler,
                                                                  context: context, interaction: mediaInteraction)
        }
        editor.registerMediaBlockViewTeardown { view in
            if let content = view as? ChatMediaContentView {
                content.willRemove()
                content.clean()
            } else if let slider = view as? InstantPageV2SlideshowView {
                slider.clean()
            }
        }

        editor.registerMediaGroupMosaic { mediaIDs, maxWidth in
            var messages: [Message] = []
            for (i, mid) in mediaIDs.enumerated() {
                guard let media = mediaCache.media[mid] else { continue }
                messages.append(Message(media, stableId: UInt32(truncatingIfNeeded: i + 1),
                                        messageId: MessageId(peerId: PeerId(0), namespace: Namespaces.Message.Local, id: Int32(i))))
            }
            guard messages.count == mediaIDs.count, !messages.isEmpty else { return [] }
            let grouped = GroupedLayout(messages, type: .photoOrVideo)
            grouped.measure(NSMakeSize(maxWidth, min(maxWidth, 320.0)), spacing: 2.0)
            return (0 ..< grouped.count).map { grouped.frame(at: $0) }
        }
        editor.registerMediaGroupTileProvider { [weak context] mediaID, spoiler, size in
            guard let context, let media = mediaCache.media[mediaID] else { return nil }
            return RichTextEditorCoordinator.makeCollageTileView(media: media, size: size, spoiler: spoiler,
                                                                 context: context, interaction: mediaInteraction)
        }
        editor.registerMediaGroupSliderProvider { [weak context] mediaIDs, spoilers, width, view in
            guard let context else { return nil }
            return RichTextEditorCoordinator.makeSliderView(mediaIDs: mediaIDs, width: width,
                                                            media: { mediaCache.media[$0] }, context: context,
                                                            spoilers: spoilers, view: view as? InstantPageV2SlideshowView)
        }
        editor.registerMediaControlsProvider { [weak editor, weak context] ctx in
            guard let editor, let context else { return nil }
            let iconColor = presentation.colors.text
            func richIcon(_ resource: TelegramThemeImage) -> CGImage { TelegramThemeHooks.shared.image(resource).precomposed(iconColor) }
            let toggleIcon: CGImage? = (ctx.kind == .collage) ? richIcon(.iconRichMediaStack)
                : (ctx.kind == .slider) ? richIcon(.iconRichMediaGrid) : nil
            let toggleTooltip: String? = (ctx.kind == .collage) ? L.richTextEditor.showAsSlider
                : (ctx.kind == .slider) ? L.richTextEditor.showAsCollage : nil
            return MediaGroupControlsView(
                context: ctx, accent: presentation.colors.accent,
                moreIcon: richIcon(.iconRichMediaMore), addIcon: richIcon(.iconRichMediaPlus),
                toggleIcon: toggleIcon, toggleTooltip: toggleTooltip,
                onMore: { [weak editor, weak context] index, event in
                    guard let editor, let context else { return }
                    RichTextEditorCoordinator.presentMediaTileMenu(editor, context: ctx, tileIndex: index, event: event,
                                                                   accountContext: context, cache: mediaCache,
                                                                   disposable: mediaDisposable, analyticsContext: captured)
                },
                onAdd: { [weak editor, weak context] in
                    guard let editor, let context else { return }
                    let isGroup = (ctx.kind == .collage || ctx.kind == .slider)
                    RichTextEditorCoordinator.presentAddToGroupPicker(editor, context: context, cache: mediaCache,
                                                                      disposable: mediaDisposable,
                                                                      groupID: isGroup ? ctx.blockID : nil,
                                                                      convertBlockID: isGroup ? nil : ctx.blockID, analyticsContext: captured)
                },
                onToggle: (ctx.kind == .collage || ctx.kind == .slider) ? { [weak editor] in
                    editor?.setMediaGroupKind(groupID: ctx.blockID, kind: ctx.kind == .collage ? "slideshow" : "collage")
                } : nil
            )
        }

        editor.registerContextMenuHandler { [weak editor, weak context] _, media, hasSelection, event in
            guard let editor, let context else { return false }
            RichTextEditorCoordinator.presentEditorContextMenu(editor, media: media, hasSelection: hasSelection,
                                                               event: event, context: context, cache: mediaCache,
                                                               disposable: mediaDisposable, analyticsContext: captured)
            return true
        }

        editor.onEditButtonRequested = { [weak editor, weak context] button, isBlockPill, completion in
            guard let editor, let context else { return }
            RichTextEditorCoordinator.presentButtonEditor(editor, button: button, isBlockPill: isBlockPill,
                                                          context: context, completion: completion)
        }

        editor.isScrollEnabled = false
        editor.spoilerEffectProvider = { _ in RichEditorSpoilerEffect() }
        editor.pasteFragmentProvider = { richTextBlocksFromInAppPasteboard() }
        editor.onCodeCopied = { [weak editor, weak context] in
            if let window = (editor?.window as? Window) ?? context?.window {
                showModalText(for: window, text: localizedString("Share.Link.Copied"))
            }
        }
        editor.onCodeHeaderClicked = { [weak editor, weak context] in
            guard let editor, let context else { return }
            RichTextEditorCoordinator.presentCodeLanguagePrompt(editor, context: context)
        }
        editor.document = Document(blocks: [])

        applyTheme()
        appearanceDisposable.set((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.applyTheme()
        }))

        if initialDraft == nil, let initialDocument {
            editor.document = initialDocument
            editor.frame = NSRect(x: 0, y: 0, width: 380, height: 300)
            editor.layoutSubtreeIfNeeded()
            contentHeight = Int(ceil(editor.contentHeight))
            didSeedInitial = true
        }

        editor.onContentHeightChange = { [weak self] in
            guard let self, self.editor.frame.width > 0 else { return }
            let next = Int(ceil(self.editor.contentHeight))
            guard next != self.contentHeight else { return }
            self.contentHeight = next
            self.publishStatus()
        }

        editor.onFormatStateChange = { [weak self] in
            guard let self else { return }
            self.publishStatus()
            if self.autosaveDraft != nil {
                self.autosaveDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(0.5, queue: .mainQueue())).start(completed: { [weak self] in
                    self?.storeDraftNow()
                }))
            }
        }

        flushDraft?.action = { [weak self] in
            self?.storeDraftNow()
        }
    }

    deinit {
        dispose()
    }

    private func dispose() {
        appearanceDisposable.dispose()
        mediaDisposable.dispose()
        autosaveDisposable.dispose()
        flushDraft?.action = nil
        anchorView?.removeFromSuperview()
        anchorView = nil
        statusListeners.removeAll()
        snapshots.removeAll()
        editor.onFormatStateChange = nil
        editor.onContentHeightChange = nil
        editor.onEditButtonRequested = nil
        editor.onCodeCopied = nil
        editor.onCodeHeaderClicked = nil
        editor.withPasteContext = nil
    }

    func applyTheme() {
        let colors = presentation.colors
        editor.editorAppearance = EditorAppearance(
            caretColor: colors.text,
            selectionFocused: colors.accent.withAlphaComponent(0.7),
            selectionUnfocused: colors.accent.withAlphaComponent(0.5),
            background: .clear,
            linkColor: colors.link,
            inlineCodeBackground: colors.grayBackground,
            defaultForeground: colors.text,
            secondaryForeground: colors.grayText,
            spoilerCoverColor: colors.grayText,
            codeAccent: colors.accent,
            isDark: colors.isDark,
            buttonNeutralFill: colors.accent.withAlphaComponent(0.1),
            buttonNeutralLabel: colors.accent,
            buttonNeutralBlockFill: colors.isDark ? colors.accent.withAlphaComponent(0.1) : NSColor(rgb: 0x000000, alpha: 0.05),
            buttonNeutralBlockLabel: colors.text,
            buttonPrimaryFill: colors.accent,
            buttonPrimaryLabel: colors.underSelectedColor,
            buttonDanger: colors.redUI,
            buttonSuccess: colors.isDark ? NSColor(rgb: 0x30cf30) : NSColor(rgb: 0x26972c)
        )
    }

    func contentNeedsPremium() -> Bool {
        guard !isSecretChat, let context, !context.isPremium else { return false }
        let outgoing = editor.outgoingBlocks()
        guard richTextOutgoingHasContent(outgoing) else { return false }
        if case .rich = composeRichMessage(from: outgoing, media: mediaFileCache.media) {
            return true
        }
        return false
    }

    func currentStatusValue() -> Value {
        .record([
            "contentHeight": .int(contentHeight),
            "needsPremium": .bool(contentNeedsPremium()),
        ])
    }

    func addStatusListener(_ listener: @escaping (Value) -> Void) -> UUID {
        let id = UUID()
        statusListeners[id] = listener
        listener(currentStatusValue())
        return id
    }

    func removeStatusListener(_ id: UUID) {
        statusListeners[id] = nil
    }

    func publishStatus() {
        let value = currentStatusValue()
        for listener in statusListeners.values {
            listener(value)
        }
    }

    func handleAppear() {
        if !didSeedInitial, let initialDraft {
            didSeedInitial = true
            for (id, m) in initialDraft.media { mediaFileCache.media[id] = m }
            editor.setOutgoingBlocks(initialDraft.blocks)
            self.initialDraft = nil
            awaitsInitialDraft = false
            publishStatus()
        }
        if !didPositionInitialCaret {
            didPositionInitialCaret = true
            editor.moveCaretToEnd()
        }
        if !didFocusInitial, editor.window != nil {
            didFocusInitial = true
            editor.makeEditorFirstResponder()
        }
    }

    private func storeDraftNow() {
        autosaveDisposable.set(nil)
        guard let autosaveDraft, !didSend, !isClosed, !awaitsInitialDraft, !contentNeedsPremium() else {
            return
        }
        let outgoing = editor.outgoingBlocks()
        let page = richTextOutgoingHasContent(outgoing) ? richTextInstantPage(from: outgoing, media: mediaFileCache.media) : nil
        guard page != lastAutosavedPage else {
            return
        }
        lastAutosavedPage = page
        autosaveDraft(page)
    }

    func handleCloseComposition() -> Bool {
        guard let event = NSApp.currentEvent, event.type == .keyDown else { return false }
        return editor.handleKeyDuringComposition(event)
    }

    func handleReturnKey(onSelected: @escaping (Int, String) -> Void) {
        guard let event = NSApp.currentEvent, event.type == .keyDown else { return }
        if ChatSilentSendShortcut.matches(event) {
            guard let window = editor.window,
                  let responder = window.firstResponder as? NSView, responder.isDescendant(of: editor) else {
                screen?.passKey()
                return
            }
            if let input = window.firstResponder as? NSTextInputClient, input.hasMarkedText() {
                editor.inputResponder.keyDown(with: event)
                return
            }
            if !event.isARepeat {
                ChatSilentSendShortcut.invoke(in: makeSendMenuItems(onSelected: onSelected))
            }
            return
        }
        editor.inputResponder.keyDown(with: event)
    }

    func cancel(discard: Bool) {
        guard !isClosed, !didSend else { return }
        discardPremiumFormatting = discard
        finalizeCancelIfNeeded()
        modal?.closeDirectly()
    }

    func handleDisappear() {
        finalizeCancelIfNeeded()
        dispose()
    }

    private func finalizeCancelIfNeeded() {
        isClosed = true
        autosaveDisposable.set(nil)
        flushDraft?.action = nil
        guard !didSend, !didFinalizeCancel else { return }
        didFinalizeCancel = true
        if let context {
            let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
            let analyticsPresentation = origin.beginPresentation()
            defer { analyticsPresentation.end() }
            let outgoing = editor.outgoingBlocks()
            let composed: ComposedRichMessage = (discardPremiumFormatting || !richTextOutgoingHasContent(outgoing))
                ? .empty
                : composeRichMessage(from: outgoing, media: mediaFileCache.media)
            onCancel?(composed)
        } else {
            let outgoing = editor.outgoingBlocks()
            let composed: ComposedRichMessage = (discardPremiumFormatting || !richTextOutgoingHasContent(outgoing))
                ? .empty
                : composeRichMessage(from: outgoing, media: mediaFileCache.media)
            onCancel?(composed)
        }
    }

    func openPremium() {
        guard let context else { return }
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let analyticsPresentation = origin.beginPresentation()
        defer { analyticsPresentation.end() }
        AppActions.perform(.featureShowPremiumBoardingPrompt, context, (context.window, .richFormatting, true, origin, nil))
    }

    func openAI() {
        guard !isSecretChat, let context, context.isPremium else { return }
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let analyticsPresentation = origin.beginPresentation()
        defer { analyticsPresentation.end() }
        if editor.hasSelection {
            let selection = editor.selectedBlocks()
            let page = richTextInstantPage(from: outgoingBlocks(fromSelection: selection), media: [:])
            if let page {
                let (text, entities) = richTextPlainPreview(from: page)
                if let modal = ChatInputAppActions.makeRichTranslateModalObserved(context, nil, appAppearance.languageCode, text, entities, selection, analyticsContext: origin, onUse: { [weak self, weak context] blocks, sourceContext in
                    guard let self, let context else { return }
                    let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: self.analyticsContext)
                    if sourceContext.isExcluded || sourceContext.scope?.isValid != true || current.isExcluded || current.scope?.isValid != true {
                        self.analyticsContext.scope?.exclude()
                    }
                    let analyticsPresentation = current.beginPresentation()
                    defer { analyticsPresentation.end() }
                    self.editor.replaceSelection(with: blocks)
                    self.editor.makeEditorFirstResponder()
                }) {
                    showModal(with: modal, for: context.window)
                }
                return
            }
        }
        let compose = RichTextAiComposeController(context: context, analyticsContext: origin, completion: { [weak self, weak context] result in
            guard let self, let context else { return }
            let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: self.analyticsContext)
            let analyticsPresentation = current.beginPresentation()
            defer { analyticsPresentation.end() }
            let (blocks, _) = richTextOutgoing(from: result)
            self.editor.replaceSelection(with: extractingAIFormulas(coreBlocks(fromOutgoing: blocks)))
            self.editor.makeEditorFirstResponder()
        })
        if let compose {
            showModal(with: compose, for: context.window)
        }
    }

    func openLink() {
        guard let context else { return }
        RichTextEditorCoordinator.presentLinkPrompt(editor, context: context)
    }

    func openEmoji(elementId: String, in view: LoomView) {
        guard let context, let element = view.element(id: elementId) else { return }
        let anchor = ensureAnchor(in: view)
        anchor.frame = view.rect(of: element)
        RichTextEditorCoordinator.presentEmojiPicker(editor, context: context, cache: emojiFileCache, from: anchor, analyticsContext: analyticsContext)
    }

    func prepareSend(silent: Bool, schedule: ChatInteraction.Schedule?) -> (Int, String) {
        guard !isClosed, !didSend, let context else { return (0, "ignore") }
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let analyticsPresentation = origin.beginPresentation()
        defer { analyticsPresentation.end() }
        let outgoing = editor.outgoingBlocks()
        guard richTextOutgoingHasContent(outgoing) else {
            if isEditing, onDeleteMessage != nil {
                return (0, "delete")
            }
            return (0, "empty")
        }
        let composed = composeRichMessage(from: outgoing, media: mediaFileCache.media)
        if case .rich = composed, isSecretChat {
            guard secretChatRichTextFallback(from: outgoing) != nil else {
                return (0, "secretEmpty")
            }
            let id = storeSnapshot(SendSnapshot(outgoing: outgoing, composed: composed, silent: silent, schedule: schedule))
            return (id, "secretFallback")
        }
        if case .rich = composed, !context.isPremium {
            let id = storeSnapshot(SendSnapshot(outgoing: outgoing, composed: composed, silent: silent, schedule: schedule))
            return (id, "needsPremium")
        }
        let id = storeSnapshot(SendSnapshot(outgoing: outgoing, composed: composed, silent: silent, schedule: schedule))
        return (id, "direct")
    }

    private func storeSnapshot(_ snapshot: SendSnapshot) -> Int {
        let id = nextSnapshotId
        nextSnapshotId += 1
        snapshots[id] = snapshot
        return id
    }

    func showSendMenu(elementId: String, in view: LoomView, onSelected: @escaping (Int, String) -> Void) {
        guard let items = makeSendMenuItems(onSelected: onSelected), !items.isEmpty else { return }
        showContextMenu(items, elementId: elementId, in: view)
    }

    private func makeSendMenuItems(onSelected: @escaping (Int, String) -> Void) -> [ContextMenuItem]? {
        guard !isClosed, !didSend, let sendMenuItems, let context else { return nil }
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let analyticsPresentation = origin.beginPresentation()
        defer { analyticsPresentation.end() }
        let outgoing = editor.outgoingBlocks()
        let media = mediaFileCache.media
        let action = ChatDeferredSendAction { [weak self] in
            guard let self, !self.isClosed, !self.didSend, self.editor.outgoingBlocks() == outgoing else { return false }
            let currentMedia = self.mediaFileCache.media
            return currentMedia.count == media.count && media.allSatisfy { key, value in
                currentMedia[key]?.isEqual(to: value) == true
            }
        }
        return sendMenuItems({ [weak self, weak context] silent, schedule in
            guard let self, let context else { return }
            let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: self.analyticsContext)
            let analyticsPresentation = current.beginPresentation()
            defer { analyticsPresentation.end() }
            guard action.takeIfCurrent() else { return }
            let (id, kind) = self.prepareSend(silent: silent, schedule: schedule)
            onSelected(id, kind)
        })
    }

    func commitSend(snapshotId: Int, mode: String) {
        guard !isClosed, !didSend, let snapshot = snapshots.removeValue(forKey: snapshotId) else { return }
        switch mode {
        case "secretFallback":
            guard editor.outgoingBlocks() == snapshot.outgoing,
                  let fallback = secretChatRichTextFallback(from: snapshot.outgoing) else { return }
            let attributes = fallback.entities.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: fallback.entities)]
            deliver(text: fallback.text, attributes: attributes, silent: snapshot.silent, schedule: nil)
        case "stripFormatting":
            guard case let .rich(instantPage) = snapshot.composed else { return }
            let (text, entities) = richTextPlainPreview(from: instantPage)
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            deliver(text: text, attributes: entities.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: entities)], silent: snapshot.silent, schedule: snapshot.schedule)
        case "direct":
            switch snapshot.composed {
            case let .rich(instantPage):
                deliver(text: "", attributes: [RichTextMessageAttribute(instantPage: instantPage, fullInstantPage: nil)], silent: snapshot.silent, schedule: snapshot.schedule)
            case let .plain(text, entities):
                deliver(text: text, attributes: entities.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: entities)], silent: snapshot.silent, schedule: snapshot.schedule)
            case .empty:
                closeAfterSend()
            }
        default:
            break
        }
    }

    func deleteMessage() {
        guard !isClosed, !didSend, isEditing, let onDeleteMessage else { return }
        closeAfterSend()
        onDeleteMessage()
    }

    private func deliver(text: String, attributes: [MessageAttribute], silent: Bool, schedule: ChatInteraction.Schedule?) {
        guard let context, !isClosed, !didSend, !isConfirmingSend else { return }
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext)
        let analyticsPresentation = origin.beginPresentation()
        defer { analyticsPresentation.end() }
        let outgoing = editor.outgoingBlocks()
        let commit: ([MessageAttribute]) -> Void = { [weak self, weak context] attributes in
            guard let self, !self.isClosed, !self.didSend, !self.isConfirmingSend else { return }
            if let context {
                let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: self.analyticsContext)
                let analyticsPresentation = origin.beginPresentation()
                defer { analyticsPresentation.end() }
                var attributes = attributes
                if silent {
                    attributes.append(NotificationInfoMessageAttribute(flags: [.muted]))
                }
                let finish: () -> Void = { [weak self] in
                    guard let self else { return }
                    self.isConfirmingSend = false
                    guard !self.isClosed, !self.didSend, self.editor.outgoingBlocks() == outgoing else { return }
                    self.didSend = true
                    self.sendHandler(text, attributes)
                    self.closeAfterSend()
                }
                if let confirmSend = self.confirmSend {
                    self.isConfirmingSend = true
                    confirmSend(finish, { [weak self] in self?.isConfirmingSend = false })
                } else {
                    finish()
                }
            }
        }
        let scheduled: (Date, Int32?) -> MessageAttribute = { date, repeatPeriod in
            let scheduleTime = Int32(min(date.timeIntervalSince1970, Double(scheduleWhenOnlineTimestamp)))
            return OutgoingScheduleInfoMessageAttribute(scheduleTime: scheduleTime, repeatPeriod: repeatPeriod)
        }
        if let schedule {
            commit(attributes + [scheduled(schedule.date, schedule.repeatPeriod)])
        } else if let requestScheduleDate {
            requestScheduleDate { [weak self, weak context] date, repeatPeriod in
                guard let self, let context else { return }
                let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: self.analyticsContext)
                let analyticsPresentation = origin.beginPresentation()
                defer { analyticsPresentation.end() }
                commit(attributes + [scheduled(date, repeatPeriod)])
            }
        } else {
            commit(attributes)
        }
    }

    private func closeAfterSend() {
        didSend = true
        isClosed = true
        autosaveDisposable.set(nil)
        flushDraft?.action = nil
        modal?.modal?.close(animationType: .noMorph)
    }

    func showToolbarMenu(kind: String, in view: LoomView) {
        guard let context else { return }
        let items: [ContextMenuItem]
        switch kind {
        case "format":
            items = formatMenuItems(context: context)
        case "list":
            items = listMenuItems(context: context)
        case "quote":
            items = quoteMenuItems()
        case "table":
            items = tableMenuItems(context: context)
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
            let selection = editor.selectedRange
            editor.makeEditorFirstResponder()
            if editor.selectedRange != selection { editor.selectedRange = selection }
            apply()
        }
    }

    private func formatMenuItems(context: any AccountContextProtocol) -> [ContextMenuItem] {
        let editor = self.editor
        let cs = editor.currentFormatState()
        let ps = editor.currentParagraphFormatState().style
        func fmt(_ title: String, _ on: Bool, _ icon: TelegramThemeImage, _ apply: @escaping () -> Void) -> ContextMenuItem {
            ContextMenuItem(title, handler: formatAction(apply), state: on ? .on : nil,
                            itemImage: RichTextEditorCoordinator.menuIcon(icon))
        }
        func sty(_ title: String, _ name: ParagraphStyleName, _ icon: TelegramThemeImage, premium: Bool = false, titleFont: NSFont? = nil) -> ContextMenuItem {
            let handler = formatAction { editor.setParagraphStyle(name) }
            let state: NSControl.StateValue? = ps == name ? .on : nil
            let image = RichTextEditorCoordinator.menuIcon(icon)
            let locked = premium && !context.isPremium
            let item: ContextMenuItem
            if let titleFont {
                let attr = NSAttributedString.initialize(string: title, color: presentation.colors.text, font: titleFont)
                item = HeadingMenuItem(title, displayTitle: attr, handler: handler, state: state, itemImage: image, locked: locked)
            } else {
                item = ContextMenuItem(title, handler: handler, state: state, itemImage: image, locked: locked)
            }
            if item.locked { item.lockImage = TelegramThemeHooks.shared.image(.iconMenuStar) }
            return item
        }
        let heading = ContextMenuItem(L.richTextEditor.heading, itemImage: RichTextEditorCoordinator.menuIcon(.menuHeading))
        let headingMenu = ContextMenu(presentation: .current(presentation.colors))
        headingMenu.addItem(sty("Heading 1", .heading1, .menuHeading1, premium: true, titleFont: .bold(16)))
        headingMenu.addItem(sty("Heading 2", .heading2, .menuHeading2, premium: true, titleFont: .bold(15)))
        headingMenu.addItem(sty("Heading 3", .heading3, .menuHeading3, premium: true, titleFont: .bold(14)))
        headingMenu.addItem(sty("Heading 4", .heading4, .menuHeading4, premium: true, titleFont: .semibold(13)))
        headingMenu.addItem(sty("Heading 5", .heading5, .menuHeading5, premium: true, titleFont: .medium(13)))
        headingMenu.addItem(sty("Heading 6", .heading6, .menuHeading6, premium: true, titleFont: .medium(12)))
        heading.submenu = headingMenu
        return [
            heading,
            sty(L.richTextEditor.text, .body, .menuText),
            ContextSeparatorItem(),
            fmt(L.textView.transformBold, cs.bold, .menuBold) { editor.toggleBold() },
            fmt(L.textView.transformItalic, cs.italic, .menuItalic) { editor.toggleItalic() },
            fmt(L.textView.transformUnderline, cs.underline, .menuUnderline) { editor.toggleUnderline() },
            fmt(L.textView.transformStrikethrough, cs.strikethrough, .menuStrikethrough) { editor.toggleStrikethrough() },
            fmt(L.textView.transformCode, cs.inlineCode, .menuCode) { editor.toggleInlineCode() },
            ContextMenuItem(L.textView.transformSpoiler, handler: formatAction { editor.toggleSpoiler() }, state: cs.spoiler ? .on : nil,
                            itemImage: RichTextEditorCoordinator.menuIcon(.menuSpoiler)),
            { () -> ContextMenuItem in
                let item = ContextMenuItem(L.richTextEditor.formula, handler: { [weak editor, weak context] in
                    guard let editor, let context else { return }
                    RichTextEditorCoordinator.presentLatexPrompt(editor, context: context)
                }, itemImage: RichTextEditorCoordinator.menuIcon(.menuFormula), locked: !context.isPremium)
                if item.locked { item.lockImage = TelegramThemeHooks.shared.image(.iconMenuStar) }
                return item
            }(),
            ContextSeparatorItem(),
            { () -> ContextMenuItem in
                let item = ContextMenuItem(L.richTextEditor.menuInlineButton, handler: { [weak editor, weak context] in
                    guard let editor, let context else { return }
                    RichTextEditorCoordinator.presentNewButtonSheet(editor, isBlockPill: false, context: context)
                }, itemImage: RichTextEditorCoordinator.menuIcon(.menuAddButton), locked: !context.isPremium)
                if item.locked { item.lockImage = TelegramThemeHooks.shared.image(.iconMenuStar) }
                item.isEnabled = editor.canInsertInlineButton && !editor.hasStructuralTableSelection
                return item
            }(),
            { () -> ContextMenuItem in
                let item = ContextMenuItem(L.richTextEditor.menuButtonRow, handler: { [weak editor, weak context] in
                    guard let editor, let context else { return }
                    RichTextEditorCoordinator.presentNewButtonSheet(editor, isBlockPill: true, context: context)
                }, itemImage: RichTextEditorCoordinator.menuIcon(.menuButtonRow), locked: !context.isPremium)
                if item.locked { item.lockImage = TelegramThemeHooks.shared.image(.iconMenuStar) }
                item.isEnabled = editor.canInsertButtonRow
                return item
            }(),
        ]
    }

    private func listMenuItems(context: any AccountContextProtocol) -> [ContextMenuItem] {
        let editor = self.editor
        let list = editor.currentParagraphFormatState().list
        func icon(_ r: TelegramThemeImage) -> (NSColor, ContextMenuItem) -> AppMenuItemImageDrawable { RichTextEditorCoordinator.menuIcon(r) }
        let inTable = editor.isCaretInTable
        func premium(_ item: ContextMenuItem) -> ContextMenuItem {
            if item.locked { item.lockImage = TelegramThemeHooks.shared.image(.iconMenuStar) }
            item.isEnabled = !inTable
            return item
        }
        let locked = !context.isPremium
        return [
            { () -> ContextMenuItem in
                let item = ContextMenuItem(L.richTextEditor.listNone, handler: formatAction { editor.setList(nil) }, state: list == .none ? .on : nil, itemImage: icon(.menuNone))
                item.isEnabled = !inTable
                return item
            }(),
            premium(ContextMenuItem(L.richTextEditor.bulletList, handler: formatAction { editor.setList(.bullet) }, state: list == .marker(.bullet) ? .on : nil, itemImage: icon(.menuBulletList), locked: locked)),
            premium(ContextMenuItem(L.richTextEditor.numberedList, handler: formatAction { editor.setList(.ordered) }, state: list == .marker(.ordered) ? .on : nil, itemImage: icon(.menuNumberedList), locked: locked)),
            premium(ContextMenuItem(L.richTextEditor.checklist, handler: formatAction { editor.setList(.checklist) }, state: list == .marker(.checklist) ? .on : nil, itemImage: icon(.menuChecklist), locked: locked)),
            ContextSeparatorItem(),
            ContextMenuItem(L.richTextEditor.increaseIndent, handler: formatAction { editor.indent() }, itemImage: icon(.menuIndent)),
            ContextMenuItem(L.richTextEditor.decreaseIndent, handler: formatAction { editor.outdent() }, itemImage: icon(.menuOutdent)),
        ]
    }

    private func quoteMenuItems() -> [ContextMenuItem] {
        let editor = self.editor
        func icon(_ r: TelegramThemeImage) -> (NSColor, ContextMenuItem) -> AppMenuItemImageDrawable { RichTextEditorCoordinator.menuIcon(r) }
        return [
            { () -> ContextMenuItem in
                let item = ContextMenuItem(L.textView.transformQuote, handler: formatAction {
                    if editor.isCaretInCodeBlock {
                        editor.makeCodeBlock()
                    } else if editor.currentParagraphFormatState().isPullQuote {
                        editor.makePullQuote()
                    }
                    editor.wrapInBlockQuote()
                }, itemImage: icon(.menuQuote))
                item.isEnabled = !editor.isCaretInTable
                return item
            }(),
            { () -> ContextMenuItem in
                let item = ContextMenuItem(L.richTextEditorWindow.pullQuote, handler: formatAction {
                    if editor.isCaretInCodeBlock {
                        editor.makeCodeBlock()
                    }
                    editor.makePullQuote()
                }, itemImage: icon(.menuPullquote))
                item.isEnabled = !editor.isCaretInTable
                return item
            }(),
            { () -> ContextMenuItem in
                let item = ContextMenuItem(L.richTextEditorWindow.codeBlock, handler: formatAction {
                    if editor.currentParagraphFormatState().isPullQuote {
                        editor.makePullQuote()
                    }
                    if !editor.isCaretInCodeBlock {
                        editor.makeCodeBlock()
                    }
                }, itemImage: icon(.menuCode))
                item.isEnabled = !editor.isCaretInTable
                return item
            }(),
        ]
    }

    private func tableMenuItems(context: any AccountContextProtocol) -> [ContextMenuItem] {
        let editor = self.editor
        func item(_ title: String, _ icon: TelegramThemeImage, mode: AppMenu.ItemMode = .normal, premium: Bool = false, _ apply: @escaping () -> Void) -> ContextMenuItem {
            let item = ContextMenuItem(title, handler: formatAction(apply), itemMode: mode, itemImage: RichTextEditorCoordinator.menuIcon(icon), locked: premium && !context.isPremium)
            if item.locked { item.lockImage = TelegramThemeHooks.shared.image(.iconMenuStar) }
            return item
        }
        guard editor.isCaretInTable else {
            return [item(L.richTextEditor.insertTable, .menuTable, premium: true) { editor.insertTable(rows: 2, cols: 2) }]
        }
        let hl = RichTextEditorCoordinator.cellHighlightColor
        return [
            item(L.richTextEditor.insertAbove, .menuAddAbove) { editor.insertTableRowAbove() },
            item(L.richTextEditor.insertBelow, .menuAddBelow) { editor.insertTableRowBelow() },
            item(L.richTextEditor.insertLeft, .menuAddLeft) { editor.insertTableColumnLeft() },
            item(L.richTextEditor.insertRight, .menuAddRight) { editor.insertTableColumnRight() },
            ContextSeparatorItem(),
            item(L.richTextEditor.highlight, .menuHighlight) { editor.setTableCellHighlight(hl) },
            item(L.richTextEditor.removeHighlight, .menuRemoveHighlight) { editor.removeTableCellHighlight() },
            ContextSeparatorItem(),
            item(L.richTextEditor.alignLeft, .menuAlignLeft) { editor.setTableColumnAlignment(.left) },
            item(L.richTextEditor.alignCenter, .menuCenterHorizontal) { editor.setTableColumnAlignment(.center) },
            item(L.richTextEditor.alignRight, .menuAlignRight) { editor.setTableColumnAlignment(.right) },
            ContextSeparatorItem(),
            ContextMenuItem(editor.isCaretTableBordered ? L.richTextEditor.tableBordersOff : L.richTextEditor.tableBordersOn,
                            handler: formatAction { editor.toggleTableBordered() }),
            ContextMenuItem(editor.isCaretTableCompact ? L.richTextEditor.tableCompactOff : L.richTextEditor.tableCompactOn,
                            handler: formatAction { editor.toggleTableCompact() }),
            ContextSeparatorItem(),
            item(L.richTextEditor.deleteRow, .menuDeleteCell, mode: .destruct) { editor.deleteTableRow() },
            item(L.richTextEditor.deleteColumn, .menuDeleteCell, mode: .destruct) { editor.deleteTableColumn() },
        ]
    }

    private func attachMenuItems(context: any AccountContextProtocol) -> [ContextMenuItem] {
        let editor = self.editor
        let mediaCache = self.mediaFileCache
        let mediaDisposable = self.mediaDisposable
        let mediaInteraction = self.mediaInteraction
        let analyticsContext = self.analyticsContext
        func premium(_ item: ContextMenuItem) -> ContextMenuItem {
            if item.locked { item.lockImage = TelegramThemeHooks.shared.image(.iconMenuStar) }
            item.isEnabled = !editor.isCaretInTable
            return item
        }
        let locked = !context.isPremium
        return [
            premium(ContextMenuItem(L.inputAttach.popoverPhotoOrVideo, handler: { [weak editor, weak context] in
                guard let editor, let context else { return }
                RichTextEditorCoordinator.presentImagePicker(editor, context: context, cache: mediaCache, disposable: mediaDisposable, analyticsContext: analyticsContext)
            }, itemImage: MenuAnimation.menu_shared_media.value, locked: locked)),
            premium(ContextMenuItem(L.inputAttach.popoverFile, handler: { [weak editor, weak context] in
                guard let editor, let context else { return }
                RichTextEditorCoordinator.presentFilePicker(editor, context: context, cache: mediaCache, disposable: mediaDisposable, analyticsContext: analyticsContext)
            }, itemImage: MenuAnimation.menu_file.value, locked: locked)),
            premium(ContextMenuItem(L.inputAttach.popoverLocation, handler: { [weak editor, weak context] in
                guard let editor, let context else { return }
                RichTextEditorCoordinator.presentLocationPicker(editor, context: context, cache: mediaCache, interaction: mediaInteraction, analyticsContext: analyticsContext)
            }, itemImage: MenuAnimation.menu_location.value, locked: locked)),
            premium(ContextMenuItem(L.inputAttach.popoverMusic, handler: { [weak editor, weak context] in
                guard let editor, let context else { return }
                RichTextEditorCoordinator.presentAudioPicker(editor, context: context, cache: mediaCache, disposable: mediaDisposable, analyticsContext: analyticsContext)
            }, itemImage: MenuAnimation.menu_music.value, locked: locked)),
        ]
    }

    private func ensureAnchor(in view: NSView) -> Control {
        if let anchorView, anchorView.superview === view { return anchorView }
        anchorView?.removeFromSuperview()
        let anchor = Control(frame: .zero)
        anchor.userInteractionEnabled = false
        view.addSubview(anchor)
        anchorView = anchor
        return anchor
    }

    private func showContextMenu(_ items: [ContextMenuItem], elementId: String, in view: LoomView) {
        guard !items.isEmpty, let window = view.window else { return }
        let rect = view.element(id: elementId).map { view.rect(of: $0) } ?? NSRect(x: 0, y: 0, width: 30, height: 30)
        let anchor = ensureAnchor(in: view)
        anchor.frame = rect
        let event: NSEvent
        if let current = NSApp.currentEvent, current.window === window,
           current.type == .leftMouseDown || current.type == .leftMouseUp || current.type == .rightMouseDown || current.type == .rightMouseUp {
            event = current
        } else {
            let point = view.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
            guard let synthetic = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            event = synthetic
        }
        let menu = ContextMenu(presentation: .current(presentation.colors))
        for item in items { menu.addItem(item) }
        AppMenu(menu: menu).show(event: event, view: anchor)
    }
}

@available(macOS 12, *)
final class RichTextEditorCanvasControl: LoomNativeControl {
    private let container: RichTextEditorCanvasContainer
    private var clipTop: CGFloat = 62

    var view: NSView { container }

    init(session: EditorSession) {
        container = RichTextEditorCanvasContainer(editor: session.editor)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let name = element.style.image
        if name.hasPrefix(RichTextEditorLoomLibrary.canvasPrefix),
           let parsed = Double(name.dropFirst(RichTextEditorLoomLibrary.canvasPrefix.count)) {
            clipTop = CGFloat(parsed)
            container.clipTop = clipTop
        }
    }

    func frame(for rect: CGRect) -> CGRect {
        let topClip = max(0, clipTop - rect.minY)
        let visibleHeight = max(0, rect.height - topClip)
        container.updateEditorFrame(CGRect(x: 0, y: -topClip, width: rect.width, height: rect.height))
        return CGRect(x: rect.minX, y: rect.minY + topClip, width: rect.width, height: visibleHeight)
    }
}

@available(macOS 12, *)
private final class RichTextEditorCanvasContainer: NSView {
    private weak var editor: RichTextEditorView?
    private weak var registeredWindow: Window?
    var clipTop: CGFloat = 62

    init(editor: RichTextEditorView) {
        self.editor = editor
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        if editor.superview !== self {
            editor.removeFromSuperview()
            addSubview(editor)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        registeredWindow?.removeAllHandlers(for: self)
    }

    override var isFlipped: Bool { true }

    func updateEditorFrame(_ rect: CGRect) {
        guard let editor, editor.frame != rect else { return }
        editor.frame = rect
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        registeredWindow?.removeAllHandlers(for: self)
        registeredWindow = nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window = window as? Window else { return }
        registeredWindow = window
        func register(_ key: KeyboardKey, _ flags: NSEvent.ModifierFlags, _ action: @escaping (RichTextEditorView) -> Void) {
            window.set(handler: { [weak self] _ -> KeyHandlerResult in
                guard let editor = self?.editor else { return .rejected }
                editor.makeEditorFirstResponder()
                action(editor)
                return .invoked
            }, with: self, for: key, priority: .modal, modifierFlags: flags)
        }
        register(.B, [.command]) { $0.toggleBold() }
        register(.I, [.command]) { $0.toggleItalic() }
        register(.U, [.command]) { $0.toggleUnderline() }
        register(.M, [.command, .shift]) { $0.toggleInlineCode() }
        register(.X, [.command, .shift]) { $0.toggleStrikethrough() }
        register(.P, [.command, .shift]) { $0.toggleSpoiler() }
        register(.Z, [.command]) { $0.undo() }
        register(.Z, [.command, .shift]) { $0.redo() }
    }

    override func scrollToVisible(_ rect: NSRect) -> Bool {
        guard let loomView = superview as? LoomView, let scroll = loomView.firstScroll() else {
            return super.scrollToVisible(rect)
        }
        let inLoom = convert(rect, to: loomView)
        let visibleTop = clipTop
        let visibleBottom = loomView.bounds.height
        let current = scroll.scrollOffset.y
        if inLoom.minY < visibleTop {
            loomView.scroll(scroll, toOffset: max(0, current - (visibleTop - inLoom.minY)), animated: false)
            return true
        }
        if inLoom.maxY > visibleBottom {
            let maxOffset = max(0, scroll.contentSize.height - scroll.frame.height)
            loomView.scroll(scroll, toOffset: min(maxOffset, current + (inLoom.maxY - visibleBottom)), animated: false)
            return true
        }
        return false
    }
}

@available(macOS 12, *)
private final class MediaGroupControlsView: NSView {
    private let onMore: (Int, NSEvent?) -> Void
    private let onAdd: () -> Void
    private let onToggle: (() -> Void)?
    private var buttons: [ImageButton] = []

    init(context: MediaControlsContext, accent: NSColor,
         moreIcon: CGImage, addIcon: CGImage, toggleIcon: CGImage?, toggleTooltip: String?,
         onMore: @escaping (Int, NSEvent?) -> Void, onAdd: @escaping () -> Void, onToggle: (() -> Void)?) {
        self.onMore = onMore; self.onAdd = onAdd; self.onToggle = onToggle
        super.init(frame: CGRect(origin: .zero, size: context.areaSize))
        wantsLayer = true

        let pill: CGFloat = 36, inset: CGFloat = 6

        func glassButton(_ image: CGImage) -> ImageButton {
            let b = ImageButton()
            b.set(image: image, for: .Normal)
            b.setFrameSize(NSMakeSize(pill, pill))
            b.setGlassEffect(size: NSMakeSize(pill, pill), tintColor: nil)
            addSubview(b)
            buttons.append(b)
            return b
        }

        for (i, tile) in context.tileFrames.enumerated() {
            let b = glassButton(moreIcon)
            b.setFrameOrigin(NSMakePoint(tile.minX + inset, tile.minY + inset))
            b.appTooltip = L.richTextEditor.more
            b.set(handler: { [weak self] control in self?.onMore(i, control.interactionEvent) }, for: .Click)
        }

        var x = context.areaSize.width - inset - pill
        let topY: CGFloat = inset
        if let toggleIcon, let onToggle {
            let t = glassButton(toggleIcon)
            t.setFrameOrigin(NSMakePoint(x, topY))
            t.appTooltip = toggleTooltip
            t.set(handler: { _ in onToggle() }, for: .Click)
            x -= (pill + inset)
        }
        let add = glassButton(addIcon)
        add.setFrameOrigin(NSMakePoint(x, topY))
        add.appTooltip = L.richTextEditor.addMedia
        add.set(handler: { _ in onAdd() }, for: .Click)
    }

    required convenience init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        for b in buttons where b.frame.contains(local) { return b }
        return nil
    }
}

private final class HeadingMenuItem: ContextMenuItem {
    fileprivate let displayTitle: NSAttributedString

    init(_ title: String, displayTitle: NSAttributedString, handler: @escaping () -> Void, state: NSControl.StateValue?, itemImage: ((NSColor, ContextMenuItem) -> AppMenuItemImageDrawable)?, locked: Bool) {
        self.displayTitle = displayTitle
        super.init(title, handler: handler, state: state, itemImage: itemImage, attributedTitle: displayTitle, customTextView: {
            let layout = TextViewLayout(displayTitle, maximumNumberOfLines: 1)
            layout.measure(width: .greatestFiniteMagnitude)
            let textView = TextView()
            textView.userInteractionEnabled = false
            textView.isSelectable = false
            textView.disableBackgroundDrawing = true
            textView.isEventLess = true
            textView.update(layout)
            return textView
        }, locked: locked)
    }

    required convenience init(coder decoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var rowFields: [String: Any] {
        let layout = TextViewLayout(displayTitle, maximumNumberOfLines: 1)
        layout.measure(width: .greatestFiniteMagnitude)
        return ["height": max(26, ceil(layout.layoutSize.height) + 8)]
    }

}
