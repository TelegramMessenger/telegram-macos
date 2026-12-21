import AppAnalytics
import ChatCore
import ChatModeTypes
import HiddenChats
import InstantPageRendering
import Postbox
import SwiftSignalKit
import TelegramContext

func showChatGallery(context: any AccountContextProtocol, message: Message, _ delegate: ChatLoomHistoryModel? = nil, _ contentInteractions: ChatMediaLayoutParameters? = nil, type: ChatGalleryAppearType = .history, reversed: Bool = false, chatMode: ChatMode?, chatLocation: ChatLocation?, contextHolder: Atomic<ChatLocationContextHolder?> = Atomic(value: nil), cachedPeerData: CachedPeerData? = nil, analyticsContext: AnalyticsContext? = nil) {
    var type = type
    if case .history = type, HiddenChatsContext.context(for: context.account).current.opensWithoutHistory(message.id.peerId) {
        type = .alone
    }
    var origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext()).restricting(peerId: message.id.peerId)
    if let peerId = chatLocation?.peerId { origin = origin.restricting(peerId: peerId) }
    var messages = [message]
    switch type {
    case let .messages(group): messages += group
    case let .profile(peerId): origin = origin.restricting(peerId: peerId)
    case .secret: origin = Analytics.shared.unresolvedContext()
    default: break
    }
    origin = origin.restricting(messages: messages)
    let presentation = origin.beginPresentation()
    defer { presentation.end() }
    ChatNavigationHooks.shared.showChatGalleryWithContext?(context, message, delegate, contentInteractions, type, reversed, chatMode, chatLocation, contextHolder, cachedPeerData, origin)
}

func showInstantViewGallery(context: any AccountContextProtocol, medias: [InstantPageMedia], firstIndex: Int, firstStableId: AnyHashable? = nil, parent: Message? = nil, _ delegate: ChatLoomHistoryModel? = nil, _ contentInteractions: ChatMediaLayoutParameters? = nil) {
    ChatNavigationHooks.shared.showInstantViewGallery(context, medias, firstIndex, firstStableId, parent, delegate, contentInteractions)
}

func showGalleryMedia(context: any AccountContextProtocol, medias: [Media], parent: Message, firstIndex: Int, firstStableId: AnyHashable? = nil, _ delegate: ChatLoomHistoryModel? = nil, _ contentInteractions: ChatMediaLayoutParameters? = nil) {
    ChatNavigationHooks.shared.showGalleryMedia(context, medias, parent, firstIndex, firstStableId, delegate, contentInteractions)
}
