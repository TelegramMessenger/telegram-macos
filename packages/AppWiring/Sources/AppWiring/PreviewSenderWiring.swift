import AppAnalytics
import ChatCompactRows
import ChatCore
import ChatHistoryModel
import ChatInputPanel
import ChatInputText
import ChatMessageContent
import ChatUI
import EntertainmentUI
import Foundation
import InputDataUI
import InputTextView
import LoomSignalBridge
import LoomUI
import LottiePlayer
import PlatformServices
import Postbox
import PreviewSenderUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramHelpers
import TelegramTheme
import TelegramUtils

extension ChatAgentGlow: @retroactive PreviewSenderAgentGlowHost {
    public func show() {}
}

extension ChatDocumentPasteCoordinator: @retroactive PreviewSenderDocumentPasteCoordinator {
    public func paste(_ signal: Signal<RichTextPaste, NoError>, chatSession: any PreviewSenderChatSession, completion: @escaping (RichTextPaste, (Updated_ChatTextInputState) -> Void) -> Void) {
        guard let interaction = chatSession.contextUnderlyingObject as? ChatInteraction else { return }
        paste(signal, interaction: interaction, completion: completion)
    }
}

extension ChatLoomAttachmentPreview: @retroactive PreviewSenderMediaContentViewHost {
    public func update(with media: Media, size: CGSize, parameters: ChatMediaLayoutParameters?) {
        update(media: media, size: size, parameters: parameters)
    }
}

extension GroupedLayout: @retroactive PreviewSenderGroupedLayoutHost {
    public func measure(_ size: CGSize, preview: Bool) {
        measure(size, spacing: 4, preview: preview)
    }
}

private final class PreviewSenderChatSessionAdapter: PreviewSenderChatSession {
    let chatInteraction: ChatInteraction
    let contextChatInteraction: ChatInteraction
    let inputContextHelper: InputContextHelper
    private let contextQuery = ChatContextQuerySubscription()
    private var lastQueryResult: ChatPresentationInputQueryResult?

    init(_ chatInteraction: ChatInteraction) {
        self.chatInteraction = chatInteraction
        let contextInteraction = ChatInteraction(chatLocation: chatInteraction.chatLocation, context: chatInteraction.interactionContext)
        self.contextChatInteraction = contextInteraction
        self.inputContextHelper = InputContextHelper(chatInteraction: contextInteraction)
    }

    var context: any AccountContextProtocol { chatInteraction.interactionContext }
    var contextUnderlyingObject: AnyObject { contextChatInteraction }
    var peer: Peer? { chatInteraction.peer }
    var peerId: PeerId { chatInteraction.peerId }
    var isSecretChat: Bool { chatInteraction.presentation.peer?.isSecretChat == true }
    var isThreadMode: Bool { chatInteraction.mode.isThreadMode }
    var isHistoryOrThreadMode: Bool {
        switch chatInteraction.mode {
        case .history, .thread: return true
        default: return false
        }
    }
    var hasCustomChatContents: Bool { chatInteraction.mode.customChatContents != nil }
    var sendMode: PreviewSenderSendMode {
        switch chatInteraction.mode {
        case .scheduled: return .scheduled
        case .history, .thread, .customChatContents: return .normal
        case .pinned, .customLink, .preview: return .disabled
        }
    }
    var cachedData: CachedPeerData? { chatInteraction.presentation.cachedData }
    var threadInfo: MessageHistoryThreadData? { chatInteraction.presentation.threadInfo }
    var slowMode: SlowMode? { chatInteraction.presentation.slowMode }
    var sendPaidMessageStars: StarsAmount? { chatInteraction.presentation.sendPaidMessageStars }
    var starsState: StarsContext.State? { chatInteraction.presentation.starsState }
    var alwaysPaidMessage: Bool { chatInteraction.presentation.alwaysPaidMessage }
    var totalBoostNeed: Int32? { chatInteraction.presentation.totalBoostNeed }
    var canScheduleWhenOnline: Bool { chatInteraction.presentation.canScheduleWhenOnline }
    var isNormalState: Bool { chatInteraction.presentation.state == .normal }
    var inputState: ChatTextInputState { chatInteraction.presentation.interfaceState.inputState }
    var effectiveInput: ChatTextInputState { chatInteraction.presentation.effectiveInput }
    var chatMessageEffect: ChatInterfaceMessageEffect? { chatInteraction.presentation.interfaceState.messageEffect }
    var contextMessageEffect: ChatInterfaceMessageEffect? { contextChatInteraction.presentation.interfaceState.messageEffect }
    var contextMessageEffectValue: AvailableMessageEffects.MessageEffect? { contextChatInteraction.presentation.messageEffect }
    var hasContextQueryResult: Bool { lastQueryResult != nil }

