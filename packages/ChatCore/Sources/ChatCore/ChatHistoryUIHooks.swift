import InstantPageRendering
import AppAnalytics
import PlatformServices
import ChatInputText
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramLinks
import TelegramMedia
import LocalAnimations
import LoomCore; import LoomUI
import ChatHistoryModel
import RichTextEditorCore
import ChatModeTypes
import InputDataUI

public struct ChatHistoryEmojiSelectedItem : Equatable {
    public typealias Source = ChatEmojiSelection.Source
    public typealias Selection = ChatEmojiSelection.Style

    public let source : Source
    public let type: Selection
    public init(source: Source, type: Selection) {
        self.source = source
        self.type = type
    }
}

public enum ChatReactionPicker {
    case reactions([RecentReactionItem]?)
    case messageEffects
}

public enum ChatHistoryForwardResult {
    case draftPrepared
    case destinationReady
    case accepted
    case partiallyAccepted
    case rejected
    case acceptanceUnknown
    case sourceUnavailable
    case targetUnavailable
    case restricted
    case completionUnknown
}

public protocol ChatHistoryForwardMessagesObject: AnyObject {
    func possibilityPerformTo(_ peer: EngineRawPeer) -> Bool
    func chatHistoryPerformObserved(to peerId: EnginePeer.Id, threadId: Int64?) -> Signal<ChatHistoryForwardResult, String>
}

@available(macOS 10.15, *)
public protocol ChatWalletCardView: AnyObject {
    var onDiamondLanding: ((CGFloat) -> Void)? { get set }
    func update(amount: Int64, isIncoming: Bool, name: String, address: String)
    func updateShimmer(visible: Bool, repeating: Bool, animated: Bool, completion: (() -> Void)?)
    func updateTransferState(isSending: Bool, isPending: Bool, animateCompletion: Bool)
    func resetTransferState()
    func setAwaitingTransferFlight(_ awaiting: Bool, animated: Bool)
    func transferDiamondTarget() -> (center: NSPoint, left: NSPoint, right: NSPoint)?
    func acceptTransferDiamond(_ motion: Value)
    func setCovered(_ covered: Bool)
    var onArrivalInterrupted: (() -> Void)? { get set }
    var isDiamondExpanded: Bool { get }
    func prepareIncomingTransferAnimation()
    func updateIncomingTransferAnimation(startTime: CFTimeInterval, at timestamp: CFTimeInterval) -> Double
    func finishIncomingTransferAnimation()
}

@available(macOS 10.15, *)
public struct ChatHistoryWalletHooks {
    public var withWalletAvailability: (any AccountContextProtocol, @escaping (Bool) -> Void) -> Void = { $1(false) }
    public var walletContext: (any AccountContextProtocol) -> (any ChatWalletContext)? = { _ in nil }
    public var showWalletTransaction: (any AccountContextProtocol, any ChatWalletContext, ChatServicePayloads.WalletTransferData, Int32, Bool, LoomModalSource) -> Void = { _, _, _, _, _, _ in }
    public var resolveTonAddress: (any AccountContextProtocol, String) -> Signal<(owner: EnginePeer?, send: (() -> Void)?)?, NoError> = { _, _ in .single((nil, nil)) }
    public var normalizeTransferAddress: (String) -> String? = { _ in nil }

    public init() {}
}

public enum ChatHistoryTranslationSource {
    case richMessage(EngineMessage.Id?, InstantPage?)
    case poll(EngineMessage.Id?)
    case message(EngineMessage.Id?)
    case selectedText
    case transcription(EngineMessage.Id?)

    public var messageId: EngineMessage.Id? {
        switch self {
        case let .richMessage(id, _), let .poll(id), let .message(id), let .transcription(id): return id
        case .selectedText: return nil
        }
    }
}

public func showChannelParticipant(_ context: any AccountContextProtocol, _ peerId: EnginePeer.Id, _ participant: RenderedChannelParticipant, analyticsContext: AnalyticsContext? = nil, source: LoomModalSource = .automatic) {
    let origin = analyticsContext.map { Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: $0).restricting(peerId: participant.peer.id).restricting(peerId: participant.participant.peerId) }
    let presentation = origin?.beginPresentation()
    defer { presentation?.end() }
    LoomScreens.present("channel.participant", context: context, state: ["peerId": .string(String(peerId.toInt64()))], native: ["participant": participant, "analyticsContext": origin as Any], source: source)
}

