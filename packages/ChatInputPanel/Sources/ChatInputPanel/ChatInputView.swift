import ChatCore
import PlatformServices
import ChatPermissions
import MediaRecorder
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import InputView
import RichTextEditorCore
import TelegramMedia
import TelegramContext
import TelegramTheme
import TelegramUtils
import InAppSettings
import ChatHistoryModel
import Foundation; import InputTextView; import Strings
import InputDataUI
import AppAnalytics
import ChatModeTypes
import LoomCore
import LoomUI

public protocol ChatInputDelegate: AnyObject {
    func inputChanged(height: CGFloat, animated: Bool)
}

func chatInputNewsBar(_ state: ChatState, newsFeedEnabled: Bool, document: ChatInputDocumentHost? = nil) -> LoomRecord? {
    guard case let .newsChannel(data, _, _) = state else { return nil }
    return ChatInputRootPlanner.shared.resolve("newsBar", [.bool(newsFeedEnabled), .bool(data.isMember), .bool(data.isMuted)], document: document, cache: false)
}

public final class ChatInputView {
    public var view: any LoomPageView { document.view }
    public var frame: NSRect { document.composerFrame }
    public var bounds: NSRect { document.composerBounds }
    private var window: HandlerWindow? { view.handlerWindow }
    private var backingScaleFactor: CGFloat { view.backingScaleFactor }

    public func updateFrame(_ frame: NSRect, motion: Value) {
        document.batch {
            document.composerFrame = frame
            applyLayout(size: frame.size, motion: motion)
        }
    }

    private func composerWindowPoint(_ point: NSPoint) -> NSPoint {
        view.convert(NSPoint(x: point.x, y: frame.maxY - point.y), to: nil)
    }

    private var bottomHeight: CGFloat = 0
    private let sendActivityDisposable = MetaDisposable(), presentationDisposable = MetaDisposable()
    public let ready = Promise<Bool>()
    public weak var delegate: ChatInputDelegate?
    public var chatInteraction: ChatInteraction {
        didSet {
            if oldValue !== chatInteraction {
                presentationDisposable.set(nil)
                updateSelection(size: bounds.size)
                updateMessageEffect(nil, animated: false)
            }
        }
    }

    let container: ChatInputDocumentComposer
    var accessory: ChatInputAccessoryProvider { container.accessory }
    public var sendButton: ChatInputSendProvider { container.sendControl }
    public var aiRewriteHeightFloor: CGFloat {
        get { container.aiRewriteHeightFloor }
        set { container.aiRewriteHeightFloor = newValue }
    }
    public var textFieldContainer: any LoomPageView { document.fieldView }
    public var textView: InputEditingSession { container.textView }
    public var attachMorphRegion: ModalMorphRegion? { container.attach.morphRegion }

    public func showAttachmentTooltip(_ text: String) {
        let region = attachMorphRegion, anchor = region?.view ?? view
        LoomTooltip.show(at: .init(view: anchor, rect: region?.rect ?? frame), text: text)
    }
    public var popupAnchor: NSRect {
        let field = textFieldContainer.rect(textFieldContainer.bounds, toHost: view)
        return NSRect(x: field.minX, y: min(field.minY, textFieldShape.rect.minY), width: field.width, height: field.maxY - min(field.minY, textFieldShape.rect.minY))
    }
    public var textFieldShape: (rect: CGRect, radius: CGFloat) {
        if let shape = container.rootGlass.textShape() { return shape }
        let rect = view.convert(textFieldContainer.bounds, from: textFieldContainer)
        return (rect, min(18, rect.height / 2))
    }

    private var currentChatTheme: TelegramPresentationTheme?
    private var recordingPanel, dismissingRecordingPanel: ChatInputRecordingPanel?
    struct MessageEffectPreviewRequest {
        let generation: UUID
        let badgeKey: String
        weak var window: PlatformWindow?
        let chatLocation: ChatLocation

        func matches(generation: UUID, badgeKey: String?, window: PlatformWindow?, chatLocation: ChatLocation) -> Bool {
            guard let expectedWindow = self.window else { return false }
            return self.generation == generation && self.badgeKey == badgeKey && expectedWindow === window && self.chatLocation.peerId == chatLocation.peerId && self.chatLocation.threadId == chatLocation.threadId
        }
    }

    private var messageEffect: (key: String, registration: FrameSourceRegistration)?
    private var selectedMessageEffect: AvailableMessageEffects.MessageEffect?
    private let messageEffectArtworkDisposable = MetaDisposable()
    private var messageEffectMedia: String? { didSet { if let oldValue { LoomMediaData.remove(id: oldValue) } } }
    private weak var messageEffectFlight: PlatformHost?
    private var messageEffectFlightRequest: EmojiFirstFrameRequest?
    private var messageEffectPreviewGeneration = UUID()

    public let document: ChatInputDocumentHost
    private let stateProvider: ChatInputStateProvider
    private var selectionPart: ChatInputPartScreen?
    public weak var dictationEnhance: ChatDictationEnhanceLoom?

    private var pasteCoordinator: ChatDocumentPasteCoordinator?
    private let accessoryDisposable = MetaDisposable()
    private var pluginAccessory: ChatPluginHooks.InputAccessory? { container.pluginAccessory }
    private var pluginAccessoryPeer: EnginePeer.Id?
    private var pluginAccessoryPrefix = ""
    private let richDraftDisposable = MetaDisposable(), inlineRichDraftStoreDisposable = MetaDisposable()
    private var hasPendingInlineRichDraftStore = false
    private let incomingTypingDraftDisposable = MetaDisposable(), newsFeedAccessDisposable = MetaDisposable()
    private var newsFeedAccessObserved = false
    private var newsFeedAccess: Bool?
    private var incomingTypingDraftKey: (peerId: EnginePeer.Id, threadId: Int64?)?
    private var canStopIncomingStreamingMessage = false
    private var replyMarkupLoom: ChatInputPartScreen?
    private let textInteractions: TextView_Interactions
    private final class KeyOwner {}
    private let richDraftKeys = KeyOwner()
    private var deletedRichDraft: (page: InstantPage, origin: AnalyticsContext)?
    private var markNextTextChangeToFalseActivity = false
    private var animatesInputLayout = true
    private var customSetupPanel: ChatCustomSetupPanel?

    public var chatState: ChatState { setupState(container.chatInteraction.presentation.state) }
    public var currentActionRegion: InteractionContentAnchor.Region? { sendButton.currentActionRegion }
    public func showEmojiTooltip(_ text: String) {
        let actions = container.actions
        if actions.buttonRegion("entertainments") != nil { actions.showTooltip(text, button: "entertainments") }
        else { LoomTooltip.show(at: .init(view: view, rect: frame), text: text) }
    }
    public func showActionTooltip(_ text: String) {
        guard currentActionRegion != nil else { return }
        sendButton.screen.tooltip(text, at: sendButton.active.rawValue)
    }

    private func refreshSendButton(presentation: ChatPresentationInterfaceState? = nil, hasRichDraft: Bool? = nil, animated: Bool) {
        guard !sendButton.isDictating else { return }
        let plan = sendButton.update(ChatInputView.sendFacts(
            from: presentation ?? chatInteraction.presentation,
            hasRichDraft: hasRichDraft ?? (chatInteraction.richTextDraft != nil),
            canStopIncomingStreamingMessage: canStopIncomingStreamingMessage
        ), animated: animated)
        guard plan["layout"] == .bool(true) else { return }
        let motion = plan["motion"] ?? .null
        container.springsFieldMerge = plan["spring"] == .bool(true)
        defer { container.springsFieldMerge = false }
        if plan["moved"] == .bool(true) {
            let needed = height(for: frame.width)
            if motion != .null, let delegate, abs(needed - frame.height) > CGFloat(plan["threshold"]?.asDouble ?? 0) {
                delegate.inputChanged(height: needed, animated: true)
                return
            }
        }
        container.updateLayout(motion: motion)
    }

    public func setTranscribing(_ value: Bool, animated: Bool = false) {
        guard sendButton.isDictating != value else { return }
        sendButton.setDictating(value, animated: animated)
        if value { container.isTranscribing = true }
        needUpdateChatState(with: chatState, false)
        updateInput(chatInteraction.presentation, prevState: chatInteraction.presentation, animated: false)
        container.updateLayout(motion: .null)
        inputDidUpdateLayout(animated: false)
        if !value {
            container.isTranscribing = false
            refreshSendButton(animated: animated)
            inputDidUpdateLayout(animated: animated)
        }
    }

