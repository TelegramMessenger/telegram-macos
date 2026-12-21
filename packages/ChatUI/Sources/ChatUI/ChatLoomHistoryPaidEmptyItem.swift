import Foundation
import ChatCore
import HostedRows
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils

final class ChatLoomHistoryPaidEmptyItem: HostedRowItem, ChatHistoryEmptyPeerRow, ChatHistoryEmptyOverlayItem {
    let peer: Peer
    let stars: Int64
    weak var interaction: ChatInteraction?
    let presentation: TelegramPresentationTheme
    var bottomObstruction: CGFloat = 0

    init(_ size: NSSize, peer: Peer, stars: Int64, interaction: ChatInteraction, presentation: TelegramPresentationTheme) {
        self.peer = peer
        self.stars = stars
        self.interaction = interaction
        self.presentation = presentation
        super.init(size, stableId: 0)
    }

    override var height: CGFloat { chatHistory?.frame.height ?? initialSize.height }
    override var index: Int { -1000 }
    override var animatable: Bool { false }

    private func record(size: NSSize) -> Value {
        let metrics = ChatHistoryMetrics.current
        return .record(LoomRecord([
            "peer": .string(peer.displayTitle),
            "stars": .int(Int(stars)),
            "user": .bool(peer is TelegramUser),
            "monoforum": .bool(peer.isMonoForum),
            "channel": .bool(peer.isChannel),
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
            "bottom": .double(Double(bottomObstruction)),
            "gap": .double(Double(metrics.emptyPeerObstructionGap)),
            "vertical": .bool(interaction?.presentation.monoforumState == .vertical),
            "verticalOffset": .double(Double(metrics.serviceVerticalTopicOffset)),
        ]))
    }
    func makeEmptyOverlay(frame: NSRect) -> ChatHistoryEmptyOverlay? {
        guard let context = interaction?.interactionContext,
              let environment = (context as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: "chat.history.empty-paid", bundle: .module), environment: environment, account: context as AnyObject, frame: frame) else {
            return nil
        }
        screen.view.backgroundToken = "clear"
        return ChatHistoryEmptyOverlay(self, screen: screen) { item in
            screen.presentationOverride = item.presentation
            screen.view.publish("p", item.record(size: screen.view.bounds.size))
        }
    }
}
