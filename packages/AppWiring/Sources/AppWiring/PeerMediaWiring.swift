import AppAnalytics
import ChatCore
import ChatHistoryModel
import ChatModeTypes
import ChatUI
import Foundation
import InputDataUI
import LoomCore
import PeerMediaUI
import PlatformServices
import TelegramContext
import TelegramCore
import TelegramTheme

func connectPeerMedia() {
    PeerMediaUIHooks.makeChatRowsHost = { PeerMediaChatRowsHostAdapter(context: $0, chatLocation: $1, mode: $2, isPeerSavedMessages: $3, origin: $4, profile: $5) }
}

final class PeerMediaChatRowsHostAdapter: PeerMediaChatRowsHost {
    let interaction: ChatInteraction
    private let rows: LoomChatRows
    private var endSelecting: (() -> Void)?

    init(context: any AccountContextProtocol, chatLocation: ChatLocation, mode: ChatMode, isPeerSavedMessages: Bool, origin: AnalyticsContext, profile: ChatInteraction) {
        let interaction = ChatInteraction(chatLocation: chatLocation, context: context, mode: mode, disableSelectAbility: true, isPeerSavedMessages: isPeerSavedMessages)
        interaction.inheritedAnalyticsContext = origin
        interaction.openInfoWithAnalytics = profile.openInfoWithAnalytics
        interaction.openInfo = profile.openInfo
        interaction.deleteMessages = profile.deleteMessages
        interaction.forwardMessages = profile.forwardMessages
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

    var configuration: LoomScreenConfiguration { rows.configuration }

    var referencePresentation: TelegramPresentationTheme? {
        get { rows.referencePresentation }
        set { rows.referencePresentation = newValue }
    }

    func attach(
        window: PlatformWindow,
        vote: @escaping (EngineMessage.Id, [Data], Bool) -> Void,
        closePoll: @escaping (EngineMessage.Id) -> Void,
        revealMedia: @escaping (EngineMessage.Id) -> Void
    ) {
        rows.setActive(true)
        endSelecting = (window as? HandlerWindow).map(rows.selectText)
        interaction.vote = vote
        interaction.closePoll = closePoll
        interaction.revealMedia = { revealMedia($0.id) }
    }

    func detach(window: PlatformWindow?) {
        endSelecting?()
        endSelecting = nil
        interaction.vote = { _, _, _ in }
        interaction.closePoll = { _ in }
        interaction.revealMedia = { _ in }
        rows.setActive(false)
    }

    func updateMainPeer(_ peer: EnginePeer?) { interaction.update { $0.updatingHeader { $0.mainPeer = peer?._asPeer() } } }

    func update(_ entries: [ChatHistoryEntry]) -> [Value] { rows.update(entries) }

    func givePollVoteFeedback(_ poll: TelegramMediaPoll, for id: EngineMessage.Id) { ChatPollVoteFeedback.give(poll, for: id, interaction: interaction) }

    func clean() { interaction.endEmbeddedSession() }
}
