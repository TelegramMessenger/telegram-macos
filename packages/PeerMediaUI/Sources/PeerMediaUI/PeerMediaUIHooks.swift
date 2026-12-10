import AppAnalytics
import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import AudioPlayerCore
import ChatModeTypes
import ChatHistoryModel
import MessageUtils
import LoomCore
import LoomTelegram
import LoomUI

public enum PeerMediaGalleryAppearType: Equatable {
    case history
    case messages([Message])
}

public struct PeerMediaChatSelectionState: Equatable {
    public let selectedIds: Set<MessageId>

    public init(selectedIds: Set<MessageId>) {
        self.selectedIds = selectedIds
    }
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
    func showPreviewSender(_ urls: [URL], _ asMedia: Bool, _ attributedString: NSAttributedString?)
    func sendMedias(_ medias: [Media])
}

public final class PlaceholderPeerMediaChatInteraction: PeerMediaChatInteraction {
    public let peerId: PeerId
    public let chatLocation: ChatLocation
    public let permissionMode: ChatMode = .history
    public let permissionCachedData: CachedPeerData? = nil
    public let permissionContext: any AccountContextProtocol
    public var presentation: PeerMediaChatPresentation {
        PeerMediaChatPresentation(peer: nil, cachedData: nil, isSelecting: false, selectionState: nil)
    }
    public var presentationUpdates: Signal<PeerMediaChatPresentation, NoError> { .never() }
    public var selectionUpdates: Signal<PeerMediaChatSelectionState?, NoError> { .never() }

    public init(context: any AccountContextProtocol, peerId: PeerId) {
        self.peerId = peerId
        self.chatLocation = .peer(peerId)
        self.permissionContext = context
    }

    public func toggleSelectedMessage(_ id: MessageId) {}
    public func setSelectedMessage(_ id: MessageId, selected: Bool) {}
    public func forwardMessages(_ messages: [Message]) {}
    public func deleteMessages(_ messageIds: [MessageId]) {}
    public func focusMessageId(_ messageId: MessageId, state: TableScrollState) {}
    public func inlineAudioPlayer(_ controller: APController) {}
    public func openInfo(_ peerId: PeerId, _ toChat: Bool, _ postId: MessageId?, _ action: ChatInitialAction?) {}
    public func applyProxy(_ settings: ProxyServerSettings) {}
    public func showPreviewSender(_ urls: [URL], _ asMedia: Bool, _ attributedString: NSAttributedString?) {}
    public func sendMedias(_ medias: [Media]) {}
}

public struct PeerMediaInAppLink {
    public let link: String
    public let externalUrl: String?
    public let raw: Any

    public init(link: String, externalUrl: String?, raw: Any) {
        self.link = link
        self.externalUrl = externalUrl
        self.raw = raw
    }
}

public protocol PeerMediaChatRowsHost: AnyObject {
    var view: LoomView? { get set }
    var referencePresentation: TelegramPresentationTheme? { get set }
    var media: LoomNativeControlFactory { get }
    var measure: LoomNativeControlMeasure { get }
    var drawnLibraries: LoomLibraries? { get }
    var hostTextRegistry: LoomHostText? { get }
    func attach(
        window: Window,
        vote: @escaping (MessageId, [Data], Bool) -> Void,
        closePoll: @escaping (MessageId) -> Void,
        revealMedia: @escaping (Message) -> Void,
        takeReactionEntry: ((MessageId) -> ChatHistoryEntry?)?
    )
    func detach(window: Window?)
    func updateMainPeer(_ peer: Peer?)
    func update(_ entries: [ChatHistoryEntry]) -> [Value]
    func givePollVoteFeedback(_ message: Message)
    func clean()
}

private final class PlaceholderPeerMediaChatRowsHost: PeerMediaChatRowsHost {
    weak var view: LoomView?
    var referencePresentation: TelegramPresentationTheme?
    var media: LoomNativeControlFactory { { _, _ in nil } }
    var measure: LoomNativeControlMeasure { { _, _ in nil } }
    let drawnLibraries: LoomLibraries? = nil
    let hostTextRegistry: LoomHostText? = nil

