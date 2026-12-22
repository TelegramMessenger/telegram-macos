import AppAnalytics
import Foundation
import InAppSettings
import LoomAppKit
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

public enum PeerMediaGalleryAppearType: Equatable {
    case history, directory(MessageTags), messages([Message])
}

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

public struct PeerMediaInAppLink {
    public let externalUrl: String?
    public let raw: Any

    public init(externalUrl: String?, raw: Any) {
        self.externalUrl = externalUrl
        self.raw = raw
    }
}

public protocol PeerMediaChatRowsHost: AnyObject {
    var referencePresentation: TelegramPresentationTheme? { get set }
    var configuration: LoomScreenConfiguration? { get }
    func attach(window: Window, vote: @escaping (MessageId, [Data], Bool) -> Void, closePoll: @escaping (MessageId) -> Void, revealMedia: @escaping (Message) -> Void, takeReactionEntry: ((MessageId) -> ChatHistoryEntry?)?)
    func detach(window: Window?)
    func updateMainPeer(_ peer: Peer?)
    func update(_ entries: [ChatHistoryEntry]) -> [Value]
    func givePollVoteFeedback(_ message: Message)
    func clean()
}

private final class PlaceholderPeerMediaChatRowsHost: PeerMediaChatRowsHost {
    var referencePresentation: TelegramPresentationTheme?
    var configuration: LoomScreenConfiguration? { nil }

    func attach(window: Window, vote: @escaping (MessageId, [Data], Bool) -> Void, closePoll: @escaping (MessageId) -> Void, revealMedia: @escaping (Message) -> Void, takeReactionEntry: ((MessageId) -> ChatHistoryEntry?)?) {}
    func detach(window: Window?) {}
    func updateMainPeer(_ peer: Peer?) {}
    func update(_ entries: [ChatHistoryEntry]) -> [Value] { [] }
    func givePollVoteFeedback(_ message: Message) {}
    func clean() {}
}

public typealias PeerMediaData = (
    key: String,
    close: () -> Void,
    settings: Signal<AutomaticMediaDownloadSettings, NoError>,
    observe: (MessageId, MediaResourceId, Bool, Signal<MediaResourceStatus, NoError>) -> Signal<(MediaResourceStatus, Bool, String), NoError>,
    discard: (MessageId) -> Void
)

public struct PeerMediaInput {
    public let state: Signal<Value, NoError>
    public let page: (String) -> Void
    public let fetch: ((String) -> Void)?
    public let cancel: ((String, Bool) -> Void)?
    public let save: ((String, Int?, @escaping (String) -> Void) -> Void)?
}

public typealias PeerMediaHistoryData = (
    peer: Signal<EnginePeer?, NoError>,
    wallpaper: Signal<TelegramWallpaper?, NoError>,
    refreshTags: Signal<Never, NoError>,
    search: (String) -> Signal<[Message], NoError>,
    vote: (MessageId, [Data]) -> Signal<TelegramMediaPoll?, RequestMessageSelectPollOptionError>,
    message: (MessageId) -> Signal<EngineMessage?, NoError>,
    close: (MessageId) -> Signal<Void, NoError>
)

public struct PeerMediaHistoryBinding {
    public let observe: (@escaping (Value) -> Void) -> () -> Void
    public let page: (String) -> Void
    public let vote: (Int, [Data], Bool, LoomCall) -> Void
    public let close: (Int) -> Void
    public let reveal: (Int, String?) -> Void
    public let search: (String) -> Void
}

public struct PeerMediaUIHooks {
    public var mediaHistory: ((any AccountContextProtocol, PeerId, Bool, PeerMediaHistoryBinding) -> (AnyObject, PeerMediaHistoryData)?)?
    public var sharedMedia: ((any AccountContextProtocol, PeerMediaInput) -> PeerMediaData?)?
    public let showInlineAudioPlayer: (APController, any AccountContextProtocol) -> Void
    public var showChatGallery: (any AccountContextProtocol, Message, InteractionContentViewProtocol?, AnyObject?, PeerMediaGalleryAppearType, Bool, ChatMode?, ChatLocation?, Atomic<ChatLocationContextHolder?>, CachedPeerData?) -> Void = { _, _, _, _, _, _, _, _, _, _ in }
    public var showQuickLook: (any AccountContextProtocol, TelegramMediaFile, ChatHistoryEntryId, InteractionContentViewProtocol?) -> Void = { _, _, _, _ in }
    public var searchMedia: (any AccountContextProtocol, SearchMessagesLocation, String, Signal<Void, NoError>, Double) -> Signal<[Message]?, NoError> = { _, _, _, _, _ in .single([]) }
    public var audioTracks: ((any AccountContextProtocol) -> (key: String, message: (String) -> Message?, close: () -> Void)?)?
    public var makeChatRowsHost: (any AccountContextProtocol, ChatLocation, ChatMode, Bool, AnalyticsContext) -> any PeerMediaChatRowsHost = { _, _, _, _, _ in PlaceholderPeerMediaChatRowsHost() }
    public var makeGalleryParameters: (Media, @escaping (Message) -> Void) -> AnyObject? = { _, _ in nil }
    public var makeFileGalleryParameters: (TelegramMediaFile, @escaping (Message) -> Void, @escaping (Message) -> Void) -> AnyObject? = { _, _, _ in nil }
    public var makeInstantVideoLayer: (String, LoomView?) -> LoomHostedLayer? = { _, _ in nil }
    public var makeDownloadSearch: (any AccountContextProtocol) -> Void = { _ in }
    public var inAppLink: (String, any AccountContextProtocol, PeerId, @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void, @escaping (ProxyServerSettings) -> Void) -> PeerMediaInAppLink = { url, _, _, _, _ in PeerMediaInAppLink(externalUrl: nil, raw: url) }
    public var previewLinks: (String, any AccountContextProtocol, @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) -> [(entity: MessageTextEntity, url: String, link: Any)] = { _, _, _ in [] }
    public var executeLink: (Any) -> Void = { _ in }
    public var profileColors: (LoomScreenArguments) -> Signal<PeerMediaProfileColors?, NoError> = { _ in .single(nil) }

    public init(showInlineAudioPlayer: @escaping (APController, any AccountContextProtocol) -> Void) {
        self.showInlineAudioPlayer = showInlineAudioPlayer
    }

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

    public static let placeholder = PeerMediaUIHooks(showInlineAudioPlayer: { _, _ in })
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
