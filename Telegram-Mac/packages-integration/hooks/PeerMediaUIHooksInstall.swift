import AppAnalytics
import Foundation
import LoomAppKit; import FoundationUtils
import Postbox
import TelegramCore
import SwiftSignalKit
import PeerMediaUI
import TelegramMedia
import ChatHistoryModel
import ChatModeTypes
import ChatUI
import GalleryUI
import InputView
import LoomCore
import InputDataUI
import TelegramContext
import TelegramTheme

extension ChatMediaLayoutParameters: @retroactive GalleryContentInteractions {}

private func mapPeerMediaPresentation(_ presentation: ChatPresentationInterfaceState) -> PeerMediaChatPresentation {
    PeerMediaChatPresentation(
        peer: presentation.peer,
        cachedData: presentation.cachedData,
        isSelecting: presentation.isSelecting,
        selectionState: presentation.selectionState.map { PeerMediaChatSelectionState(selectedIds: $0.selectedIds) }
    )
}

extension ChatInteraction: @retroactive PeerMediaChatInteraction {}

public extension PeerMediaChatInteraction where Self: ChatInteraction {
    var presentation: PeerMediaChatPresentation { mapPeerMediaPresentation(self.presentation) }
    var presentationUpdates: Signal<PeerMediaChatPresentation, NoError> {
        self.presentationUpdates |> map { mapPeerMediaPresentation($0.value) }
    }
    var selectionUpdates: Signal<PeerMediaChatSelectionState?, NoError> {
        self.selectionUpdates |> map { $0.value.map { PeerMediaChatSelectionState(selectedIds: $0.selectedIds) } }
    }

    func toggleSelectedMessage(_ id: MessageId) {
        self.update { $0.withToggledSelectedMessage(id) }
    }

    func setSelectedMessage(_ id: MessageId, selected: Bool) {
        self.update { selected ? $0.withUpdatedSelectedMessage(id) : $0.withRemovedSelectedMessage(id) }
    }

    func forwardMessages(_ messages: [Message]) {
        self[keyPath: \ChatInteraction.forwardMessages](messages)
    }

    func deleteMessages(_ messageIds: [MessageId]) {
        self.deleteMessages(messageIds, nil)
    }

    func focusMessageId(_ messageId: MessageId, state: TableScrollState) {
        self.focusMessageId(nil, .init(messageId: messageId, string: nil), state)
    }

    func inlineAudioPlayer(_ controller: APController) {
        self[keyPath: \ChatInteraction.inlineAudioPlayer](controller)
    }

    func openInfo(_ peerId: PeerId, _ toChat: Bool, _ postId: MessageId?, _ action: ChatInitialAction?) {
        self[keyPath: \ChatInteraction.openInfo](peerId, toChat, postId, action)
    }

    func showPreviewSender(_ urls: [URL], _ asMedia: Bool) {
        self.showPreviewSender(urls, asMedia, nil)
    }

    func sendMedias(_ medias: [Media], caption: String, silent: Bool) {
        self.sendMedias(medias, ChatTextInputState(inputText: caption), medias.count > 1, nil, silent, nil, false, nil, false)
    }
}

private final class PeerMediaChatRowsHostAdapter: PeerMediaChatRowsHost {
    private let context: any AccountContextProtocol
    private let interaction: ChatInteraction
    private let rows: LoomChatRows
    private var selectText: ChatSelectText?
    private var reactionEffects: EmojiScreenEffect?
    private var reactionScroll: AnyObject?

    init(context: any AccountContextProtocol, chatLocation: ChatLocation, mode: ChatMode, isPeerSavedMessages: Bool, origin: AnalyticsContext) {
        self.context = context
        let interaction = ChatInteraction(chatLocation: chatLocation, context: context, mode: mode, isPeerSavedMessages: isPeerSavedMessages)
        interaction.inheritedAnalyticsContext = origin
        let openInfo: (PeerId, Bool, MessageId?, ChatInitialAction?, AnalyticsContext) -> Void = { peerId, toChat, postId, action, analyticsContext in
            if toChat {
                ChatUIHooks.shared.navigateToChatObserved(nil, context, .peer(peerId), .init(messageId: postId), action, true, analyticsContext: analyticsContext)
            } else {
                ChatUIHooks.shared.pushPeerInfoObserved(nil, context, peerId, nil, nil, nil, nil, analyticsContext: analyticsContext)
            }
        }
        interaction.openInfoWithAnalytics = openInfo
        interaction.openInfo = { id, toChat, postId, action in openInfo(id, toChat, postId, action, Analytics.shared.unresolvedContext()) }
        interaction.focusMessageId = { _, target, _ in
            let targetOrigin = origin.restricting(peerId: target.messageId.peerId)
            let presentation = targetOrigin.beginPresentation()
            defer { presentation.end() }
            let controller = LoomScreens.controller("chat.screen", context: context as! AccountContext, state: ["peerId": .int(Int(target.messageId.peerId.toInt64())), "additional": .bool(true)], native: ["focus": target as Any]) as! LoomScreenController
            ChatController.binding(controller)?.inheritAnalyticsContext(targetOrigin)
            context.bindings.rootNavigation().push(controller)
        }
        self.interaction = interaction
        self.rows = LoomChatRows(interaction: interaction)
    }

    var configuration: LoomScreenConfiguration? { rows.configuration }