    func setInheritedAnalyticsContext(_ analyticsContext: AnalyticsContext) {
        contextChatInteraction.inheritedAnalyticsContext = analyticsContext
    }

    func captureAnalyticsContext(inherited: AnalyticsContext?) -> AnalyticsContext {
        chatInteraction.captureAnalyticsContext(inherited: inherited ?? chatInteraction.captureAnalyticsContext())
    }

    func captureDeferredSendAction() -> ChatDeferredSendAction { chatInteraction.captureDeferredSendAction() }

    func clearChatInputAndEffect() {
        chatInteraction.setSendWindowText { [weak contextChatInteraction] in contextChatInteraction?.presentation.effectiveInput }
        chatInteraction.update {
            $0.updatedInterfaceState { $0.withUpdatedInputState(ChatTextInputState()).withUpdatedMessageEffect(nil) }
        }
    }

    func restoreChatInputAndEffect(_ input: ChatTextInputState?) {
        let effect = contextChatInteraction.presentation.interfaceState.messageEffect
        chatInteraction.update {
            $0.updatedInterfaceState { (input.map($0.withUpdatedInputState) ?? $0).withUpdatedMessageEffect(effect) }
        }
        chatInteraction.setSendWindowText { nil }
    }

    func setChatEffectiveInput(_ input: ChatTextInputState) {
        chatInteraction.update { $0.withUpdatedEffectiveInputState(input) }
    }

    func setAlwaysPaidMessage(_ value: Bool) {
        chatInteraction.update { $0.withUpdatedAlwaysPaidMessage(value) }
    }

    func setContextMessageEffect(_ effect: ChatInterfaceMessageEffect?) {
        contextChatInteraction.update {
            $0.updatedInterfaceState {
                $0.withUpdatedMessageEffect(effect)
            }
        }
    }

    func removeContextMessageEffectRect() {
        contextChatInteraction.update {
            $0.updatedInterfaceState {
                $0.withRemovedEffectRect()
            }
        }
    }

    func setContextEffectiveInput(_ input: ChatTextInputState) {
        contextChatInteraction.update { $0.withUpdatedEffectiveInputState(input) }
    }

    func appendContextText(_ text: Updated_ChatTextInputState) {
        _ = contextChatInteraction.appendText(text)
    }

    func replaceContextMention(peer: Peer, in textInputState: ChatTextInputState) {
        let state = contextChatInteraction.presentation.state
        let updated = state == .normal || state == .editing ? textInputState.replacingMention(with: peer) : nil
        setContextEffectiveInput(updated ?? textInputState)
    }

    func setContextMovePeerToInput(_ handler: @escaping (Peer) -> Void) {
        contextChatInteraction.movePeerToInput = handler
    }

    func observeContextUpdates(_ handler: @escaping (ChatTextInputState, ChatTextInputState, Bool, Bool) -> Void) -> Disposable {
        var previousContext = contextChatInteraction.presentation
        let updates: Signal<ChatPresentationUpdate, NoError> = contextChatInteraction.presentationUpdates
        let contextUpdates = updates |> distinctUntilChanged(isEqual: {
            $0.value.effectiveInput == $1.value.effectiveInput && $0.value.interfaceState.messageEffect == $1.value.interfaceState.messageEffect
        }) |> deliverOnMainQueue
        return contextUpdates.start(next: { update in
            let previous = previousContext
            previousContext = update.value
            handler(update.value.effectiveInput, previous.effectiveInput, update.value.interfaceState.messageEffect != previous.interfaceState.messageEffect, update.animated)
        })
    }

    func observeChatRestrictions(_ handler: @escaping (Bool, Bool, Bool) -> Void) -> Disposable {
        var previousChat = chatInteraction.presentation
        let updates: Signal<ChatPresentationUpdate, NoError> = chatInteraction.presentationUpdates
        let chatUpdates = updates |> distinctUntilChanged(isEqual: {
            $0.value.slowMode == $1.value.slowMode && $0.value.sendPaidMessageStars == $1.value.sendPaidMessageStars
                && $0.value.effectiveInput == $1.value.effectiveInput
        }) |> deliverOnMainQueue
        return chatUpdates.start(next: { update in
            let previous = previousChat
            previousChat = update.value
            handler(update.value.slowMode != previous.slowMode, update.value.sendPaidMessageStars != previous.sendPaidMessageStars, update.value.effectiveInput != previous.effectiveInput)
        })
    }