    public init(frame frameRect: NSRect, chatInteraction: ChatInteraction, scene: ChatComposerScene) {
        self.chatInteraction = chatInteraction
        textInteractions = TextView_Interactions()
        guard let composer = ChatInputDocumentComposer(frame: NSRect(origin: .zero, size: frameRect.size), chatInteraction: chatInteraction, textInteractions: textInteractions) else {
            fatalError("ChatInputView: the Loom composer needs a LoomUI context")
        }
        guard let document = ChatInputDocumentHost(scene: scene, frame: frameRect, textView: composer.textView) else {
            fatalError("ChatInputView: the Loom composer did not open")
        }
        self.container = composer
        self.document = document
        self.stateProvider = ChatInputStateProvider(chatInteraction: chatInteraction, document: document)
        document.onBoost = { [weak self] count in self?.chatInteraction.boostToUnrestrict(.unblockText(count)) }
        document.enhance = { [weak self] in
            guard let self, let enhance = dictationEnhance, enhance.isShown else { return .null }
            return [enhance.anchor?(view).map { loomD($0) } ?? .null, loomD(backingScaleFactor)]
        }
        document.onEffectEnd = { [weak self] in self?.stopMessageEffect() }
        composer.placeRecording = { [weak self] in self?.recordingPanel?.place($0, motion: $1) }
        composer.bind(document: document, updatePlaceholder: { [weak self] in self?.updatePlaceholder() })
        let willChangeWindow = view.onWindowWillChange
        view.onWindowWillChange = { [weak self] window in
            self?.willMove(to: window as? PlatformWindow)
            willChangeWindow?(window)
        }
        let changeWindow = view.onWindowChange
        view.onWindowChange = { [weak self] change in
            changeWindow?(change)
            if case .attachment = change { self?.didMoveToWindow() }
        }
        textView.context = chatInteraction.interactionContext
        textView.isSecretChat = chatInteraction.peerId.namespace == Namespaces.Peer.SecretChat || chatInteraction.presentation.peer?.isSecretChat == true
        textView.analyticsContextProvider = { [weak self] in self?.chatInteraction.captureAnalyticsContext() ?? Analytics.shared.unresolvedContext() }
        applyAppearance(theme)

        textInteractions.inputDidUpdate = { [weak self] state in
            guard let self else { return }
            self.chatInteraction.voiceTranscription?.composerDidUpdate(state.textInputState())
            self.set(state)
            self.inputDidUpdateLayout(animated: self.animatesInputLayout)
        }
        textInteractions.processEnter = { [weak self] event in self?.textViewEnterPressed(event) ?? true }
        textInteractions.processPaste = { [weak self] pasteboard in self?.processPaste(pasteboard) ?? false }
        textInteractions.processAttriburedCopy = { LinkHooks.executor?.copyAttributedString($0) ?? false }
        if let contents = chatInteraction.mode.customChatContents, let pattern = contents.pasteTokenPattern {
            textView.tokens = InputTextTokens(
                pattern: pattern,
                title: { [weak contents] in contents?.pasteTokenInfo($0)?.title },
                accessibilityLabel: { [weak contents] in contents?.pasteTokenInfo($0)?.accessibilityLabel },
                expanded: { [weak contents] in contents?.pasteTokenInfo($0)?.text },
                collapse: { [weak contents] in contents?.pasteToken(for: $0) }
            )
        }

        container.openRichEditor = { [weak self] in
            guard let self else { return }
            if #available(macOS 12, *) { ChatInputPanelHooks.showRichTextEditor(self.chatInteraction, .empty, nil) }
        }
        container.sendRichDraft = { [weak self] in self?.sendInlineRichDraft() }
        chatInteraction.storePendingRichTextDraft = { [weak self] in
            guard let self, self.hasPendingInlineRichDraftStore else { return }
            self.cancelInlineRichDraftStore()
            self.storeInlineRichDraft(threadId: self.chatInteraction.chatLocation.threadId)
        }
        chatInteraction.flushRichTextDraft = { [weak self] in
            self?.cancelInlineRichDraftStore()
            guard let self, let preview = self.container.richDraftPreview, preview.isInlineEditing, let blocks = preview.currentOutgoing() else { return }
            let (origin, presentation) = self.chatInteraction.captureAnalyticsContext().presenting()
            defer { presentation.end() }
            self.chatInteraction.setDraft(composeRichMessage(from: blocks, media: preview.currentMedia()), analyticsContext: origin)
        }
        container.richDraftHeightChanged = { [weak self] in self?.inputDidUpdateLayout(animated: true) }
        container.stagedFilesChanged = { [weak self] in self?.refreshSendButton(animated: true) }
        container.richDraftContentChanged = { [weak self] in self?.scheduleInlineRichDraftStore() }
        richDraftDisposable.set((chatInteraction.richTextDraftSignal |> deliverOnMainQueue).start(next: { [weak self] page in
            guard let self else { return }
            let shownPage = self.chatInteraction.presentation.textRestriction == nil ? page : nil
            if self.container.setRichDraft(shownPage, theme: self.currentChatTheme ?? theme) {
                self.inputDidUpdateLayout(animated: true)
            }
            self.refreshSendButton(hasRichDraft: shownPage != nil, animated: true)
            if page != nil { self.deletedRichDraft = nil }
            self.updateRichDraftKeyHandlers()
        }))
        chatInteraction.reloadRichTextDraft()
        bindIncomingTypingDraft(for: chatInteraction.chatLocation, animated: false)
    }

