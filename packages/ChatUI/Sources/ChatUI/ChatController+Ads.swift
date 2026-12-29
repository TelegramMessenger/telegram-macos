import Foundation
import TelegramCore

struct ChatAds {
    struct Feed: Equatable {
        var fixed: EngineMessage?
        var inserted: [EngineMessage] = []
    }

    private(set) var feed = Feed()
    private var waiting: [EngineMessage] = []
    private var spacing: Int?
    private var postsLeft = 0
    private var distanceLeft = CGFloat.zero
    private var seen = Set<EngineMessage.Id>()
    private var lastId: Int32 = 0

    mutating func load(_ messages: [EngineMessage], spacing: Int?, viewHeight: CGFloat) {
        feed = Feed(fixed: messages.first)
        guard let spacing else { return }
        waiting = messages
        if self.spacing == nil { (postsLeft, distanceLeft) = (spacing, viewHeight) }
        self.spacing = spacing
    }

    mutating func pass(_ messages: [EngineMessage.Id], rowHeight: CGFloat, viewHeight: CGFloat) -> Int {
        guard let spacing else { return 0 }
        var due = 0
        for id in messages where id.namespace == Namespaces.Message.Cloud && seen.insert(id).inserted {
            postsLeft -= 1
            distanceLeft -= rowHeight
            guard postsLeft <= 0, distanceLeft <= 0 else { continue }
            (postsLeft, distanceLeft) = (spacing, viewHeight)
            due += 1
        }
        return due
    }

    mutating func insert(at timestamp: Int32) {
        guard !waiting.isEmpty else { return }
        let ad = waiting.removeFirst()
        lastId += 1
        feed.inserted.append(EngineMessage(ad._asMessage().withUpdatedStableId(stableId: UInt32.max - 1 - UInt32(lastId)).withUpdatedTimestamp(timestamp)
            .withUpdatedId(id: EngineMessage.Id(peerId: ad.id.peerId, namespace: ad.id.namespace, id: lastId))))
        guard feed.fixed?._asMessage().adAttribute?.opaqueId == ad._asMessage().adAttribute?.opaqueId else { return }
        feed.fixed = waiting.first.map { EngineMessage($0._asMessage().withUpdatedStableVersion(stableVersion: UInt32(lastId + 1))) }
    }

    mutating func drop(_ opaqueId: Data) {
        waiting.removeAll { $0._asMessage().adAttribute?.opaqueId == opaqueId }
    }
}

extension ChatController {
    func followAds() {
        let peerId = chatLocation.peerId
        guard mode == .history, peerId.namespace == Namespaces.Peer.CloudChannel || peerId.namespace == Namespaces.Peer.CloudUser else { return }
        let source = ChatUIHooks.sponsoredHistory(context, peerId)
        adActions = source.actions
        show(source.messages) { chat, update in
            chat.mutateState { $0.ads.load(update.1, spacing: update.0.map(Int.init), viewHeight: chat.genericView.frame.height) }
        }
    }

    func placeAds() {
        let history = genericView.history, shown = history.visibleRows(), viewHeight = genericView.frame.height
        guard adActions != nil, shown.length > 0 else { return }
        var ads = uiState.ads, due = 0
        for case let row as ChatHistoryMessageRow in (shown.lowerBound ..< shown.upperBound).map(history.item(at:)) {
            due += ads.pass(row.messages.map(\.id), rowHeight: row.height, viewHeight: viewHeight)
        }
        if due > 0 {
            let earlier = min(shown.upperBound + 1, history.count) ..< history.count
            let next = genericView.scroll.direction == .top ? Array((0 ... shown.lowerBound).reversed()) : Array(earlier)
            let messages = next.lazy.compactMap { (history.item(at: $0) as? ChatHistoryMessageRow)?.message }
            if let timestamp = messages.first(where: { $0.id.namespace == Namespaces.Message.Cloud && $0.adAttribute == nil })?.timestamp {
                for _ in 0 ..< due { ads.insert(at: timestamp) }
            }
        }
        mutateState { $0.ads = ads }
    }

    func adSeen(_ opaqueId: Data) {
        mutateState { $0.ads.drop(opaqueId) }
        adActions?.viewed(opaqueId)
    }
}
