import AppAnalytics
import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import PeerMediaUI
import AudioPlayerCore
import AudioPlayerUI
import ChatHistoryModel
import ChatModeTypes
import ChatUI
import FilePanels
import GalleryUI
import InputView
import LoomCore
import LoomTelegram
import LoomUI
import TelegramContext
import TelegramTheme

extension ChatMediaLayoutParameters: @retroactive GalleryContentInteractions {
}

private func mapPeerMediaPresentation(_ presentation: ChatPresentationInterfaceState) -> PeerMediaChatPresentation {
    PeerMediaChatPresentation(
        peer: presentation.peer,
        cachedData: presentation.cachedData,
        isSelecting: presentation.isSelecting,
        selectionState: presentation.selectionState.map { PeerMediaChatSelectionState(selectedIds: $0.selectedIds) }
    )
}

private final class PeerMediaChatInteractionAdapter: PeerMediaChatInteraction {
    private let chatInteraction: ChatInteraction

    init(_ chatInteraction: ChatInteraction) {
        self.chatInteraction = chatInteraction
    }

    var permissionMode: ChatMode { chatInteraction.permissionMode }
    var permissionCachedData: CachedPeerData? { chatInteraction.permissionCachedData }
    var permissionContext: any AccountContextProtocol { chatInteraction.permissionContext }
    var peerId: PeerId { chatInteraction.peerId }
    var chatLocation: ChatLocation { chatInteraction.chatLocation }
    var presentation: PeerMediaChatPresentation { mapPeerMediaPresentation(chatInteraction.presentation) }
    var presentationUpdates: Signal<PeerMediaChatPresentation, NoError> {
        chatInteraction.presentationUpdates |> map { mapPeerMediaPresentation($0.value) }
    }
    var selectionUpdates: Signal<PeerMediaChatSelectionState?, NoError> {
        chatInteraction.selectionUpdates |> map { $0.value.map { PeerMediaChatSelectionState(selectedIds: $0.selectedIds) } }
    }

    func toggleSelectedMessage(_ id: MessageId) {
        chatInteraction.update { $0.withToggledSelectedMessage(id) }
    }

    func setSelectedMessage(_ id: MessageId, selected: Bool) {
        chatInteraction.update { selected ? $0.withUpdatedSelectedMessage(id) : $0.withRemovedSelectedMessage(id) }
    }

    func forwardMessages(_ messages: [Message]) {
        chatInteraction.forwardMessages(messages)
    }

    func deleteMessages(_ messageIds: [MessageId]) {
        chatInteraction.deleteMessages(messageIds, nil)
    }

    func focusMessageId(_ messageId: MessageId, state: TableScrollState) {
        chatInteraction.focusMessageId(nil, .init(messageId: messageId, string: nil), state)
    }

    func inlineAudioPlayer(_ controller: APController) {
        chatInteraction.inlineAudioPlayer(controller)
    }

    func openInfo(_ peerId: PeerId, _ toChat: Bool, _ postId: MessageId?, _ action: ChatInitialAction?) {
        chatInteraction.openInfo(peerId, toChat, postId, action)
    }

    func applyProxy(_ settings: ProxyServerSettings) {
        chatInteraction.applyProxy(settings)
    }

    func showPreviewSender(_ urls: [URL], _ asMedia: Bool, _ attributedString: NSAttributedString?) {
        chatInteraction.showPreviewSender(urls, asMedia, attributedString)
    }

    func sendMedias(_ medias: [Media]) {
        chatInteraction.sendMedias(medias, ChatTextInputState(), false, nil, false, nil, false, nil, false)
    }
}

private final class PeerMediaChatRowsHostAdapter: PeerMediaChatRowsHost {
    private let context: any AccountContextProtocol
    private let interaction: ChatInteraction
    private let rows: LoomChatRows
    private var selectText: ChatSelectText?
    private var reactionEffects: EmojiScreenEffect?
    private var reactionScroll: AnyObject?

