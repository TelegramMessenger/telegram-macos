import InstantPageRendering
import Cocoa
import AppAnalytics
import LoomAppKit
import InputView
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramLinks
import TelegramMedia
import TelegramHelpers
import LocalAnimations
import LoomUI
import ChatHistoryModel
import RichTextEditorCore
import ChatModeTypes
import InputDataUI

public enum ChatHistoryInAppLink {
    case external(link: String, Bool)
    case followResolvedName(link: String, username: String, postId: Int32?, forceProfile: Bool, context: any AccountContextProtocol, action: ChatInitialAction?, callback: (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void)
    case comments
    case botInvite(link: String)
    case joinchat(link: String)
    case wallpaper(link: String, context: any AccountContextProtocol, preview: ParsedWallpaperLink)
    case preview(link: String)
    case folder
    case story
    case boost
    case other
}

public protocol ChatHistoryInAppLinkValue {
    var link: String { get }
    var chatHistoryInAppLink: ChatHistoryInAppLink { get }
}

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
    func chatHistoryPerform(to peerIds: [PeerId], threadId: Int64?) -> Signal<Never, String>
    func possibilityPerformTo(_ peer: Peer) -> Bool
    func chatHistoryPerformObserved(to peerId: PeerId, threadId: Int64?) -> Signal<ChatHistoryForwardResult, String>
}

public extension ChatHistoryForwardMessagesObject {
    func chatHistoryPerformObserved(to peerId: PeerId, threadId: Int64?) -> Signal<ChatHistoryForwardResult, String> {
        return Signal { subscriber in
            self.chatHistoryPerform(to: [peerId], threadId: threadId).start(error: { subscriber.putError($0) }, completed: {
                subscriber.putNext(.completionUnknown)
                subscriber.putCompletion()
            })
        }
    }
}

public protocol ChatHistoryAntiSpamBotConfiguration {
    var antiSpamBotId: EnginePeer.Id? { get }
}

public enum ChatHistoryLink {
    public static func peerInfo(link: String, peerId: PeerId, action: ChatInitialAction?, openChat: Bool, postId: Int32?, callback: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) -> Any {
        return ChatHistoryUIHooks.shared.peerInfoLink(link, peerId, action, openChat, postId, callback)
    }

    public static func followResolvedName(link: String, username: String, postId: Int32?, forceProfile: Bool, context: any AccountContextProtocol, action: ChatInitialAction?, callback: @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) -> Any {
        return ChatHistoryUIHooks.shared.followResolvedNameLink(link, username, postId, forceProfile, context, action, callback)
    }

    public static func botCommand(_ command: String, _ callback: @escaping (String) -> Void) -> Any {
        return ChatHistoryUIHooks.shared.botCommandLink(command, callback)
    }

    public static func code(_ code: String, _ callback: @escaping (String) -> Void) -> Any {
        return ChatHistoryUIHooks.shared.codeLink(code, callback)
    }

    public static func hashtag(_ hashtag: String, _ callback: @escaping (String) -> Void) -> Any {
        return ChatHistoryUIHooks.shared.hashtagLink(hashtag, callback)
    }

    public static func external(link: String, _ confirm: Bool) -> ChatHistoryInAppLinkValue {
        return ChatHistoryUIHooks.shared.externalLink(link, confirm)
    }

    public static func gift(link: String, slug: String, context: any AccountContextProtocol) -> ChatHistoryInAppLinkValue {
        return ChatHistoryUIHooks.shared.giftLink(link, slug, context)
    }

    public static func inApp(for url: NSString, context: (any AccountContextProtocol)? = nil, peerId: PeerId? = nil, messageId: MessageId? = nil, openInfo: ((PeerId, Bool, MessageId?, ChatInitialAction?) -> Void)? = nil, hashtag: ((String) -> Void)? = nil, command: ((String) -> Void)? = nil, applyProxy: ((ProxyServerSettings) -> Void)? = nil, confirm: Bool = false) -> ChatHistoryInAppLinkValue {
        return ChatHistoryUIHooks.shared.inAppLink(url, context, peerId, messageId, openInfo, hashtag, command, applyProxy, confirm)
    }

    public static func execute(inapp: Any) {
        ChatHistoryUIHooks.shared.executeLink(inapp, nil)
    }

