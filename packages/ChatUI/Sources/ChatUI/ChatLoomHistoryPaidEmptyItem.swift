import ChatCore
import ChatMessageContent
import Foundation
import LoomApp
import LoomUI
import TelegramCore
import TelegramUtils

final class ChatLoomHistoryPaidEmptyItem: ChatHistoryEmptyCard {
    let kind = "paid"
    var changed: (() -> Void)?
    private let peer: EnginePeer
    private let stars: Int64
    private weak var interaction: ChatInteraction?

    init(peer: EnginePeer, stars: Int64, interaction: ChatInteraction) {
        self.peer = peer
        self.stars = stars
        self.interaction = interaction
    }

    func facts(width _: CGFloat, view _: any LoomPageView) -> Value? {
        let metrics = ChatHistoryMetrics.current, raw = peer._asPeer()
        return [
            "peer": .string(raw.displayTitle), "stars": .int(Int(stars)), "user": .bool(raw is TelegramUser),
            "monoforum": .bool(raw.isMonoForum), "channel": .bool(raw.isChannel), "gap": .double(metrics.emptyPeerObstructionGap),
            "vertical": .bool(interaction?.presentation.monoforumState == .vertical), "verticalOffset": .double(metrics.serviceVerticalTopicOffset)
        ]
    }
}