    init(context: any AccountContextProtocol, chatLocation: ChatLocation, mode: ChatMode, isPeerSavedMessages: Bool, drawn: Bool, origin: AnalyticsContext) {
        self.context = context
        let interaction = ChatInteraction(chatLocation: chatLocation, context: context, mode: mode, isPeerSavedMessages: isPeerSavedMessages)
        interaction.inheritedAnalyticsContext = origin
        let openInfo: (PeerId, Bool, MessageId?, ChatInitialAction?, AnalyticsContext) -> Void = { peerId, toChat, postId, action, analyticsContext in
            let navigation = context.bindings.rootNavigation()
            if toChat {
                ChatUIHooks.shared.navigateToChatObserved(navigation, context, .peer(peerId), .init(messageId: postId), action, false, analyticsContext: analyticsContext)
            } else {
                ChatUIHooks.shared.pushPeerInfoObserved(navigation, context, peerId, nil, nil, nil, nil, analyticsContext: analyticsContext)
            }
        }
        interaction.openInfoWithAnalytics = openInfo
        interaction.openInfo = { id, toChat, postId, action in
            openInfo(id, toChat, postId, action, Analytics.shared.unresolvedContext())
        }
        interaction.focusMessageId = { _, target, _ in
            let targetOrigin = origin.restricting(peerId: target.messageId.peerId)
            let presentation = targetOrigin.beginPresentation()
            defer { presentation.end() }
            let controller = ChatAdditionController(context: context as! AccountContext, chatLocation: .peer(target.messageId.peerId), focusTarget: target)
            controller.inheritAnalyticsContext(targetOrigin)
            context.bindings.rootNavigation().push(controller)
        }
        self.interaction = interaction
        self.rows = LoomChatRows(interaction: interaction, drawn: drawn)
    }

    var view: LoomView? {
        get { rows.view }
        set { rows.view = newValue }
    }

    var referencePresentation: TelegramPresentationTheme? {
        get { rows.referencePresentation }
        set { rows.referencePresentation = newValue }
    }

    var media: LoomNativeControlFactory { rows.media }
    var measure: LoomNativeControlMeasure { rows.measure }
    var drawnLibraries: LoomLibraries? { rows.drawnLibraries }
    var hostTextRegistry: LoomHostText? { rows.hostTextRegistry }

    func attach(
        window: Window,
        vote: @escaping (MessageId, [Data], Bool) -> Void,
        closePoll: @escaping (MessageId) -> Void,
        revealMedia: @escaping (Message) -> Void,
        takeReactionEntry: ((MessageId) -> ChatHistoryEntry?)?
    ) {
        let selectText = ChatSelectText(source: rows)
        selectText.initializeHandlers(for: window, chatInteraction: interaction)
        self.selectText = selectText
        if let takeReactionEntry {
            let effects = EmojiScreenEffect(context: context, takeTableItem: { [weak rows] id in
                takeReactionEntry(id).flatMap { rows?.rowView($0)?.item }
            })
            self.reactionEffects = effects
            self.reactionScroll = rows.selectionAddScrollListener { [weak effects] in
                effects?.scrollUpdater.handler(ScrollPosition())
            }
            interaction.runReactionEffect = { [weak effects, weak window] value, messageId, isLarge in
                guard let window, let contentView = window.contentView else { return }
                effects?.addReactionAnimation(value, index: nil, messageId: messageId, animationSize: NSMakeSize(80, 80), isLarge: isLarge, viewFrame: window.bounds, for: contentView)
            }
        }
        interaction.vote = vote
        interaction.closePoll = closePoll
        interaction.revealMedia = revealMedia
    }

    func detach(window: Window?) {
        if let window {
            selectText?.removeHandlers(for: window)
        }
        selectText = nil
        if let token = reactionScroll {
            rows.selectionRemoveScrollListener(token)
        }
        reactionScroll = nil
        reactionEffects = nil
        interaction.runReactionEffect = { _, _, _ in }
        interaction.vote = { _, _, _ in }
        interaction.closePoll = { _ in }
        interaction.revealMedia = { _ in }
        rows.view = nil
    }

    func updateMainPeer(_ peer: Peer?) {
        interaction.update { $0.updatedMainPeer(peer) }
    }

    func update(_ entries: [ChatHistoryEntry]) -> [Value] {
        rows.update(entries)
    }