    public static func execute(inapp: Any, analyticsContext: AnalyticsContext) {
        analyticsContext.withChatPresentation { ChatHistoryUIHooks.shared.executeLink(inapp, analyticsContext) }
    }

    public static func linkValues(in text: String, type: [MessageTextEntityType], onlyInApp: Bool = false, context: (any AccountContextProtocol)? = nil, openInfo: ((PeerId, Bool, MessageId?, ChatInitialAction?) -> Void)? = nil, hashtag: ((String) -> Void)? = nil, command: ((String) -> Void)? = nil, applyProxy: ((ProxyServerSettings) -> Void)? = nil, dotInMention: Bool = false) -> [(range: NSRange, value: Any)] {
        ChatHistoryUIHooks.shared.linkValues(text, type, onlyInApp, context, openInfo, hashtag, command, applyProxy, dotInMention)
    }

    public static func copyContextText(from type: LinkType) -> String {
        return ChatHistoryUIHooks.shared.copyContextText(type)
    }
}

@available(macOS 10.15, *)
public protocol ChatWalletCardView: AnyObject {
    var slot: LoomViewSlot { get }
    var onDiamondLanding: ((CGFloat) -> Void)? { get set }
    func update(amount: Int64, isIncoming: Bool, name: String, address: String)
    func updateShimmer(visible: Bool, repeating: Bool, animated: Bool, completion: (() -> Void)?)
    func updateTransferState(isSending: Bool, isPending: Bool, animateCompletion: Bool)
    func resetTransferState()
    func setAwaitingTransferFlight(_ awaiting: Bool, animated: Bool)
    func transferDiamondTarget() -> (center: NSPoint, left: NSPoint, right: NSPoint)?
    func acceptTransferDiamond(_ slot: LoomViewSlot)
    func setCovered(_ covered: Bool)
    var onArrivalInterrupted: (() -> Void)? { get set }
    var isDiamondExpanded: Bool { get }
    func prepareIncomingTransferAnimation()
    func updateIncomingTransferAnimation(startTime: CFTimeInterval, at timestamp: CFTimeInterval) -> Double
    func finishIncomingTransferAnimation()
}

@available(macOS 10.15, *)
public struct ChatHistoryWalletHooks {
    public let withWalletAvailability: (any AccountContextProtocol, @escaping (Bool) -> Void) -> Void
    public let walletContext: (any AccountContextProtocol) -> (any ChatWalletContext)?
    public let showWalletTransaction: (any AccountContextProtocol, any ChatWalletContext, ChatServicePayloads.WalletTransferData, Int32, Bool, LoomModalSource) -> Void
    public let makeCardView: (NSRect) -> any ChatWalletCardView
    public let resolveTonAddress: (any AccountContextProtocol, any ChatWalletContext, String) -> Signal<ChatWalletTonAddress?, NoError>

    public init(withWalletAvailability: @escaping (any AccountContextProtocol, @escaping (Bool) -> Void) -> Void,
                walletContext: @escaping (any AccountContextProtocol) -> (any ChatWalletContext)?,
                showWalletTransaction: @escaping (any AccountContextProtocol, any ChatWalletContext, ChatServicePayloads.WalletTransferData, Int32, Bool, LoomModalSource) -> Void,
                makeCardView: @escaping (NSRect) -> any ChatWalletCardView,
                resolveTonAddress: @escaping (any AccountContextProtocol, any ChatWalletContext, String) -> Signal<ChatWalletTonAddress?, NoError>) {
        self.withWalletAvailability = withWalletAvailability
        self.walletContext = walletContext
        self.showWalletTransaction = showWalletTransaction
        self.makeCardView = makeCardView
        self.resolveTonAddress = resolveTonAddress
    }
}

public enum ChatHistoryTranslationSource {
    case richMessage(MessageId?, InstantPage?)
    case poll(MessageId?)
    case message(MessageId?)
    case selectedText
    case transcription(MessageId?)

    public var messageId: MessageId? {
        switch self {
        case let .richMessage(id, _), let .poll(id), let .message(id), let .transcription(id): return id
        case .selectedText: return nil
        }
    }
}

