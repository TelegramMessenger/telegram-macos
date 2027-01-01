import AppAnalytics; import ChatInputText; import LoomUI; import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramUtils

public protocol ChatEntertainmentPanel: AnyObject {
    func update(with chatInteraction: any ChatInteractionProtocol)
    func prepareForPresentation()
}

public struct ChatStickerPresentation {
    public let restriction: String?
    public let canSchedule: Bool

    public init(restriction: String?, canSchedule: Bool) {
        self.restriction = restriction
        self.canSchedule = canSchedule
    }
}

public protocol ChatInteractionProtocol: AnyObject {
    var peerId: EnginePeer.Id { get }
    var peer: EngineRawPeer? { get }
    var activitySpace: PeerActivitySpace { get }
    var interactionContext: any AccountContextProtocol { get }
    var presentationPeer: EngineRawPeer? { get }
    var presentationCachedData: (any EngineCachedPeerData)? { get }
    var presentationSlowMode: SlowMode? { get }
    var presentationCanSchedule: Bool { get }
    var presentationIsNormalState: Bool { get }
    var appendAttributedText: (Updated_ChatTextInputState) -> Void { get }
    var showEmojiUseTooltip: () -> Void { get }
    func sendFile(_ file: TelegramMediaFile, silent: Bool, query: String?, scheduled: Bool, collectionId: EngineItemCollectionId?)
    @discardableResult func appendText(_ text: Updated_ChatTextInputState, selectedRange: Range<Int>?) -> Range<Int>
    @discardableResult func appendTextObserved(_ text: Updated_ChatTextInputState, selectedRange: Range<Int>?, analyticsContext: AnalyticsContext) -> Range<Int>
    func sendFile(_ file: TelegramMediaFile, silent: Bool, scheduled: Bool, analyticsContext: AnalyticsContext)
    func sendCreatedSticker(_ file: TelegramMediaFile, analyticsContext: AnalyticsContext, request: AnalyticsStickerSendRequest?)
    var sendFlight: (any ChatSendFlight)? { get }
    func setIsEmojiSection(_ value: Bool)
    var photoStickerSender: ((String) -> Void)? { get }
    var stickerPresentationUpdates: Signal<ChatStickerPresentation, NoError> { get }
}

public protocol ChatSendFlight: AnyObject {
    func launch(from view: LoomPlatformView, _ layer: LoomHostLayer?, mediaId: EngineMedia.Id)
    func launch(from view: any LoomPageView, rect: CGRect)
}

public protocol ChatPane: NavigationChat {
    var chatLocationChanges: Signal<ChatLocation, NoError> { get }
    var openChat: any ChatInteractionProtocol { get }
    var chatLocation: ChatLocation { get }
    var mode: ChatMode { get }
    func inheritAnalyticsContext(_ context: AnalyticsContext)
}

public extension ChatPane {
    var chatLocationChanges: Signal<ChatLocation, NoError> { .single(chatLocation) }

    var navigationChat: (location: ChatLocation, updates: Signal<ChatLocation, NoError>)? {
        switch mode {
        case .history, .thread: return (chatLocation, chatLocationChanges)
        case let .customChatContents(contents) where contents.kind.isAIAssistant:
            guard let peer = contents.avatarPeer else { return nil }
            let changes = contents.kindUpdated |> deliverOnMainQueue |> map { ChatLocation.peer(contents.avatarPeer?.id ?? peer.id) }
            return (.peer(peer.id), .single(.peer(peer.id)) |> then(changes))
        default: return nil
        }
    }
}

public protocol PollChatInteraction: ChatInteractionProtocol {
    var chatLocation: ChatLocation { get }
    var mode: ChatMode { get }
    var storesDraft: Bool { get }
    func sendPoll(_ media: EngineRawMedia, caption: ChatTextInputState, sent: @escaping () -> Void)
    func appendPollOption(_ messageId: EngineMessage.Id, _ option: TelegramMediaPollOption, answered: @escaping (Bool) -> Void)
}

public protocol LocationChatInteraction: ChatInteractionProtocol {
    func sendPickedLocation(_ coordinate: PlatformCoordinate, _ venue: MapVenue?)
    func confirmLocationSend(analyticsContext: AnalyticsContext, _ invoke: @escaping () -> Void)
}