    func attach(
        window: Window,
        vote: @escaping (MessageId, [Data], Bool) -> Void,
        closePoll: @escaping (MessageId) -> Void,
        revealMedia: @escaping (Message) -> Void,
        takeReactionEntry: ((MessageId) -> ChatHistoryEntry?)?
    ) {}
    func detach(window: Window?) {}
    func updateMainPeer(_ peer: Peer?) {}
    func update(_ entries: [ChatHistoryEntry]) -> [Value] { [] }
    func givePollVoteFeedback(_ message: Message) {}
    func clean() {}
}

public struct PeerMediaUIHooks {
    public let getAudioPlayer: (any AccountContextProtocol) -> APController?
    public let showInlineAudioPlayer: (APController, any AccountContextProtocol) -> Void
    public var showChatGallery: (any AccountContextProtocol, Message, InteractionContentViewProtocol?, AnyObject?, PeerMediaGalleryAppearType, Bool, ChatMode?, ChatLocation?, Atomic<ChatLocationContextHolder?>, CachedPeerData?) -> Void = { _, _, _, _, _, _, _, _, _, _ in }
    public var showQuickLook: (any AccountContextProtocol, TelegramMediaFile, ChatHistoryEntryId, InteractionContentViewProtocol?) -> Void = { _, _, _, _ in }
    public var openAudioFilesPanel: ([String], Bool, Window, @escaping ([String]?) -> Void) -> Void = { _, _, _, completion in completion(nil) }
    public var adaptChatInteraction: (AnyObject, any AccountContextProtocol, PeerId) -> any PeerMediaChatInteraction = { _, context, peerId in
        PlaceholderPeerMediaChatInteraction(context: context, peerId: peerId)
    }
    public var makeChatRowsHost: (any AccountContextProtocol, ChatLocation, ChatMode, Bool, Bool, AnalyticsContext) -> any PeerMediaChatRowsHost = { _, _, _, _, _, _ in
        PlaceholderPeerMediaChatRowsHost()
    }
    public var loomChatRowsBundle: () -> Bundle = { .module }
    public var makeGalleryParameters: (Media, @escaping (Message) -> Void) -> AnyObject? = { _, _ in nil }
    public var makeFileGalleryParameters: (TelegramMediaFile, @escaping (Message) -> Void, @escaping (Message) -> Void) -> AnyObject? = { _, _, _ in nil }
    public var roundToStandardQuality: (Int) -> Int = { $0 }
    public var makeDownloadSearch: (any AccountContextProtocol) -> Void = { _ in }
    public var inAppLink: (String, any AccountContextProtocol, PeerId, @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void, @escaping (ProxyServerSettings) -> Void) -> PeerMediaInAppLink = { url, _, _, _, _ in
        PeerMediaInAppLink(link: url, externalUrl: nil, raw: url)
    }
    public var detectLinks: (NSMutableAttributedString, ParsingType, any AccountContextProtocol, @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) -> Void = { _, _, _, _ in }
    public var linkString: (Any) -> String? = { _ in nil }
    public var executeLink: (Any) -> Void = { _ in }
    public var pollVoteRestrictionText: (TelegramMediaPoll, Peer?) -> String? = { _, _ in nil }

    public init(getAudioPlayer: @escaping (any AccountContextProtocol) -> APController?,
                showInlineAudioPlayer: @escaping (APController, any AccountContextProtocol) -> Void) {
        self.getAudioPlayer = getAudioPlayer
        self.showInlineAudioPlayer = showInlineAudioPlayer
    }

    private static var _shared: PeerMediaUIHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

    public static var shared: PeerMediaUIHooks {
        if let value = _shared {
            return value
        }
        assertionFailure("PeerMediaUIHooks.install must be called before shared media screens are used")
        return .placeholder
    }

    public static func install(_ hooks: PeerMediaUIHooks) {
        assert(Thread.isMainThread, "PeerMediaUIHooks.install must be called on the main thread")
        _shared = hooks
    }

    public static let placeholder = PeerMediaUIHooks(getAudioPlayer: { _ in
        nil
    }, showInlineAudioPlayer: { _, _ in
    })
}