    var referencePresentation: TelegramPresentationTheme? {
        get { rows.referencePresentation }
        set { rows.referencePresentation = newValue }
    }

    func attach(
        window: Window,
        vote: @escaping (MessageId, [Data], Bool) -> Void,
        closePoll: @escaping (MessageId) -> Void,
        revealMedia: @escaping (Message) -> Void,
        takeReactionEntry: ((MessageId) -> ChatHistoryEntry?)?
    ) {
        rows.setActive(true)
        let selectText = ChatSelectText(source: rows)
        selectText.initializeHandlers(for: window, chatInteraction: interaction)
        self.selectText = selectText
        if let takeReactionEntry {
            let effects = EmojiScreenEffect(context: context, takeTableItem: { [weak rows] id in
                takeReactionEntry(id).flatMap { rows?.rowView($0)?.item }
            })
            self.reactionEffects = effects
            self.reactionScroll = rows.selectionAddScrollListener { [weak effects] in effects?.scrollUpdater.handler(ScrollPosition()) }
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
        if let window { selectText?.removeHandlers(for: window) }
        selectText = nil
        if let token = reactionScroll { rows.selectionRemoveScrollListener(token) }
        reactionScroll = nil
        reactionEffects = nil
        interaction.runReactionEffect = { _, _, _ in }
        interaction.vote = { _, _, _ in }
        interaction.closePoll = { _ in }
        interaction.revealMedia = { _ in }
        rows.setActive(false)
    }

    func updateMainPeer(_ peer: Peer?) { interaction.update { $0.updatingHeader { $0.mainPeer = peer } } }

    func update(_ entries: [ChatHistoryEntry]) -> [Value] { rows.update(entries) }

    func givePollVoteFeedback(_ message: Message) { (message.anyMedia as? TelegramMediaPoll).map { ChatPollVoteFeedback.give($0, for: message.id, interaction: interaction) } }

    func clean() { interaction.endEmbeddedSession() }
}

func installPeerMediaUIHooks() {
    var hooks = PeerMediaUIHooks(showInlineAudioPlayer: showInlineAudioPlayer)
    hooks.showChatGallery = { context, message, delegate, contentInteractions, type, reversed, chatMode, chatLocation, contextHolder, cachedPeerData in
        let appearType: GalleryAppearType
        switch type {
        case .history: appearType = .history
        case let .directory(tags): appearType = .directory(tags)
        case let .messages(messages): appearType = .messages(messages)
        }
        showChatGallery(
            context: context, message: message, delegate,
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
    hooks.sharedMedia = { context, input in
        guard let context = context as? AccountContext else { return nil }
        return context.loomAppData.sharedMedia(settings: context.mediaContentSettings.get(), state: input.state, page: input.page,
                                              fetch: input.fetch, cancel: input.cancel, save: input.save)
    }
    hooks.searchMedia = { context, location, query, requests, delay in
        (context as? AccountContext)?.loomAppData.searchMedia(peerMediaSearchMessages, location: location, query: query, loadMore: requests, pageDelay: delay) ?? .single([])
    }
    hooks.audioTracks = { context in
        guard let context = context as? AccountContext else { return nil }
        return context.loomAppData.audioTracks(messages: peerMediaSearchMessages, results: sendAudioBotSearchResults, bot: { [weak context] in
            context?.appConfiguration.data?["music_search_username"] as? String
        }, artwork: { peerMediaMusicArtworkResource($0)?.id.stringRepresentation })
    }
    hooks.mediaHistory = { context, peerId, saved, input in
        (context as? AccountContext)?.loomAppData.mediaHistory(peerId: peerId, saved: saved, observe: input.observe, page: input.page, vote: input.vote, close: input.close, reveal: input.reveal, search: input.search)
    }
    hooks.makeChatRowsHost = { context, chatLocation, mode, isPeerSavedMessages, origin in
        PeerMediaChatRowsHostAdapter(context: context, chatLocation: chatLocation, mode: mode, isPeerSavedMessages: isPeerSavedMessages, origin: origin)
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
    hooks.makeDownloadSearch = { context in ChatHistoryUIHooks.shared.makeDownloadSearch(context) }
    hooks.makeInstantVideoLayer = { path, host in LoomInstantVideoLayer(path: path, host: host) }
    hooks.inAppLink = { url, context, peerId, openInfo, applyProxy in
        let link = ChatHistoryLink.inApp(for: url as NSString, context: context, peerId: peerId, openInfo: openInfo, applyProxy: applyProxy, confirm: false)
        let externalUrl: String?
        if case let .external(address, _) = link.chatHistoryInAppLink {
            externalUrl = address
        } else { externalUrl = nil }
        return PeerMediaInAppLink(externalUrl: externalUrl, raw: link)
    }
    hooks.previewLinks = { text, context, openInfo in
        detectedTextLinks(in: text).map { match in
            let link = ChatHistoryLink.inApp(for: match.text as NSString, context: context, openInfo: openInfo)
            let entity = MessageTextEntity(range: match.range.location ..< NSMaxRange(match.range), type: .TextUrl(url: link.link))
            return (entity, link.link, link)
        }
    }
    hooks.profileColors = peerMediaProfileColors
    hooks.executeLink = { value in ChatHistoryLink.execute(inapp: value) }
    PeerMediaUIHooks.install(hooks)
}