    private func applyQueryResult(_ result: ChatPresentationInputQueryResult?, animated: Bool, hosts: @escaping () -> (PlatformHost, PlatformHost)?) {
        guard result != lastQueryResult else { return }
        lastQueryResult = result
        guard let (view, anchor) = hosts() else { return }
        inputContextHelper.context(with: result, for: view, relativeView: anchor, animated: animated)
    }

    func updateContextQuery(state: ChatTextInputState, hosts: @escaping () -> (PlatformHost, PlatformHost)?) {
        guard let peer = chatInteraction.peer, let (range, types, _) = textInputStateContextQueryRangeAndType(state, includeContext: false),
              types.contains(.emoji) || types.contains(.emojiFast) || (types.contains(.mention) && (peer.isGroup || peer.isSupergroup)) else {
            disposeContextQuery()
            applyQueryResult(nil, animated: true, hosts: hosts)
            return
        }
        let text = String(state.inputText[range])
        let input: ChatPresentationInputQuery = types.contains(.emoji) || types.contains(.emojiFast)
            ? .emoji(text, firstWord: !types.contains(.emoji)) : .mention(query: text, includeRecent: false)
        let query = chatContextQueryForSearchMention(chatLocations: [chatInteraction.chatLocation], input, currentQuery: contextQuery.current, context: context, filter: .filterSelf(includeNameless: true, includeInlineBots: false))
        contextQuery.subscribe(query) { [weak self] transform in
            guard let self else { return }
            self.applyQueryResult(transform(self.lastQueryResult), animated: true, hosts: hosts)
        }
    }

    func disposeContextQuery() {
        contextQuery.cancel()
    }

    func launchMediaSendFlight(view: LoomView, rect: CGRect) {
        if let source = ChatMediaSendFlightSource(view: view, rect: rect, sourceLayer: view.layer, isOwnLayer: true, capture: view.snapshotPicture(in: rect)) {
            chatInteraction.mediaSendFlight?.launch(source)
        }
    }

    func sendAppFile(_ file: TelegramMediaFile, silent: Bool, caption: ChatTextInputState?, atDate: ChatInteraction.Schedule?) {
        chatInteraction.setSendWindowText { nil }
        chatInteraction.sendAppFile(file, silent, nil, false, nil, caption, atDate)
    }

    func sendMessageObserved(silent: Bool, atDate: ChatInteraction.Schedule?, effect: AvailableMessageEffects.MessageEffect?, submission: AnalyticsMediaSubmission?, part: Int) {
        chatInteraction.setSendWindowText { nil }
        chatInteraction.sendMessageObserved(silent, atDate, effect, submission: submission, part: part)
    }

    func sendMediasObserved(_ medias: [Media], input: ChatTextInputState, isCollage: Bool, additionalMessage: ChatTextInputState?, silent: Bool, atDate: ChatInteraction.Schedule?, isSpoiler: Bool, spoilerIndices: Set<Int>, effect: AvailableMessageEffects.MessageEffect?, leadingText: Bool, submission: AnalyticsMediaSubmission?, part: Int) {
        chatInteraction.sendMediasObserved(medias, input, isCollage, additionalMessage, silent, atDate, isSpoiler, effect, leadingText, submission: submission, part: part, spoilerIndices: spoilerIndices)
    }

    func isPaidMessagePriceCurrent(_ price: StarsAmount) -> Bool {
        chatPaidMessagePriceIsCurrent(chatInteraction, price)
    }

    func boostToUnrestrict(totalBoostNeed: Int32) {
        chatInteraction.boostToUnrestrict(.unblockText(totalBoostNeed))
    }
}