    func givePollVoteFeedback(_ message: Message) {
        ChatPollVoteFeedback.give(message, interaction: interaction)
    }

    func clean() {
        interaction.clean()
    }
}

func installPeerMediaUIHooks() {
    var hooks = PeerMediaUIHooks(getAudioPlayer: { context in
        return (context as! AccountContext).sharedContext.getAudioPlayer()
    }, showInlineAudioPlayer: { controller, context in
        let context = context as! AccountContext
        let object = InlineAudioPlayerView.ContextObject(controller: controller, context: context)
        context.sharedContext.showInlinePlayer(object)
    })
    hooks.showChatGallery = { context, message, delegate, contentInteractions, type, reversed, chatMode, chatLocation, contextHolder, cachedPeerData in
        let appearType: GalleryAppearType
        switch type {
        case .history:
            appearType = .history
        case let .messages(messages):
            appearType = .messages(messages)
        }
        showChatGallery(
            context: context,
            message: message,
            delegate,
            contentInteractions as? any GalleryContentInteractions,
            type: appearType,
            reversed: reversed,
            chatMode: chatMode,
            chatLocation: chatLocation,
            contextHolder: contextHolder,
            cachedPeerData: cachedPeerData
        )
    }
    hooks.showQuickLook = { context, file, stableId, content in
        QuickLookPreview.current.show(context: context, with: file, stableId: stableId, content)
    }
    hooks.openAudioFilesPanel = { exts, allowMultiple, window, completion in
        filePanel(with: exts, allowMultiple: allowMultiple, for: window, completion: completion)
    }
    hooks.adaptChatInteraction = { interaction, context, peerId in
        if let adapted = interaction as? any PeerMediaChatInteraction {
            return adapted
        }
        if let chatInteraction = interaction as? ChatInteraction {
            return PeerMediaChatInteractionAdapter(chatInteraction)
        }
        return PlaceholderPeerMediaChatInteraction(context: context, peerId: peerId)
    }
    hooks.makeChatRowsHost = { context, chatLocation, mode, isPeerSavedMessages, drawn, origin in
        PeerMediaChatRowsHostAdapter(context: context, chatLocation: chatLocation, mode: mode, isPeerSavedMessages: isPeerSavedMessages, drawn: drawn, origin: origin)
    }
    hooks.loomChatRowsBundle = {
        LoomChatRows.loomBundle
    }
    hooks.makeGalleryParameters = { media, showMessage in
        ChatMediaGalleryParameters(showMedia: { _ in }, showMessage: showMessage, isWebpage: false, media: media, automaticDownload: true)
    }
    hooks.makeFileGalleryParameters = { file, showMedia, showMessage in
        let parameters = ChatMediaLayoutParameters(presentation: .Empty, media: file)
        parameters.showMedia = showMedia
        parameters.showMessage = showMessage
        return parameters
    }
    hooks.roundToStandardQuality = { height in
        ChatNavigationHooks.shared.roundToStandardQuality(height)
    }
    hooks.makeDownloadSearch = { context in
        ChatHistoryUIHooks.shared.makeDownloadSearch(context)
    }
    hooks.inAppLink = { url, context, peerId, openInfo, applyProxy in
        let link = ChatHistoryLink.inApp(for: url as NSString, context: context, peerId: peerId, openInfo: openInfo, applyProxy: applyProxy, confirm: false)
        let externalUrl: String?
        if case let .external(address, _) = link.chatHistoryInAppLink {
            externalUrl = address
        } else {
            externalUrl = nil
        }
        return PeerMediaInAppLink(link: link.link, externalUrl: externalUrl, raw: link)
    }
    hooks.detectLinks = { attributed, type, context, openInfo in
        ChatHistoryLink.detectLinks(attributed, type: type, context: context, openInfo: openInfo)
    }
    hooks.linkString = { value in
        (value as? any ChatHistoryInAppLinkValue)?.link
    }
    hooks.executeLink = { value in
        ChatHistoryLink.execute(inapp: value)
    }
    hooks.pollVoteRestrictionText = { poll, peer in
        pollVoteRestrictionText(poll: poll, chatPeer: peer)
    }
    PeerMediaUIHooks.install(hooks)
}
