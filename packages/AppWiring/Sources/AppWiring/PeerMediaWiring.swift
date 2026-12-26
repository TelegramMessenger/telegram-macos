import AppAnalytics
import ChatCore
import ChatHistoryModel
import ChatModeTypes
import ChatUI
import Foundation
import InputDataUI
import InputView
import LoomCore
import PeerMediaUI
import PlatformServices
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme

public func peerMediaHooks() -> PeerMediaUIHooks {
    var hooks = PeerMediaUIHooks()
    hooks.makeChatRowsHost = { PeerMediaChatRowsHostAdapter(context: $0, chatLocation: $1, mode: $2, isPeerSavedMessages: $3, origin: $4) }
    hooks.profileColors = peerMediaProfileColors
    return hooks
}

private final class PeerMediaChatRowsHostAdapter: PeerMediaChatRowsHost {
    private let context: any AccountContextProtocol
    private let interaction: ChatInteraction
    private let rows: LoomChatRows
    private var selectText: ChatSelectText?

    init(context: any AccountContextProtocol, chatLocation: ChatLocation, mode: ChatMode, isPeerSavedMessages: Bool, origin: AnalyticsContext) {
        self.context = context
        let interaction = ChatInteraction(chatLocation: chatLocation, context: context, mode: mode, isPeerSavedMessages: isPeerSavedMessages)
        interaction.inheritedAnalyticsContext = origin
        let openInfo: (PeerId, Bool, MessageId?, ChatInitialAction?, AnalyticsContext) -> Void = { peerId, toChat, postId, action, analyticsContext in
            if toChat {
                context.openChat(.peer(peerId), focus: .init(messageId: postId), action: action, additional: true, analyticsContext: analyticsContext)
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
            guard let controller = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(target.messageId.peerId.toInt64())), "additional": .bool(true)], native: ["focus": target as Any]) as? LoomScreenController else { return }
            (controller.pageSession as? ChatInterfaceController)?.inheritAnalyticsContext(targetOrigin)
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
        window: PlatformWindow,
        vote: @escaping (MessageId, [Data], Bool) -> Void,
        closePoll: @escaping (MessageId) -> Void,
        revealMedia: @escaping (Message) -> Void
    ) {
        rows.setActive(true)
        let selectText = ChatSelectText(source: rows)
        if let window = window as? HandlerWindow { selectText.initializeHandlers(for: window, chatInteraction: interaction) }
        self.selectText = selectText
        interaction.vote = vote
        interaction.closePoll = closePoll
        interaction.revealMedia = revealMedia
    }

    func detach(window: PlatformWindow?) {
        if let window = window as? HandlerWindow { selectText?.removeHandlers(for: window) }
        selectText = nil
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
