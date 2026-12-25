import AppAnalytics
import Foundation
import LoomUI
import PlatformServices
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramMedia
import ChatModeTypes
import ChatHistoryModel
import LoomCore
import InputDataUI

public struct PeerMediaChatSelectionState: Equatable {
    public let selectedIds: Set<MessageId>
    public init(selectedIds: Set<MessageId>) { self.selectedIds = selectedIds }
}

public struct PeerMediaChatPresentation {
    public let peer: Peer?
    public let cachedData: CachedPeerData?
    public let isSelecting: Bool
    public let selectionState: PeerMediaChatSelectionState?

    public init(peer: Peer?, cachedData: CachedPeerData?, isSelecting: Bool, selectionState: PeerMediaChatSelectionState?) {
        self.peer = peer
        self.cachedData = cachedData
        self.isSelecting = isSelecting
        self.selectionState = selectionState
    }

    public func isSelectedMessageId(_ id: MessageId) -> Bool {
        selectionState?.selectedIds.contains(id) ?? false
    }
}

public protocol PeerMediaChatInteraction: AnyObject, MessagePermissionSource {
    var peerId: PeerId { get }
    var chatLocation: ChatLocation { get }
    var presentation: PeerMediaChatPresentation { get }
    var presentationUpdates: Signal<PeerMediaChatPresentation, NoError> { get }
    var selectionUpdates: Signal<PeerMediaChatSelectionState?, NoError> { get }
    func toggleSelectedMessage(_ id: MessageId)
    func setSelectedMessage(_ id: MessageId, selected: Bool)
    func forwardMessages(_ messages: [Message])
    func deleteMessages(_ messageIds: [MessageId])
    func focusMessageId(_ messageId: MessageId, state: TableScrollState)
    func inlineAudioPlayer(_ controller: APController)
    func openInfo(_ peerId: PeerId, _ toChat: Bool, _ postId: MessageId?, _ action: ChatInitialAction?)
    func applyProxy(_ settings: ProxyServerSettings)
    func showPreviewSender(_ urls: [URL], _ asMedia: Bool)
    func sendMedias(_ medias: [Media], caption: String, silent: Bool)
}

public protocol PeerMediaChatRowsHost: AnyObject {
    var referencePresentation: TelegramPresentationTheme? { get set }
    var configuration: LoomScreenConfiguration? { get }
    func attach(window: PlatformWindow, vote: @escaping (MessageId, [Data], Bool) -> Void, closePoll: @escaping (MessageId) -> Void, revealMedia: @escaping (Message) -> Void)
    func detach(window: PlatformWindow?)
    func updateMainPeer(_ peer: Peer?)
    func update(_ entries: [ChatHistoryEntry]) -> [Value]
    func givePollVoteFeedback(_ message: Message)
    func clean()
}

private final class PlaceholderPeerMediaChatRowsHost: PeerMediaChatRowsHost {
    var referencePresentation: TelegramPresentationTheme?
    var configuration: LoomScreenConfiguration? { nil }

    func attach(window: PlatformWindow, vote: @escaping (MessageId, [Data], Bool) -> Void, closePoll: @escaping (MessageId) -> Void, revealMedia: @escaping (Message) -> Void) {}
    func detach(window: PlatformWindow?) {}
    func updateMainPeer(_ peer: Peer?) {}
    func update(_ entries: [ChatHistoryEntry]) -> [Value] { [] }
    func givePollVoteFeedback(_ message: Message) {}
    func clean() {}
}

public struct PeerMediaUIHooks {
    public var makeChatRowsHost: (any AccountContextProtocol, ChatLocation, ChatMode, Bool, AnalyticsContext) -> any PeerMediaChatRowsHost = { _, _, _, _, _ in PlaceholderPeerMediaChatRowsHost() }
    public var profileColors: (LoomScreenArguments) -> Signal<PeerMediaProfileColors?, NoError> = { _ in .single(nil) }

    public init() {}

    private static var _shared: PeerMediaUIHooks?

    public static var shared: PeerMediaUIHooks {
        if let value = _shared { return value }
        assertionFailure("PeerMediaUIHooks.install must be called before shared media screens are used")
        return .placeholder
    }

    public static func install(_ hooks: PeerMediaUIHooks) {
        assert(Thread.isMainThread, "PeerMediaUIHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = PeerMediaUIHooks()
}

final class PeerMediaTab: LoomBoundLibrary {
    private var configuration: LoomScreenConfiguration?

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let peerId = arguments.peer(), let origin: AnalyticsContext = arguments.native("analytics") else { return nil }
        let hooks = PeerMediaUIHooks.shared, theme = hooks.profileColors(arguments), embedded = arguments.native("embedded") ?? false
        if arguments.id == "peermedia.polls" {
            configuration = pollsTab(context, peerId, embedded, theme, origin)
        } else if arguments.id == "peermedia.savedmessages" {
            let history = SavedMessagesHistory(context: context, peerId: peerId, isEmbeddedInProfile: embedded, profileTheme: theme, analyticsContext: origin)
            configuration = history.driver.configuration(search: history.search)
        } else if let interaction: any PeerMediaChatInteraction = arguments.native("interaction"), let tags: MessageTags = arguments.native("tags") {
            if let page: PeerMediaPhotosPage = arguments.native("page") {
                configuration = photosTab(context, interaction, arguments.native("thread"), peerId, tags, embedded, page, theme)
            } else {
                configuration = listTab(context, peerId, arguments.native("thread"), tags, interaction, theme, origin)
            }
        }
        if configuration == nil { return nil }
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        if let configuration { screen.adopt(configuration) }
        configuration = nil
    }
}
