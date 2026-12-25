import ChatCore
import ChatMessageContent
import Foundation
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramUtils

final class ChatLoomHistoryPaidEmptyItem: ChatHistoryEmptyCard {
    let kind = "paid"
    var changed: (() -> Void)?
    private let peer: Peer
    private let stars: Int64
    private weak var interaction: ChatInteraction?

    init(peer: Peer, stars: Int64, interaction: ChatInteraction) {
        self.peer = peer
        self.stars = stars
        self.interaction = interaction
    }

    func facts(width _: CGFloat, view _: LoomView) -> Value? {
        let metrics = ChatHistoryMetrics.current
        return [
            "peer": .string(peer.displayTitle), "stars": .int(Int(stars)), "user": .bool(peer is TelegramUser),
            "monoforum": .bool(peer.isMonoForum), "channel": .bool(peer.isChannel), "gap": .double(metrics.emptyPeerObstructionGap),
            "vertical": .bool(interaction?.presentation.monoforumState == .vertical), "verticalOffset": .double(metrics.serviceVerticalTopicOffset)
        ]
    }
}