public struct ChatHistoryUIHooks {
    public let peerInfoLink: (String, PeerId, ChatInitialAction?, Bool, Int32?, @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) -> Any
    public let followResolvedNameLink: (String, String, Int32?, Bool, any AccountContextProtocol, ChatInitialAction?, @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) -> Any
    public let botCommandLink: (String, @escaping (String) -> Void) -> Any
    public let codeLink: (String, @escaping (String) -> Void) -> Any
    public let hashtagLink: (String, @escaping (String) -> Void) -> Any
    public let externalLink: (String, Bool) -> ChatHistoryInAppLinkValue
    public let giftLink: (String, String, any AccountContextProtocol) -> ChatHistoryInAppLinkValue
    public let inAppLink: (NSString, (any AccountContextProtocol)?, PeerId?, MessageId?, ((PeerId, Bool, MessageId?, ChatInitialAction?) -> Void)?, ((String) -> Void)?, ((String) -> Void)?, ((ProxyServerSettings) -> Void)?, Bool) -> ChatHistoryInAppLinkValue
    public let executeLink: (Any, AnalyticsContext?) -> Void
    public var executeTrackedMessageLink: ((Any, @escaping (EngineFeedAction) -> Void) -> Void)?
    public var linkValues: (String, [MessageTextEntityType], Bool, (any AccountContextProtocol)?, ((PeerId, Bool, MessageId?, ChatInitialAction?) -> Void)?, ((String) -> Void)?, ((String) -> Void)?, ((ProxyServerSettings) -> Void)?, Bool) -> [(range: NSRange, value: Any)] = { _, _, _, _, _, _, _, _, _ in [] }
    public let copyContextText: (LinkType) -> String
    public let codeSyntax: (String, NSRange, String?, Message?, Bool, Bool, Bool, NSColor, CGFloat, [CodeSyntaxKey : CodeSyntaxResult], @escaping (CodeSyntaxKey, SyntaxterTheme) -> Void) -> [(range: NSRange, color: NSColor)]
    public let generateSyntaxThemeParams: (TelegramPresentationTheme, Bool, Bool) -> [String: NSColor]
    public let showShareMessages: (any AccountContextProtocol, Message, [Message]?, AnalyticsContext) -> Void