func previewSenderChatHooks() -> PreviewSenderChatHooks {
    var hooks = PreviewSenderChatHooks()
    hooks.makeChatSession = { interaction in
        guard let interaction = interaction as? ChatInteraction else { return nil }
        return PreviewSenderChatSessionAdapter(interaction)
    }
    hooks.makeMediaContentView = { ChatLoomAttachmentPreview.forSender(context: $1, kind: ChatLoomMediaView.kind(for: $0)) }
    hooks.mediaContentIdentifier = { ChatLoomMediaView.kind(for: $0).rawValue }
    hooks.mediaContentSize = { ChatLayoutUtils.contentSize(for: $0, with: $1) }
    hooks.makeGroupedLayout = { GroupedLayout($0) }
    hooks.makeMessageEffectsPanel = { context, peerId, reactions, selectedItems, current, resolvedTheme, aboveText, openPremium, updateEffect in
        let width = ContextAddReactionsListView.width(for: reactions.count, maxCount: 7, allowToAll: true)
        let w_width = width + 20
        let aboveText = ContextAddReactionsListView.premiumHint(aboveText, width: w_width, presentation: resolvedTheme, openPremium: openPremium)

        let rect = CGRect(x: 0, y: 0, width: w_width, height: 40 + 20 + aboveText.frame.height + 4)
        let panel = Hosts.current.popupPanel(rect, holding: nil)

        let reveal: (StickerFrameSource) -> Void = { view in
            ReactionsWindowController(context, peerId: peerId, selectedItems: selectedItems.map { .init(source: $0.source, style: $0.type) }, react: { sticker, fromRect in
                updateEffect(sticker.file.fileId.id, fromRect)
            }, moveTop: true, mode: .messageEffects).show(view)
        }

        let available: [ContextReaction] = Array(reactions.map { value in
            .custom(value: .custom(value.effectSticker.fileId.id), fileId: value.effectSticker.fileId.id, value.effectSticker._parse(), isSelected: current?.effect.effectSticker.fileId.id == value.effectSticker.fileId.id)
        }.prefix(7))

        let reactionsView = ContextAddReactionsListView.make(frame: rect, context: context, list: available, add: { value, _, fromRect in
            if case let .custom(fileId) = value {
                updateEffect(fileId, fromRect)
            }
        }, revealReactions: reveal, aboveText: aboveText)
        panel.contentHost?.attachSlot(reactionsView, below: nil)
        reactionsView.autoresizingMask = [.width, .height]
        return panel
    }
    hooks.makeDocumentPasteCoordinator = { ChatDocumentPasteCoordinator() }
    hooks.canProcessPasteboard = InputPasteboardParser.canProccessPasteboard(_:context:)
    hooks.pasteboardRichText = InputPasteboardParser.richText
    hooks.pasteboardUrls = InputPasteboardParser.getPasteboardUrls(_:context:)
    hooks.transformAgentCaption = { account, peerId, state in
        guard let marked = ChatAgentMarkup.encode(state),
              let hook = ChatAgentHooks.shared.transformInAccount,
              let signal = hook(account, peerId, .caption, marked) else {
            return nil
        }
        return (marked, signal)
    }
    hooks.decodeAgentCaption = ChatAgentMarkup.decode(_:original:)
    hooks.makeAgentGlow = { host, rect, cornerRadius in
        InputDataUIHooks.shared.loomEnvironment(theme).flatMap { ChatAgentGlow(host: host, rect: rect, cornerRadius: cornerRadius, environment: $0) }
    }
    hooks.archiveResourceReady = { resource in
        archiver.archive(.resource(resource), startIfNeeded: true) |> map { status in
            switch status {
            case .waiting, .none:
                return .waiting
            case let .fail(error):
                return error == .sizeLimit ? .tooLarge : .failed
            case .progress:
                return .packing
            case .done:
                return .ready
            }
        }
    }
    hooks.removeArchiveResource = { archiver.remove(.resource($0)) }
    return hooks
}

func installPreviewSenderAppActions() {
    AppActions.register(.previewSenderMakeEmojies) { context, presentation in
        let panel = EmojiesPanel()
        guard let emojis = LoomScreens.controller("entertainment.emojies", context: context, native: ["panel": panel, "presentation": presentation as Any]) as? LoomScreenController else { return nil }
        return PreviewSenderEmojies(controller: emojis, update: { peerId, sendEmoji, sendAnimatedEmoji, chatInteraction in
            let interactions = EntertainmentInteractions(.emoji, peerId: peerId)
            interactions.sendEmoji = sendEmoji
            interactions.sendAnimatedEmoji = sendAnimatedEmoji
            panel.update(with: interactions, chatInteraction: chatInteraction as! ChatInteraction)
        })
    }
}