public enum ChatHistoryUIHooks {
    public static func showShareMessagesObserved(_ context: any AccountContextProtocol, _ message: EngineRawMessage, groupedMessages: [EngineRawMessage]? = nil, analyticsContext: AnalyticsContext) {
        var origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext).restricting(peerId: message.id.peerId)
        for groupedMessage in groupedMessages ?? [] {
            origin = origin.restricting(peerId: groupedMessage.id.peerId)
        }
        origin.withChatPresentation {
            let journey = AnalyticsShareJourney(context: origin, entry: groupedMessages == nil ? .messageAction : .albumAction)
            let request: [String: Any] = ["request": ShareRequest.messages(message, group: groupedMessages ?? [], copied: nil), "analyticsContext": origin, "shareJourney": journey]
            guard let modal = LoomScreens.modal("share.modal", context: context, native: request) else { return journey.discard() }
            modal.analyticsContext = origin
            LoomScreens.present(modal, for: context.window)
        }
    }
    public static var pushReactionPeerInfo: (any AccountContextProtocol, EnginePeer.Id, EngineMessage.Id, AnalyticsContext) -> Void = { _, _, _, _ in }
    public static func pushReactionPeerInfoObserved(_ context: any AccountContextProtocol, _ peerId: EnginePeer.Id, _ messageId: EngineMessage.Id, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: messageId.peerId, inherited: analyticsContext).restricting(peerId: peerId)
        origin.withChatPresentation { pushReactionPeerInfo(context, peerId, messageId, origin) }
    }
    public static var pushEditPeerInfo: (any AccountContextProtocol, EnginePeer.Id) -> Void = { _, _ in }
    public static var showFragmentAdsInfo: (any AccountContextProtocol, EngineRawMessage?, ChatInteraction?, LoomModalSource) -> Void = { _, _, _, _ in }

    public static func showTranslateModalObserved(_ context: any AccountContextProtocol, _ from: String?, _ toLang: String, _ text: String, _ entities: [MessageTextEntity], source: ChatHistoryTranslationSource, analyticsContext: AnalyticsContext, onToneChanged: ((TranslationTone) -> Void)?, translateEntireChat: (() -> Void)?) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: source.messageId?.peerId ?? context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let deliver: (() -> Void) -> Void = { action in
            withChatPresentation(context, source.messageId?.peerId ?? context.peerId, inherited: origin) { _ in action() }
        }
        let tone = onToneChanged.map { callback in { (value: TranslationTone) in deliver { callback(value) } } }
        let entire = translateEntireChat.map { callback in { deliver(callback) } }
        var page: InstantPage?, shown = entities, rich = false, canBreak = true
        switch source {
        case let .richMessage(_, value): (page, rich) = (value, true)
        case .poll: canBreak = false
        case .message, .selectedText: break
        case .transcription: shown = []
        }
        LoomScreens.present("translate.modal", context: context, state: ["from": .string(from ?? ""), "toLang": .string(toLang), "text": .string(text), "fromRevealed": .bool(!canBreak), "rich": .bool(rich), "dismissOnly": true],
                            native: ["entities": shown, "messageId": source.messageId as Any, "richMessagePage": page as Any, "onToneChanged": tone as Any, "translateEntireChat": entire as Any, "analyticsContext": origin])
    }

    public static var makeForwardMessagesObject: (any AccountContextProtocol, [EngineRawMessage], Bool, (([EngineMessage.Id], Bool) -> Signal<[EngineRawMessage], NoError>)?, AnalyticsContext) -> ChatHistoryForwardMessagesObject? = { _, _, _, _, _ in nil }

    public static func makeForwardMessagesObjectObserved(_ context: any AccountContextProtocol, _ messages: [EngineRawMessage], _ album: Bool, _ getMessages: (([EngineMessage.Id], Bool) -> Signal<[EngineRawMessage], NoError>)?, analyticsContext: AnalyticsContext) -> ChatHistoryForwardMessagesObject? {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext).restricting(messages: messages)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let lookup = getMessages.map { lookup in
            return { (ids: [EngineMessage.Id], album: Bool) -> Signal<[EngineRawMessage], NoError> in
                return origin.withChatPresentation { origin.preservingPresentation(lookup(ids, album)) }
            }
        }
        return makeForwardMessagesObject(context, messages, album, lookup, origin)
    }

    public static var makeReactionsWindow: (any AccountContextProtocol, EnginePeer.Id, [ChatHistoryEmojiSelectedItem], ChatReactionPicker, @escaping (StickerPackItem, NSRect?) -> Void, ((StickerPackItem, NSRect?) -> Void)?) -> (ObjectIdentifier) -> Void = { _, _, _, _, _, _ in { _ in } }
    public static var wallet: Any?

    @available(macOS 10.15, *)
    public static var walletHooks: ChatHistoryWalletHooks {
        return wallet as? ChatHistoryWalletHooks ?? ChatHistoryWalletHooks()
    }
}

@available(macOS 10.15, *)
public extension AppAction {
    static var chatInputPresentWalletSend: AppAction<(ChatInteraction, ChatWalletSendRecipient, Bool, (() -> ModalMorphRegion?)?), Void> { .init("chatInput.presentWalletSend") }
}