    private func scheduleInlineRichDraftStore() {
        hasPendingInlineRichDraftStore = true
        let threadId = chatInteraction.chatLocation.threadId
        inlineRichDraftStoreDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(0.5, queue: .mainQueue())).start(completed: { [weak self] in
            self?.storeInlineRichDraft(threadId: threadId)
        }))
    }

    private func cancelInlineRichDraftStore() {
        hasPendingInlineRichDraftStore = false
        inlineRichDraftStoreDisposable.set(nil)
    }

    private func storeInlineRichDraft(threadId: Int64?) {
        hasPendingInlineRichDraftStore = false
        guard let preview = container.richDraftPreview, preview.isInlineEditing, let blocks = preview.currentOutgoing() else { return }
        if let page = richTextInstantPage(from: blocks, media: preview.currentMedia()) {
            chatInteraction.storeRichTextDraftSnapshot(page, threadId: threadId)
        }
    }

    private func bindIncomingTypingDraft(for chatLocation: ChatLocation, animated: Bool) {
        let key = (peerId: chatLocation.peerId, threadId: chatLocation.threadId)
        guard incomingTypingDraftKey.map({ $0 == key }) != true else { return }
        incomingTypingDraftKey = key
        updateCanStopIncomingStreamingMessage(false, animated: animated)

        let signal: Signal<Bool, NoError> = chatInteraction.mode.customChatContents.map { contents in
            .single(contents.isAnswering) |> then(contents.kindUpdated |> deliverOnMainQueue |> map { contents.isAnswering })
        } ?? chatInteraction.interactionContext.engine.loomReadCanStopTypingDraft(peerId: key.peerId, threadId: key.threadId)
        incomingTypingDraftDisposable.set((signal |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] canStop in
            guard let self, self.incomingTypingDraftKey.map({ $0 == key }) == true else { return }
            self.updateCanStopIncomingStreamingMessage(canStop, animated: true)
        }))
    }

    private func updateCanStopIncomingStreamingMessage(_ canStop: Bool, animated: Bool) {
        guard canStopIncomingStreamingMessage != canStop else { return }
        canStopIncomingStreamingMessage = canStop
        refreshSendButton(animated: animated)
    }

    private func removeRichDraftKeyHandlers() {
        chatInteraction.interactionContext.window.removeAllHandlers(for: richDraftKeys)
    }

    private func updateRichDraftKeyHandlers() {
        removeRichDraftKeyHandlers()
        guard chatInteraction.presentation.textRestriction == nil else { return }
        func handle(_ key: KeyboardKey, _ modifiers: PlatformModifierFlags? = nil, _ action: @escaping (ChatInputView, PlatformInputEvent) -> KeyHandlerResult) {
            chatInteraction.interactionContext.window.set(key, modifiers, with: richDraftKeys, priority: .high) { [weak self] event in self.map { action($0, event) } ?? .rejected }
        }

        if chatInteraction.richTextDraft != nil {
            handle(.Return) { input, event in
                guard input.chatInteraction.richTextDraft != nil else { return .rejected }
                let silentResult = input.processRichDraftSilentSendShortcut(event)
                guard silentResult == .rejected, InterfaceRules.checkSendingAbility(for: event) else { return silentResult }
                input.chatInteraction.sendMessage(false, nil, input.chatInteraction.presentation.messageEffect)
                return .invoked
            }
            if #available(macOS 12, *) {
                handle(.Z, .command) { input, _ in
                    input.container.richDraftPreview?.undoInline()
                    return .invoked
                }
                handle(.Z, [.command, .shift]) { input, _ in
                    input.container.richDraftPreview?.redoInline()
                    return .invoked
                }
            } else {
                handle(.Delete) { input, _ in
                    guard let draft = input.chatInteraction.richTextDraft else { return .rejected }
                    input.deletedRichDraft = (draft, input.chatInteraction.captureAnalyticsContext())
                    input.chatInteraction.setRichTextDraft(nil)
                    return .invoked
                }
            }
        } else if deletedRichDraft != nil {
            handle(.Z, .command) { input, _ in
                guard let draft = input.deletedRichDraft, input.chatInteraction.presentation.effectiveInput.inputText.isEmpty else { return .rejected }
                input.deletedRichDraft = nil
                input.chatInteraction.setRichTextDraft(draft.page, analyticsContext: draft.origin)
                return .invoked
            }
        }
    }

    private func textLock(_ state: ChatPresentationInterfaceState) -> LoomRecord? {
        guard state.textRestriction != nil else { return nil }
        return ["boosts": state.textRestrictionBoosts.map { .int(Int($0)) } ?? .null,
                "allowed": .list(state.allowedSendingKinds.map(Value.string)),
                "color": .string(ChatTextSpans.loomColor((currentChatTheme ?? theme).colors.darkGrayText))]
    }

    public func set(_ state: Updated_ChatTextInputState) {
        guard chatInteraction.presentation.textRestriction == nil else { return }
        chatInteraction.updateEffectiveInputState(state.textInputState())
    }

    private func processRichDraftSilentSendShortcut(_ event: PlatformInputEvent) -> KeyHandlerResult {
        guard ChatSilentSendShortcut.matches(event) else { return .rejected }
        let window = chatInteraction.interactionContext.window
        guard !window.isComposingText, window.hasFocus(in: view) else { return .invokeNext }
        if !event.isARepeat, ChatSilentSendShortcut.isAvailable(for: chatInteraction) {
            chatInteraction.sendMessage(true, nil, chatInteraction.presentation.messageEffect)
        }
        return .invoked
    }

    public func textViewEnterPressed(_ event: PlatformInputEvent) -> Bool {
        let interaction = chatInteraction
        let context = interaction.interactionContext
        let silent = ChatSilentSendShortcut.matches(event)
        let transcription = interaction.voiceTranscription
        let length = textView.string().trimmed.length
        let plan = ChatInputRootPlanner.shared.resolve("returnKey", [[
            "silent": .bool(silent), "marked": .bool(silent && textView.hasMarkedText), "repeating": .bool(event.isARepeat),
            "silentAvailable": .bool(silent && !event.isARepeat && ChatSilentSendShortcut.isAvailable(for: interaction)),
            "sendShortcut": .bool(silent || InterfaceRules.checkSendingAbility(for: event)),
            "transcribing": .bool(transcription?.isActive == true), "length": .int(length), "limit": .int(Int(interaction.maxInputCharacters)),
            "premium": .bool(context.isPremium), "premiumBlocked": .bool(context.premiumIsBlocked), "files": .bool(interaction.mode.customChatContents?.hasStagedFiles == true),
            "forwards": .bool(!interaction.presentation.interfaceState.forwardIdsForSending.isEmpty), "editing": .bool(interaction.presentation.state == .editing)
        ]], document: document, cache: false)
        switch plan["action"]?.asString {
        case "ignore": break
        case "editTranscript": transcription?.perform(.edit)
        case "limit": LoomAppUI.info(plan["message"]?.asString ?? "", for: context.window)
        case "premiumLimit":
            LoomAppUI.ask(plan["message"]?.asString ?? "", ok: L.alert.ok, third: L.premium.getPremiumDouble, for: context.window) { answer in
                if answer.third { AppActions.perform(.featureShowPremiumLimit, context, (.caption(length), nil)) }
            }
        case "send":
            interaction.sendMessage(silent, nil, interaction.presentation.messageEffect)
            if interaction.peerIsAccountPeer {
                interaction.interactionContext.account.updateLocalInputActivity(peerId: interaction.activitySpace, activity: .typingText, isPresent: false)
            }
            markNextTextChangeToFalseActivity = true
        case "latest": interaction.scrollToLatest(true)
        default: return false
        }
        return true
    }

    public func height(for width: CGFloat) -> CGFloat {
        let limit = ChatInputRootPlanner.shared.resolve("editorHeight", [loomD(view.frame.height), loomD(backingScaleFactor)], document: document)
        if let maximum = limit["max"]?.asDouble { textInteractions.max_height = CGFloat(maximum) }
        let plan = container.height(for: width, keyboard: replyMarkupLoom?.isAttached == true ? container.keyboardHeight.map(loomD) ?? .null : .null)
        bottomHeight = plan.bottom
        return plan.height
    }

    public var responder: LoomFocusTarget? { container.richDraftPreview?.editorResponder as? LoomFocusTarget ?? textView.responder }

    public func updateInterface(with interaction: ChatInteraction) { document.batch { applyInterface(interaction) } }

    private func applyInterface(_ interaction: ChatInteraction) {
        chatInteraction = interaction
        sendButton.updateVoiceIcon(animated: false)
        needUpdateChatState(with: chatState, false)
        needUpdateReplyMarkup(with: interaction.presentation, false)
        updateMessageEffect(interaction.presentation.interfaceState.messageEffect, animated: false)
        updateAdditions(interaction.presentation, false)

        var previousPresentation = interaction.presentation
        presentationDisposable.set((interaction.presentationUpdates |> deliverOnMainQueue).start(next: { [weak self] update in
            let previous = previousPresentation
            previousPresentation = update.value
            guard let self, previous !== update.value else { return }
            self.document.batch {
                self.applyPresentationUpdate(update.value, oldValue: previous, animated: update.animated)
            }
        }))
        ready.set(accessory.nodeReady.get() |> map { _ in true } |> take(1))
        updateInput(interaction.presentation, prevState: ChatPresentationInterfaceState(chatLocation: interaction.chatLocation, chatMode: interaction.mode), animated: false)
    }

    private var textPlaceholder: String {
        let state = chatInteraction.presentation
        let mode: String
        switch chatInteraction.mode {
        case .thread(.comments): mode = "comments"
        case .thread(.replies): mode = "replies"
        case .thread(.topic): mode = "topic"
        case let .customChatContents(contents):
            switch contents.kind {
            case .awayMessageInput: mode = "away"
            case .greetingMessageInput: mode = "greeting"
            case .quickReplyMessageInput: mode = "quickReply"
            case .welcomeMessages: mode = "welcome"
            case .searchHashtag: mode = "hashtag"
            case .aiAssistant: mode = "assistant"
            }
        case .customLink: mode = "link"
        case .scheduled: mode = "scheduled"
        default: mode = "history"
        }
        let custom = chatInteraction.mode.customChatContents, peer = state.peer, reply = state.interfaceState.replyMessage
        let bot = (peer as? TelegramUser)?.botInfo
        let info: Value = [
            "mode": .string(mode), "stars": state.sendPaidMessageStars.map { .int(Int($0.value)) } ?? .null,
            "limit": custom?.messageLimit.map(Value.int) ?? .null, "history": state.historyCount.map(Value.int) ?? .null,
            "lockedReason": custom?.inputLockedReason.map(Value.string) ?? .null, "customPlaceholder": custom?.inputPlaceholder.map(Value.string) ?? .null,
            "peer": .bool(peer != nil), "restricted": .bool(state.textRestriction != nil), "normal": .bool(state.state == .normal),
            "document": true, "forum": .bool(peer.map(peerIsChannelForum) == true),
            "reply": .bool(reply != nil), "topic": reply?.associatedThreadInfo.map { .string($0.title) } ?? .null,
            "botForum": .bool(bot?.flags.contains(.hasForum) == true), "userManaged": .bool(bot?.flags.contains(.forumManagedByUser) == true),
            "thread": .bool(chatInteraction.chatLocation.threadId != nil), "edit": .bool(state.interfaceState.editState != nil),
            "keyboard": state.keyboardButtonsMessage?.replyMarkup?.placeholder.map(Value.string) ?? .null,
            "anonymous": .bool((peer as? TelegramChannel)?.hasPermission(.canBeAnonymous) == true),
            "channel": .bool(peer?.isChannel == true), "muted": .bool(peer.map { $0.isChannel && AccountPreferences(chatInteraction.context.account.id.int64).isChannelMessagesMuted($0.id) } == true),
            "account": .bool(chatInteraction.peerIsAccountPeer)
        ]
        return ChatInputRootPlanner.shared.resolve("placeholder", [info], document: document, cache: false)["text"]?.asString ?? ""
    }

    public func applyAppearance(_ theme: TelegramPresentationTheme) {
        currentChatTheme = theme
        if document.textLock != nil { document.textLock = textLock(chatInteraction.presentation) }
        document.scheduleSync()
        recordingPanel?.chatTheme = theme
        container.rootGlass.update(chatTheme: theme)
        stateProvider.chatTheme = theme
        updateSelection(size: bounds.size)
        accessory.publish()
        container.actions.refresh()
        sendButton.updateVoiceIcon(animated: false)
        needUpdateReplyMarkup(with: chatInteraction.presentation, false)
        accessory.update(with: chatInteraction.presentation, context: chatInteraction.interactionContext, animated: false)
        let colors = chatInteraction.interactionContext.myPeer.flatMap { EnginePeer($0).namePeerColor }.map { chatInteraction.interactionContext.peerNameColors.get($0) } ?? .init(main: theme.colors.accent)
        let editor = ChatInputRootPlanner.shared.resolve("editorAppearance", [LoomSkinHost.chatMetrics(for: "chat.screen")], document: document)
        textView.view.alignsCaretToText = editor["alignCaret"]?.isTruthy == true
        textView.inputTheme = theme.inputTheme.withUpdatedQuote(colors).withUpdatedPlaceholderColor(theme.colors[.init(stringValue: editor["placeholder"]?.asString ?? "") ?? .darkGrayText])
        updatePlaceholder()
    }

    private func applyPresentationUpdate(_ value: ChatPresentationInterfaceState, oldValue: ChatPresentationInterfaceState, animated: Bool) {
        let keyboard = value.replyKeyboard(in: document)
        let previousKeyboard = oldValue.replyKeyboard(in: document)
        let wasShown = previousKeyboard["shown"] == .bool(true)
        let visibilityChanged = (keyboard["shown"] == .bool(true)) != wasShown
        let toggle = keyboard["toggle"] == .bool(true)
        container.actions.applyPresentation(value, oldValue: oldValue, animated: animated, toggle: toggle,
                                            keyboardChanged: visibilityChanged || toggle != (previousKeyboard["toggle"] == .bool(true)))
        let lhs = value.interfaceState, rhs = oldValue.interfaceState
        let keyboardMessageChanged = value.keyboardButtonsMessage?.id != oldValue.keyboardButtonsMessage?.id
            || value.keyboardButtonsMessage?.stableVersion != oldValue.keyboardButtonsMessage?.stableVersion
        let previousPreview = oldValue.urlPreview?.1
        let samePreviewMedia = (value.urlPreview?.1).map { current in
            previousPreview.map { current.isEqual(to: $0) } ?? false
        } ?? (previousPreview == nil)
        let changes: Value = [
            "location": .bool(value.chatLocation != oldValue.chatLocation),
            "peerLocation": .bool(value.chatLocation.peerId != oldValue.chatLocation.peerId),
            "threadLocation": .bool(value.chatLocation.threadId != oldValue.chatLocation.threadId),
            "restriction": .bool(value.textRestriction != oldValue.textRestriction),
            "boosts": .bool(value.textRestrictionBoosts != oldValue.textRestrictionBoosts),
            "restricted": .bool(value.textRestriction != nil),
            "allowedKinds": .bool(value.allowedSendingKinds != oldValue.allowedSendingKinds),
            "input": .bool(value.effectiveInput != oldValue.effectiveInput),
            "inputText": .bool(value.effectiveInput.inputText != oldValue.effectiveInput.inputText),
            "state": .bool(value.state != oldValue.state),
            "pluginMounted": .bool(pluginAccessory != nil),
            "pluginAvailable": .bool(ChatPluginHooks.inputAccessory != nil),
            "stars": .bool(value.sendPaidMessageStars != oldValue.sendPaidMessageStars),
            "forwardMessages": .bool(!isEqualMessageList(lhs: lhs.forwardMessages, rhs: rhs.forwardMessages)),
            "forwardIds": .bool(lhs.forwardMessageIds != rhs.forwardMessageIds),
            "replyId": .bool(lhs.replyMessageId != rhs.replyMessageId),
            "edit": .bool(lhs.editState != rhs.editState),
            "previewURL": .bool(value.urlPreview?.0 != oldValue.urlPreview?.0),
            "previewDisabled": .bool(lhs.effectiveComposeDisableUrlPreview != rhs.effectiveComposeDisableUrlPreview),
            "previewMedia": .bool(!samePreviewMedia),
            "hiddenSenders": .bool(lhs.hideSendersName != rhs.hideSendersName),
            "hiddenCaptions": .bool(lhs.hideCaptions != rhs.hideCaptions),
            "linkPosition": .bool(lhs.effectiveLinkBelowMessage != rhs.effectiveLinkBelowMessage),
            "largeMedia": .bool(lhs.effectiveLargeMedia != rhs.effectiveLargeMedia),
            "peer": .bool(value.peer.flatMap(EnginePeer.init) != oldValue.peer.flatMap(EnginePeer.init)),
            "suggestedPost": .bool(lhs.suggestPost != rhs.suggestPost),
            "keyboardMessage": .bool(keyboardMessageChanged),
            "keyboardVisibility": .bool(!keyboardMessageChanged && visibilityChanged),
            "effect": .bool(lhs.messageEffect != rhs.messageEffect)
        ]
        let plan = ChatInputRootPlanner.shared.resolve("root", [["presentationChanges": changes]], document: document)
        if plan["rebindLocation"] == .bool(true) {
            bindIncomingTypingDraft(for: value.chatLocation, animated: animated)
            if plan["switchLocation"] == .bool(true) {
                if hasPendingInlineRichDraftStore { storeInlineRichDraft(threadId: oldValue.chatLocation.threadId) }
                cancelInlineRichDraftStore()
                container.richDraftPreview?.reseedEditorOnNextUpdate()
                deletedRichDraft = nil
                chatInteraction.reloadRichTextDraft()
                chatInteraction.loadPersistentRichTextDraft()
            }
        }
        refreshSendButton(presentation: value, animated: animated)

        if plan["textPermission"] == .bool(true) {
            if value.textRestriction != nil, container.richDraftPreview != nil {
                cancelInlineRichDraftStore()
                storeInlineRichDraft(threadId: value.chatLocation.threadId)
            }
            if container.setRichDraft(value.textRestriction == nil ? chatInteraction.richTextDraft : nil, theme: currentChatTheme ?? theme) {
                inputDidUpdateLayout(animated: animated)
            }
            updateRichDraftKeyHandlers()
        }
        if plan["refreshInput"] == .bool(true) {
            updateInput(value, prevState: oldValue, animated: animated, updatesLoomActions: false)
        }
        if plan["refreshPlugin"] == .bool(true) { refreshPluginAccessory() }
        if plan["refreshPlaceholder"] == .bool(true) { updatePlaceholder() }
        updateAttachments(value, animated)

        if plan["refreshAdditions"] == .bool(true) { updateAdditions(value, animated) }
        if selectionPart != nil, value.selectionState?.selectedIds.count != oldValue.selectionState?.selectedIds.count
            || value.canInvokeBasicActions != oldValue.canInvokeBasicActions || value.selectionPeerKind != oldValue.selectionPeerKind {
            updateSelection(size: bounds.size)
        }
        if plan["refreshState"] == .bool(true) { needUpdateChatState(with: value.state, animated) }

        if plan["refreshKeyboard"] == .bool(true) {
            needUpdateReplyMarkup(with: value, animated, previous: oldValue, keyboardPlan: keyboard, wasShown: wasShown)
            inputDidUpdateLayout(animated: animated)
        }
        if plan["switchLocation"] == .bool(true) { updateMessageEffect(nil, animated: false) }
        if plan["refreshEffect"] == .bool(true) { updateMessageEffect(lhs.messageEffect, animated: animated) }
        if messageEffect != nil {
            document.planningRuntime.handle("effectInput", [.bool(value.effectiveInput.inputText.isEmpty), .bool(lhs.editState != nil), .bool(animated)])
        }
    }

    private func willMove(to newWindow: PlatformWindow?) {
        if window != nil, window !== newWindow {
            cancelMessageEffectPreview()
            if messageEffect != nil { document.planningRuntime.handle("effectLanded") }
        }
    }

    private func didMoveToWindow() {
        recordingPanel?.setWindow(window)
        refreshPluginAccessory()
    }

    public func refreshPluginAccessory() {
        guard pluginAccessory != nil || ChatPluginHooks.inputAccessory != nil else { return }
        let state = chatInteraction.presentation
        let peer = chatInteraction.peerId
        let input = state.effectiveInput.inputText.utf8.prefix(257)
        let prefix: String? = (window != nil && chatInteraction.mode == .history && state.state == .normal
            && chatInteraction.chatLocation.threadId == nil
            && permissionText(from: state.peer, for: .banSendText, cachedData: state.cachedData) == nil
            && input.first == 47 && input.count <= 256
            && input.dropFirst().allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 })
            ? String(decoding: input, as: UTF8.self) : nil

        if let prefix, pluginAccessoryPeer == peer, let pluginAccessory, ChatPluginHooks.inputAccessory != nil, pluginAccessory.isActive() {
            if prefix != pluginAccessoryPrefix {
                pluginAccessoryPrefix = prefix
                pluginAccessory.updatePrefix(prefix)
            }
            return
        }
        let hadAccessory = pluginAccessory != nil
        pluginAccessory?.close()
        container.pluginAccessory = prefix.flatMap { ChatPluginHooks.inputAccessory?(chatInteraction.interactionContext, peer, $0) }
        pluginAccessoryPeer = pluginAccessory == nil ? nil : peer
        pluginAccessoryPrefix = prefix ?? ""
        if window != nil, hadAccessory || pluginAccessory != nil { inputDidUpdateLayout(animated: false) }
    }

    static func messageEffectBadgeFrame(composerWidth: CGFloat, document: ChatInputDocumentHost? = nil) -> NSRect {
        let plan = ChatInputRootPlanner.shared.resolve("effectBadge", [loomD(composerWidth)], document: document)
        return ChatInputRootPlanner.rect(plan["frame"]) ?? .zero
    }

    private var messageEffectBadgeFrame: NSRect { Self.messageEffectBadgeFrame(composerWidth: bounds.width, document: document) }

    private func cancelMessageEffectPreview() {
        messageEffectPreviewGeneration = UUID()
        messageEffectArtworkDisposable.set(nil)
        messageEffectFlightRequest?.cancel()
        messageEffectFlightRequest = nil
        stopMessageEffect()
        messageEffectFlight?.removeFromSuperview()
        messageEffectFlight = nil
    }

    private func stopMessageEffect() {
        guard messageEffectMedia != nil else { return }
        messageEffectMedia = nil
        document.planningRuntime.handle("playEffect", [""])
    }

    private func isCurrentMessageEffectPreview(_ request: MessageEffectPreviewRequest) -> Bool {
        let state = chatInteraction.presentation
        return request.matches(generation: messageEffectPreviewGeneration, badgeKey: messageEffect?.key, window: window, chatLocation: state.chatLocation)
            && state.interfaceState.messageEffect?.effect == selectedMessageEffect
    }

    private func updateMessageEffect(_ messageEffect: ChatInterfaceMessageEffect?, animated: Bool) {
        guard selectedMessageEffect != messageEffect?.effect else { return }
        cancelMessageEffectPreview()
        selectedMessageEffect = messageEffect?.effect
        self.messageEffect = nil
        document.onEffectMenu = nil
        guard let messageEffect else {
            document.planningRuntime.handle("selectEffect", ["", true, false, false, .bool(animated)])
            return
        }
        let interaction = chatInteraction
        let context = interaction.interactionContext
        let file = messageEffect.effect.effectSticker._parse()
        guard let registered = EmojiFrames.register(file: file, context: context) else {
            document.planningRuntime.handle("selectEffect", ["", true, false, false, .bool(animated)])
            return
        }
        let badgeKey = registered.source(.onceEnd)
        self.messageEffect = (badgeKey, registered.registration)
        document.onEffectMenu = { [weak self, weak interaction] key, accessibility in
            guard let self, self.messageEffect?.key == key, let interaction, self.chatInteraction === interaction else { return }
            var event = Platform.current.input.currentEvent
            if accessibility, let window = self.window {
                let frame = self.messageEffectBadgeFrame
                event = Platform.current.input.pointerEvent(.mouseDown, at: self.composerWindowPoint(NSPoint(x: frame.midX, y: frame.midY)), in: window)
            }
            guard let event else { return }
            _ = (interaction.sendMessageMenu(true) |> deliverOnMainQueue).startStandalone(next: { [weak self, weak interaction] menu in
                guard let self, self.messageEffect?.key == key, let interaction, self.chatInteraction === interaction, let menu else { return }
                let anchor = self.document.view
                guard anchor.window != nil else { return }
                ChatInputSendModel.presentSendMenu(menu, chatInteraction: interaction, event: event, anchor: anchor)
            })
        }
        let state = interaction.presentation
        let window = self.window
        document.planningRuntime.handle("selectEffect", [.string(badgeKey), .bool(state.effectiveInput.inputText.isEmpty),
            .bool(state.interfaceState.editState != nil), .bool(messageEffect.fromRect != nil && window != nil), .bool(animated), .string(messageEffect.effect.emoticon)])
        guard let fromRect = messageEffect.fromRect, let window else { return }
        let request = MessageEffectPreviewRequest(generation: messageEffectPreviewGeneration, badgeKey: badgeKey, window: window, chatLocation: state.chatLocation)
        let frame = messageEffectBadgeFrame
        let layer = SimpleLayer()
        layer.frame = CGRect(origin: .zero, size: frame.size)
        layer.contentsScale = backingScaleFactor
        messageEffectFlightRequest = EmojiFrames.firstFrame(key: registered.key, size: frame.size, scale: backingScaleFactor) { [weak layer] image in
            guard let image else { return }
            DispatchQueue.main.async { layer?.contents = image }
        }
        let toRect = view.rect(document.canvasRect(forComposer: frame), toHost: nil)
        messageEffectFlight = window.fly(layer, from: NSPoint(x: fromRect.midX, y: fromRect.midY), to: NSPoint(x: toRect.midX, y: toRect.midY), completion: { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                guard self?.isCurrentMessageEffectPreview(request) == true else { return }
                Platform.current.haptics.perform(.levelChange, performanceTime: .default)
                self?.document.planningRuntime.handle("effectLanded")
            }
        })
        DispatchQueue.main.async { [weak self, weak interaction] in
            guard let self, self.isCurrentMessageEffectPreview(request), let interaction,
                  interaction.presentation.interfaceState.messageEffect?.fromRect == fromRect else { return }
            interaction.update { $0.updatedInterfaceState { $0.withRemovedEffectRect() } }
        }

        let animationFile = messageEffect.effect.effectAnimation?._parse()
        guard let resource = animationFile?.resource ?? file.premiumEffect?.resource else { return }
        let mediaId = "chat.input.effect.\((animationFile ?? file).fileId.id)"
        let artwork = context.engine.resources.data(resource: EngineMediaResource(resource)) |> filter(\.isComplete) |> take(1) |> map { $0.read() } |> deliverOnMainQueue
        messageEffectArtworkDisposable.set(artwork.start(next: { [weak self] bytes in
            guard let self, let bytes, self.isCurrentMessageEffectPreview(request) else { return }
            self.stopMessageEffect()
            let media = LoomMediaData.register(bytes, id: mediaId)
            self.messageEffectMedia = mediaId
            self.document.planningRuntime.handle("playEffect", [.string(media)])
        }))
    }

    private func needUpdateReplyMarkup(with state: ChatPresentationInterfaceState, _ animated: Bool, previous: ChatPresentationInterfaceState? = nil, keyboardPlan: LoomRecord? = nil, wasShown: Bool = false) {
        guard let keyboardMessage = state.keyboardButtonsMessage, let attribute = keyboardMessage.replyMarkup else { return }
        let appearance = keyboardPlan ?? state.replyKeyboard(in: document)
        let oldRows = previous?.keyboardButtonsMessage?.replyMarkup?.rows
        let plan = ChatInputRootPlanner.shared.resolve("replyMarkup", [
            .bool(wasShown), appearance["shown"] ?? .bool(false), .bool(attribute.flags.contains(.persistent)),
            .bool(oldRows.map { $0 != attribute.rows } == true), .bool(animated), .bool(window != nil), .bool(replyMarkupLoom?.isAttached == true)
        ], document: document)
        guard plan["load"] == .bool(true) else { return }
        let reuse = plan["reuse"] == .bool(true)
        guard let keyboard = reuse ? replyMarkupLoom : ChatInputPartScreen.keyboard(context: chatInteraction.context) else { return }
        keyboard.updateKeyboard(messageId: keyboardMessage.id, stableVersion: keyboardMessage.stableVersion, rows: attribute.rows,
                                interactions: chatInteraction.processBotKeyboard(with: keyboardMessage),
                                theme: theme, width: replyMarkupWidth(for: frame.width), scale: window?.backingScaleFactor ?? System.backingScale)
        if !reuse {
            let fade = plan["fade"]?.asDouble ?? 0
            replyMarkupLoom?.detach(fade: fade)
            keyboard.attach(to: document, role: "keyboard", animated: fade > 0)
            replyMarkupLoom = keyboard
        }
        container.keyboardHeight = appearance.length("height")
        if reuse { document.view.dispatch("keyboardToTop", [.string(keyboard.prefix + "scroll")]) }
    }

    private func replyMarkupWidth(for width: CGFloat) -> CGFloat {
        CGFloat(ChatInputRootPlanner.shared.resolve("keyboardWidth", [loomD(width)], document: document)["width"]?.asDouble ?? 0)
    }

    private static func emptyBlock(_ state: ChatState) -> Bool { if case .block("") = state { true } else { false } }

    static func stateKind(_ state: ChatState) -> String {
        switch state {
        case .normal: return "normal"
        case .editing: return "editing"
        case .recording: return "recording"
        case .selecting: return "selecting"
        case .action: return "action"
        case .newsChannel: return "newsChannel"
        case .botStart: return "botStart"
        case .frozen: return "frozen"
        case .setup: return "setup"
        case .restricted: return "restricted"
        case .block: return "block"
        }
    }

    private func setupState(_ state: ChatState) -> ChatState {
        guard let panel = customSetupPanel, state == .normal || state == .editing else { return state }
        return .setup(panel)
    }

    public func setCustomSetupPanel(_ panel: ChatCustomSetupPanel?, animated: Bool) {
        guard customSetupPanel != panel else { return }
        let wasShown = customSetupPanel != nil
        customSetupPanel = panel
        if panel != nil, !wasShown, window?.focusTarget === textView.responder { window?.makeFirstResponder(nil) }
        needUpdateChatState(with: chatInteraction.presentation.state, animated)
    }

    private var canMorphGlass: Bool { window != nil && container.rootGlass.mergesGlass }

    private var morphPanel: Value {
        if let panel = recordingPanel { return ["role": "recording", "key": .string(panel.screen.key)] }
        if let screen = selectionPart { return ["role": "selection", "key": .string(screen.key), "st": screen.value] }
        guard stateProvider.content != nil, let screen = stateProvider.panel else { return .null }
        return ["role": "state", "key": .string(screen.key), "st": screen.value]
    }

    private func observeNewsFeedAccess() {
        guard !newsFeedAccessObserved else { return }
        newsFeedAccessObserved = true
        var isSubscribing = true
        newsFeedAccessDisposable.set(((AppActions.perform(.chatInterfaceNewsFeedEnabled, chatInteraction.context) ?? .single(false)) |> deliverOnMainQueue).start(next: { [weak self] isEnabled in
            guard let self else { return }
            let previous = chatInputNewsBar(self.chatState, newsFeedEnabled: self.newsFeedAccess == true, document: self.document)
            self.newsFeedAccess = isEnabled
            if !isSubscribing, chatInputNewsBar(self.chatState, newsFeedEnabled: isEnabled, document: self.document) != previous {
                self.needUpdateChatState(with: self.chatState, self.window != nil)
            }
        }))
        isSubscribing = false
    }

    private func newsFeatureState(_ state: ChatState) -> ChatState {
        guard case let .newsChannel(_, right, left) = state else { return state }
        observeNewsFeedAccess()
        guard let plan = chatInputNewsBar(state, newsFeedEnabled: newsFeedAccess == true, document: document),
              let title = plan["title"]?.asString else { return state }
        let accent = plan["accent"]?.isTruthy == true
        switch plan["action"]?.asString {
        case "mute", "unmute": return .action(title, { $0.toggleNotifications(nil) }, right: right, left: left, accent: accent)
        case "join": return .action(title, { $0.joinChannel() }, right: nil, left: nil, accent: accent)
        default: return state
        }
    }

    public func needUpdateChatState(with state: ChatState, _ animated: Bool) {
        let state = setupState(newsFeatureState(state))
        Platform.current.compositor.begin(animated: nil)

        let recording: ChatRecordingState?
        if case let .recording(recorder) = state { recording = recorder as? ChatRecordingState } else { recording = nil }
        let startsDictation = (recording as? ChatRecordingAudioState)?.startsDictation == true
        let facts: Value = [
            "kind": .string(Self.stateKind(state)), "emptyBlock": .bool(Self.emptyBlock(state)),
            "animated": .bool(animated), "glass": .bool(canMorphGlass), "transcribing": .bool(sendButton.isDictating),
            "starts": .bool(startsDictation), "wasRecording": .bool(recordingPanel != nil),
            "now": canMorphGlass ? container.rootGlass.visibleFrames : .null, "panel": morphPanel
        ]
        let plan = ChatInputRootPlanner.shared.resolve("transitionComposer", [facts], document: document, cache: false)
        let morph = plan["morph"] ?? .null
        let entered = plan["entered"] == .bool(true)
        if entered { container.rootGlass.start() }
        if animated { inputDidUpdateLayout(animated: animated) }
        if entered { container.updateLayout(motion: morph) }

        textView.scrollView.isHidden = plan["fieldHidden"] == .bool(true)

        var dictationRecordingPanel: ChatInputRecordingPanel?
        if let recorder = recording {
            if recordingPanel == nil {
                let panel = ChatInputRecordingPanel(chatInteraction: chatInteraction, recorder: recorder)
                dismissingRecordingPanel = nil
                panel.chatTheme = currentChatTheme
                recordingPanel = panel
                panel.screen.attach(to: document, role: "recording", animated: animated)
                panel.setWindow(window)
                dictationRecordingPanel = panel
            }
        } else if let panel = recordingPanel {
            recordingPanel = nil
            if animated {
                dismissingRecordingPanel = panel
                panel.animateOut(completion: { [weak self, weak panel] in
                    panel?.setWindow(nil)
                    guard let self, let panel, self.dismissingRecordingPanel === panel else { return }
                    self.dismissingRecordingPanel = nil
                    self.document.drive("recorder", [.null, .null])
                    self.document.scheduleSync()
                })
                panel.screen.detach(fade: ChatInputRecordingPanel.dismissFade)
            } else {
                panel.setWindow(nil)
                panel.screen.detach()
                document.drive("recorder", [.null, .null])
            }
        }

        if plan["selection"] == .bool(true) {
            if selectionPart == nil {
                let part = ChatInputPartScreen(kind: "selection", state: ["held": false], images: nil)
                selectionPart = part
                part.onEvent = { [weak self] name, args in
                    if name == "partTap", let id = args.last { self?.selectionTap(id) }
                }
                updateSelection(size: bounds.size)
                part.attach(to: document, role: "selection", animated: animated)
            }
        } else {
            selectionPart?.detach(fade: animated ? 0.2 : 0)
            selectionPart = nil
        }

        stateProvider.update(plan["panel"] == .bool(true) ? state : nil, animated: animated)
        stateProvider.updateLayout(size: bounds.size)

        if plan["recording"] == .bool(true) { inputDidUpdateLayout(animated: animated) }
        if ChatInputRootPlanner.shared.resolve("settleComposer", [morphPanel], document: document, cache: false)["morphs"] == .bool(true) {
            container.rootGlass.start()
            container.updateLayout(motion: morph)
        } else {
            document.place()
        }
        if plan["input"] == .bool(true), sendButton.isDictating {
            container.updateLayout(motion: .null)
        }

        document.textLock = plan["lock"] == .bool(true) ? textLock(chatInteraction.presentation) : nil

        Platform.current.compositor.commit()
        dictationRecordingPanel?.startDictation()
    }

    private func restoreComposerSelection(_ selection: Range<Int>) {
        guard sendButton.isDictating || chatInteraction.mode.customChatContents is ChatCustomComposer else { return }
        let range = NSRange(selection.clamped(to: 0 ..< textView.editorString.utf16.count))
        if textView.selectedRange != range { textView.select(range) }
    }

    private func updateInput(_ state: ChatPresentationInterfaceState, prevState: ChatPresentationInterfaceState, animated: Bool, updatesLoomActions: Bool = true) {
        let plan = ChatInputRootPlanner.shared.resolve("editorState", [
            .string(Self.stateKind(state.state)), .bool(Self.emptyBlock(state.state)), .bool(sendButton.isDictating), .bool(state.textRestriction != nil)
        ], document: document)
        if case let .bool(editable)? = plan["editable"] { textView.isEditable = editable }
        if case let .bool(hidden)? = plan["hidden"] { textView.scrollView.isHidden = hidden }
        let input = plan["lock"] == .bool(true) ? ChatTextInputState() : state.effectiveInput
        textView.interactions.inputIsEnabled = isEnabled()
        let prevAnimates = animatesInputLayout
        animatesInputLayout = animated && prevAnimates
        textView.set(input)
        if state.interfaceState.editState?.message.id != prevState.interfaceState.editState?.message.id || state.interfaceState.timestamp != prevState.interfaceState.timestamp { textView.view.removeAllUndoActions() }
        animatesInputLayout = prevAnimates
        restoreComposerSelection(input.selectionRange)
        let placeholder = textPlaceholder
        if textView.placeholder != placeholder { updatePlaceholder(to: placeholder) }
        if prevState.effectiveInput.inputText.isEmpty || (state.effectiveInput != prevState.effectiveInput && state.effectiveInput.inputText.count != prevState.effectiveInput.inputText.count) {
            textView.scrollToCursor()
        }
        if chatInteraction.interactionContext.peerId != chatInteraction.peerId, let peer = chatInteraction.presentation.peer, !peer.isChannel && !markNextTextChangeToFalseActivity, state.interfaceState.timestamp == prevState.interfaceState.timestamp {
            sendActivityDisposable.set((Signal<Bool, NoError>.single(!state.effectiveInput.inputText.isEmpty) |> then(Signal<Bool, NoError>.single(false) |> delay(4.0, queue: Queue.mainQueue()))).start(next: { [weak self] isPresent in
                if let chatInteraction = self?.chatInteraction, let peer = chatInteraction.presentation.peer, !peer.isChannel && chatInteraction.presentation.state != .editing, chatInteraction.peerIsAccountPeer {
                    chatInteraction.interactionContext.account.updateLocalInputActivity(peerId: .init(peerId: peer.id, category: chatInteraction.mode.activityCategory(chatInteraction.chatLocation.threadId)), activity: .typingText, isPresent: isPresent)
                }
            }))
        }
        markNextTextChangeToFalseActivity = false
        if updatesLoomActions {
            container.actions.applyPresentation(state, oldValue: prevState, animated: animated, toggle: state.replyKeyboard(in: document)["toggle"] == .bool(true))
        }
    }

    public func updateAdditions(_ state: ChatPresentationInterfaceState, _ animated: Bool = true) {
        accessory.update(with: state, context: chatInteraction.interactionContext, animated: animated)
        accessoryDisposable.set(accessory.nodeReady.get().start(next: { [weak self] animated in self?.updateAccesory(animated: animated) }))
        updatePlaceholder()
    }

    private func updatePlaceholder(to placeholder: String) {
        textView.placeholder = placeholder
        textView.setEditorAccessibilityLabel(placeholder)
    }

    public func updatePlaceholder() { updatePlaceholder(to: textPlaceholder) }

    private func updateAccesory(animated: Bool) {
        let plan = ChatInputRootPlanner.shared.resolve("measureAccessory", [], document: document, cache: false)
        accessory.measureSize(CGFloat(plan["width"]?.asDouble ?? 0))
        inputDidUpdateLayout(animated: animated)
        if plan["scroll"] == .bool(true) { textView.scrollToCursor() }
    }

    public func updateAttachments(_ inputState: ChatPresentationInterfaceState, _ animated: Bool = true) {
        let plan = ChatInputRootPlanner.shared.resolve("attachments", [
            .bool(inputState.botMenu?.isEmpty == false), .bool(inputState.sendAsPeers?.isEmpty == false),
            .bool(inputState.state == .normal), .bool(animated), .bool(window != nil)
        ], document: document, cache: false)
        let change = plan["change"] == .bool(true)
        if plan["show"] == .bool(true), let peers = inputState.sendAsPeers, let sendAs = container.prepareSendAs() {
            if change { sendAs.setVisible(true, animated: plan["animate"] == .bool(true)) }
            sendAs.update(peers, currentPeerId: inputState.currentSendAsPeerId ?? chatInteraction.interactionContext.peerId,
                          chatInteraction: chatInteraction, animated: animated, photoSize: CGFloat(plan["photo"]?.asDouble ?? 0))
        } else if change {
            container.sendAs?.setVisible(false, animated: animated)
        }
        if change || plan["updated"] == .bool(true) {
            document.batch { applyLayout(size: frame.size, motion: plan["motion"] ?? .null) }
        }
    }

    private func updateSelection(size: NSSize, motion: Value = .null) {
        guard let part = selectionPart, size.width > 0, size.height > 0 else { return }
        let state = chatInteraction.presentation
        guard let selection = state.selectionState else { return }
        let raw: Value = [
            "count": .int(selection.selectedIds.count),
            "canDelete": .bool(state.canInvokeBasicActions.delete),
            "canForward": .bool(state.canInvokeBasicActions.forward),
            "peerKind": .string(state.selectionPeerKind)
        ]
        let delete = themeImage(.iconMessageActionPanelDelete).size
        let forward = themeImage(.iconMessageActionPanelForward).size
        let plan = ChatInputRootPlanner.shared.resolve("selectionLayout", [
            raw, loomD(size.width), loomD(size.height), .double(12),
            [loomD(delete.width), loomD(delete.height)], [loomD(forward.width), loomD(forward.height)],
            motion
        ], document: document, theme: document.view.theme, cache: false)
        if let panel = plan["panel"] {
            inCATransaction(animated: motion != .null) { part.handle("update", [panel, raw]) }
        }
    }

    private func selectionTap(_ id: Value) {
        guard let part = selectionPart, let raw = part.value(of: "raw") else { return }
        let action = ChatInputRootPlanner.shared.resolve("selectionTap", [
            id, raw, .bool(chatInteraction.presentation.canInvokeBasicActions.forward)
        ], document: document, cache: false)
        switch action["kind"]?.asString {
        case "delete":
            chatInteraction.deleteSelectedMessages(morphRegion: { [weak part] in
                guard let region = part?.elementRegion("delete", skipHidden: true) else { return nil }
                return ModalMorphRegion(view: region.view, rect: region.rect, onHold: { [weak part] held in
                    inCATransaction { part?.handle("hold", [.bool(held)]) }
                })
            })
        case "forward": chatInteraction.forwardSelectedMessages()
        case "cancel": chatInteraction.update { $0.withoutSelectionState() }
        case "restriction": if let text = action["text"]?.asString { chatInteraction.showRestrictionToast(text) }
        default: break
        }
    }

    private func applyLayout(size: NSSize, motion: Value) {
        if let keyboard = replyMarkupLoom, keyboard.isAttached {
            keyboard.resizeKeyboard(width: replyMarkupWidth(for: size.width), motion: motion)
        }
        stateProvider.updateLayout(size: size)
        updateSelection(size: size, motion: motion)
        container.setSize(size)
        container.bottomHeight = bottomHeight
        container.updateLayout(motion: motion)
    }

    public func updateFloatingColumnAnchor(_ anchor: NSPoint?, motion: Value) {
        recordingPanel?.updateColumnAnchor(anchor, motion: motion)
    }

    private func sendInlineRichDraft() {
        if let blocks = container.richDraftPreview?.currentOutgoing(), !richTextOutgoingHasContent(blocks) {
            _ = LoomToast.present(ToastRequest(text: L.chatInput.emptyMessageError, theme: currentChatTheme ?? theme), for: chatInteraction.interactionContext.window)

            return
        }
        chatInteraction.sendMessage(false, nil, chatInteraction.presentation.messageEffect)
    }

    public func inputDidUpdateLayout(animated: Bool) { delegate?.inputChanged(height: height(for: frame.width), animated: animated) }

    static func sendFacts(
        from value: ChatPresentationInterfaceState,
        hasRichDraft: Bool = false,
        canStopIncomingStreamingMessage: Bool = false
    ) -> Value {
        let input = value.inputForSending
        let hasStagedFiles = value.chatMode.customChatContents?.hasStagedFiles == true
        var request: Value = .null
        if case let .contextRequestResult(peer, data)? = value.inputQueryResult {
            request = ["name": peer.addressName.map(Value.string) ?? .null, "text": .string(input.inputText), "data": .bool(data != nil)]
        }
        return [
            "request": request, "restricted": .bool(value.textRestriction != nil), "draft": .bool(hasRichDraft || hasStagedFiles),
            "article": .bool(hasRichDraft && !hasStagedFiles && value.canSendRichDraft),
            "suggestsEdit": .bool(value.interfaceState.suggestsEdit),
            "timeout": value.slowMode?.timeout.map { .int(Int($0)) } ?? .null, "boostRestricted": .bool(value.restrictedByBoosts),
            "boosts": .int(Int(value.boostNeed)), "edit": .bool(value.interfaceState.editState != nil), "editing": .bool(value.state == .editing),
            "text": .bool(!input.inputText.isEmpty), "textCount": .int(value.paidTextMessageCount),
            "forwards": .bool(!value.interfaceState.forwardIdsForSending.isEmpty), "forwardCount": .int(value.interfaceState.forwardIdsForSending.count),
            "link": .bool(value.chatMode.customChatLink != nil), "canStop": .bool(canStopIncomingStreamingMessage),
            "custom": .bool(value.chatMode.customChatContents is ChatCustomComposer), "stars": value.sendPaidMessageStars.map { .int(Int($0.value)) } ?? .null
        ]
    }

    deinit {
        messageEffectArtworkDisposable.dispose()
        cancelMessageEffectPreview()
        sendActivityDisposable.dispose()
        pluginAccessory?.close()
        if hasPendingInlineRichDraftStore { storeInlineRichDraft(threadId: chatInteraction.chatLocation.threadId) }
        [inlineRichDraftStoreDisposable, accessoryDisposable].forEach { $0.dispose() }
        pasteCoordinator?.dispose()
        [richDraftDisposable, incomingTypingDraftDisposable, newsFeedAccessDisposable].forEach { $0.dispose() }
        removeRichDraftKeyHandlers()
        presentationDisposable.dispose()
    }

    public func isEnabled() -> Bool {
        let presentation = chatInteraction.presentation
        let custom = chatInteraction.mode.customChatContents
        return ChatInputRootPlanner.shared.resolve("inputAccess", [
            .string(Self.stateKind(chatState)), .bool(presentation.interfaceState.editState.map { $0.loadingState != .none } ?? false),
            .bool(sendButton.isDictating), .bool(presentation.textRestriction != nil), .bool(custom?.kind == .welcomeMessages),
            custom?.messageLimit.map(Value.int) ?? .null, presentation.historyCount.map(Value.int) ?? .null
        ], document: document)["enabled"]?.isTruthy == true
    }

    public func processPaste(_ pasteboard: PlatformPasteboard) -> Bool {
        let analyticsContext = chatInteraction.captureAnalyticsContext()
        let interaction = chatInteraction
        defer { DispatchQueue.main.async { [weak self] in self?.textView.scrollToCursor() } }
        guard let window, chatState == .normal || chatState == .editing else { return chatState != .normal }

        if #available(macOS 12, *), interaction.interactionContext.appConfiguration.isRichTextEditorEnabled, !interaction.assistantLayout {
            if let refData = pasteboard.data(forType: PlatformPasteboardType("TelegramRichTextMessageRefPboardType")), let ref = String(data: refData, encoding: .utf8) {
                let parts = ref.split(separator: ":").compactMap { Int64($0) }
                if parts.count == 3 {
                    ChatInputPanelHooks.showRichTextEditor(interaction, .refetching(EngineMessage.Id(peerId: EnginePeer.Id(parts[0]), namespace: Int32(clamping: parts[1]), id: Int32(clamping: parts[2]))), nil)
                    return true
                }
            }
            for type in [PlatformPasteboardType("TelegramRichTextMessagePboardType"), .richTextEditorFragment] {
                guard let data = pasteboard.data(forType: type), let document = try? JSONDecoder().decode(Document.self, from: data),
                      type != .richTextEditorFragment || !document.blocks.isEmpty else { continue }
                ChatInputPanelHooks.showRichTextEditor(interaction, .seeding(document), nil)
                return true
            }
        }
        guard InputPasteboardParser.proccess(pasteboard: pasteboard, chatInteraction: interaction, window: window) else { return true }
        if let string = pasteboard.string(forType: .string) {
            interaction.update { current in
                if let disabled = current.interfaceState.effectiveComposeDisableUrlPreview, disabled.lowercased() == string.lowercased() {
                    return current.updatedInterfaceState { $0.withUpdatedEffectiveComposeDisableUrlPreview(nil) }
                }
                return current
            }
            if let contents = interaction.mode.customChatContents, interaction.presentation.interfaceState.editState == nil, let token = contents.pasteToken(for: string) {
                textView.typeText(token)
                return true
            }
        }
        if document.textLock != nil {
            document.pasteIntoDisallow()
            textFieldContainer.shake(beep: true)
            return true
        }
        if let data = pasteboard.data(forType: PlatformPasteboardType("TelegramTextPboardType")), let decoded = try? EngineAdaptedPostboxDecoder().decode(ChatTextInputState.self, from: data) {
            interaction.appendText(decoded.unique(isPremium: interaction.interactionContext.isPremium).textInputState())
            return true
        }
        if let imported = InputPasteboardParser.richText(pasteboard) {
            if pasteCoordinator == nil { pasteCoordinator = ChatDocumentPasteCoordinator() }
            pasteCoordinator?.paste(imported, into: interaction, analyticsContext: analyticsContext)
            return true
        }
        return false
    }
}

extension ChatInteraction {
    public func setDraft(_ content: ComposedRichMessage, fencesCode: Bool = false, analyticsContext origin: AnalyticsContext) {
        if case let .rich(page) = content { return setRichTextDraft(page, analyticsContext: origin) }
        setRichTextDraft(nil)
        guard case let .plain(text, entities) = content, !text.isEmpty else { return }
        let written = Updated_ChatTextInputState(string: text, attributes: chatTextAttributes(from: TextEntitiesMessageAttribute(entities: entities)))
        let input = fencesCode ? written.fencingPreBlocks : written
        let restored = origin.isExcluded || origin.scope?.isValid != true ? input.excludingAnalytics : input
        update { $0.updatedInterfaceState { $0.withUpdatedInputState(restored.textInputState()) } }
    }
}