    public func showShareMessagesObserved(_ context: any AccountContextProtocol, _ message: Message, groupedMessages: [Message]? = nil, analyticsContext: AnalyticsContext) {
        var origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext).restricting(peerId: message.id.peerId)
        for groupedMessage in groupedMessages ?? [] {
            origin = origin.restricting(peerId: groupedMessage.id.peerId)
        }
        origin.withChatPresentation { showShareMessages(context, message, groupedMessages, origin) }
    }
    public let pushReactionPeerInfo: (any AccountContextProtocol, PeerId, MessageId, AnalyticsContext) -> Void
    public func pushReactionPeerInfoObserved(_ context: any AccountContextProtocol, _ peerId: PeerId, _ messageId: MessageId, analyticsContext: AnalyticsContext) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: messageId.peerId, inherited: analyticsContext).restricting(peerId: peerId)
        origin.withChatPresentation { pushReactionPeerInfo(context, peerId, messageId, origin) }
    }
    public let pushEditPeerInfo: (any AccountContextProtocol, PeerId) -> Void
    public let showChannelParticipant: (any AccountContextProtocol, PeerId, RenderedChannelParticipant, AnalyticsContext?, LoomModalSource) -> Void
    public func showChannelParticipantObserved(_ context: any AccountContextProtocol, _ peerId: PeerId, _ participant: RenderedChannelParticipant, analyticsContext: AnalyticsContext, source: LoomModalSource = .automatic) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext).restricting(peerId: participant.peer.id).restricting(peerId: participant.participant.peerId)
        origin.withChatPresentation { showChannelParticipant(context, peerId, participant, origin, source) }
    }

    public let participantModerationMenuItems: (any AccountContextProtocol, TelegramChannel, Peer, ChannelParticipant?) -> [ContextMenuItem]
    public let showFragmentAdsInfo: (any AccountContextProtocol, Message?, ChatInteraction?, LoomModalSource) -> Void
    public typealias TranslationFactory = (any AccountContextProtocol, String?, String, String, [MessageTextEntity], ChatHistoryTranslationSource, ((TranslationTone) -> Void)?, (() -> Void)?, AnalyticsContext) -> Void
    public var showTranslateModal: TranslationFactory

    public func showTranslateModalObserved(_ context: any AccountContextProtocol, _ from: String?, _ toLang: String, _ text: String, _ entities: [MessageTextEntity], source: ChatHistoryTranslationSource, analyticsContext: AnalyticsContext, onToneChanged: ((TranslationTone) -> Void)?, translateEntireChat: (() -> Void)?) {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: source.messageId?.peerId ?? context.peerId, inherited: analyticsContext)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let deliver: (() -> Void) -> Void = { action in
            withChatPresentation(context, source.messageId?.peerId ?? context.peerId, inherited: origin) { _ in action() }
        }
        let tone = onToneChanged.map { callback in { (value: TranslationTone) in deliver { callback(value) } } }
        let entire = translateEntireChat.map { callback in { deliver(callback) } }
        showTranslateModal(context, from, toLang, text, entities, source, tone, entire, origin)
    }

    public let makeDownloadSearch: (any AccountContextProtocol) -> Void
    public let makeForwardMessagesObject: (any AccountContextProtocol, [Message], Bool, (([MessageId], Bool) -> Signal<[Message], NoError>)?, AnalyticsContext) -> ChatHistoryForwardMessagesObject

    public func makeForwardMessagesObjectObserved(_ context: any AccountContextProtocol, _ messages: [Message], _ album: Bool, _ getMessages: (([MessageId], Bool) -> Signal<[Message], NoError>)?, analyticsContext: AnalyticsContext) -> ChatHistoryForwardMessagesObject {
        let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext).restricting(messages: messages)
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        let lookup = getMessages.map { lookup in
            return { (ids: [MessageId], album: Bool) -> Signal<[Message], NoError> in
                return origin.withChatPresentation { origin.preservingPresentation(lookup(ids, album)) }
            }
        }
        return makeForwardMessagesObject(context, messages, album, lookup, origin)
    }

    public let antiSpamBotConfiguration: (AppConfiguration) -> ChatHistoryAntiSpamBotConfiguration
    public let checkForUpdates: () -> Void
    public let navigateToScheduledChat: (any AccountContextProtocol, ChatLocation) -> Void
    public let messageNewReactions: (Message, UpdateMessageReaction, Bool) -> [UpdateMessageReaction]
    public let makeReactionsWindow: (any AccountContextProtocol, PeerId, [ChatHistoryEmojiSelectedItem], ChatReactionPicker, @escaping (StickerPackItem, NSRect?) -> Void, ((StickerPackItem, NSRect?) -> Void)?) -> (ObjectIdentifier) -> Void
    public let currentCountriesConfiguration: (any AccountContextProtocol) -> Atomic<CountriesConfiguration>
    public let reactionSettings: (any AccountContextProtocol) -> ReactionSettings
    public let wallet: Any?

    public init(peerInfoLink: @escaping (String, PeerId, ChatInitialAction?, Bool, Int32?, @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) -> Any,
                followResolvedNameLink: @escaping (String, String, Int32?, Bool, any AccountContextProtocol, ChatInitialAction?, @escaping (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void) -> Any,
                botCommandLink: @escaping (String, @escaping (String) -> Void) -> Any,
                codeLink: @escaping (String, @escaping (String) -> Void) -> Any,
                hashtagLink: @escaping (String, @escaping (String) -> Void) -> Any,
                externalLink: @escaping (String, Bool) -> ChatHistoryInAppLinkValue,
                giftLink: @escaping (String, String, any AccountContextProtocol) -> ChatHistoryInAppLinkValue,
                inAppLink: @escaping (NSString, (any AccountContextProtocol)?, PeerId?, MessageId?, ((PeerId, Bool, MessageId?, ChatInitialAction?) -> Void)?, ((String) -> Void)?, ((String) -> Void)?, ((ProxyServerSettings) -> Void)?, Bool) -> ChatHistoryInAppLinkValue,
                executeLink: @escaping (Any, AnalyticsContext?) -> Void,
                copyContextText: @escaping (LinkType) -> String,
                codeSyntax: @escaping (String, NSRange, String?, Message?, Bool, Bool, Bool, NSColor, CGFloat, [CodeSyntaxKey : CodeSyntaxResult], @escaping (CodeSyntaxKey, SyntaxterTheme) -> Void) -> [(range: NSRange, color: NSColor)],
                generateSyntaxThemeParams: @escaping (TelegramPresentationTheme, Bool, Bool) -> [String: NSColor],
                showShareMessages: @escaping (any AccountContextProtocol, Message, [Message]?, AnalyticsContext) -> Void,
                pushReactionPeerInfo: @escaping (any AccountContextProtocol, PeerId, MessageId, AnalyticsContext) -> Void,
                pushEditPeerInfo: @escaping (any AccountContextProtocol, PeerId) -> Void,
                showChannelParticipant: @escaping (any AccountContextProtocol, PeerId, RenderedChannelParticipant, AnalyticsContext?, LoomModalSource) -> Void,
                participantModerationMenuItems: @escaping (any AccountContextProtocol, TelegramChannel, Peer, ChannelParticipant?) -> [ContextMenuItem],
                showFragmentAdsInfo: @escaping (any AccountContextProtocol, Message?, ChatInteraction?, LoomModalSource) -> Void,
                showTranslateModal: @escaping TranslationFactory,
                makeDownloadSearch: @escaping (any AccountContextProtocol) -> Void,
                makeForwardMessagesObject: @escaping (any AccountContextProtocol, [Message], Bool, (([MessageId], Bool) -> Signal<[Message], NoError>)?, AnalyticsContext) -> ChatHistoryForwardMessagesObject,
                antiSpamBotConfiguration: @escaping (AppConfiguration) -> ChatHistoryAntiSpamBotConfiguration,
                checkForUpdates: @escaping () -> Void,
                navigateToScheduledChat: @escaping (any AccountContextProtocol, ChatLocation) -> Void,
                messageNewReactions: @escaping (Message, UpdateMessageReaction, Bool) -> [UpdateMessageReaction],
                makeReactionsWindow: @escaping (any AccountContextProtocol, PeerId, [ChatHistoryEmojiSelectedItem], ChatReactionPicker, @escaping (StickerPackItem, NSRect?) -> Void, ((StickerPackItem, NSRect?) -> Void)?) -> (ObjectIdentifier) -> Void,
                currentCountriesConfiguration: @escaping (any AccountContextProtocol) -> Atomic<CountriesConfiguration>,
                reactionSettings: @escaping (any AccountContextProtocol) -> ReactionSettings,
                wallet: Any?) {
        self.peerInfoLink = peerInfoLink
        self.followResolvedNameLink = followResolvedNameLink
        self.botCommandLink = botCommandLink
        self.codeLink = codeLink
        self.hashtagLink = hashtagLink
        self.externalLink = externalLink
        self.giftLink = giftLink
        self.inAppLink = inAppLink
        self.executeLink = executeLink
        self.copyContextText = copyContextText
        self.codeSyntax = codeSyntax
        self.generateSyntaxThemeParams = generateSyntaxThemeParams
        self.showShareMessages = showShareMessages
        self.pushReactionPeerInfo = pushReactionPeerInfo
        self.pushEditPeerInfo = pushEditPeerInfo
        self.showChannelParticipant = showChannelParticipant
        self.participantModerationMenuItems = participantModerationMenuItems
        self.showFragmentAdsInfo = showFragmentAdsInfo
        self.showTranslateModal = showTranslateModal
        self.makeDownloadSearch = makeDownloadSearch
        self.makeForwardMessagesObject = makeForwardMessagesObject
        self.antiSpamBotConfiguration = antiSpamBotConfiguration
        self.checkForUpdates = checkForUpdates
        self.navigateToScheduledChat = navigateToScheduledChat
        self.messageNewReactions = messageNewReactions
        self.makeReactionsWindow = makeReactionsWindow
        self.currentCountriesConfiguration = currentCountriesConfiguration
        self.reactionSettings = reactionSettings
        self.wallet = wallet
    }

    @available(macOS 10.15, *)
    public var walletHooks: ChatHistoryWalletHooks {
        return wallet as! ChatHistoryWalletHooks
    }


    private static var _shared: ChatHistoryUIHooks?

    public static var isInstalled: Bool {
        return _shared != nil
    }

    public static var shared: ChatHistoryUIHooks {
        if let value = _shared {
            return value
        }
        preconditionFailure("ChatHistoryUIHooks.install must be called before chat history rows are used")
    }

    public static func install(_ hooks: ChatHistoryUIHooks) {
        assert(Thread.isMainThread, "ChatHistoryUIHooks.install must be called on the main thread")
        _shared = hooks
    }
}

