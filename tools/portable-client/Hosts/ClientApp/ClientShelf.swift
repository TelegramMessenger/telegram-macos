import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientShelf {
    private static let page = 100
    private static let edge = 5

    private let account: Account
    private let tag: MessageTags
    private let found: ([Message]) -> Void
    private let view = MetaDisposable()
    private var center: Message
    private var messages: [Message] = []
    private var more = (older: false, newer: false)

    init(_ account: Account, tag: MessageTags, around message: Message, found: @escaping ([Message]) -> Void) {
        (self.account, self.tag, center, self.found) = (account, tag, message, found)
        load()
    }

    deinit { view.dispose() }

    func reach(_ message: Message) {
        guard message.id != center.id, let place = messages.firstIndex(where: { $0.id == message.id }) else { return }
        guard more.older && place < Self.edge || more.newer && messages.count - place <= Self.edge else { return }
        center = message
        load()
    }

    private func load() {
        let index = MessageHistoryAnchorIndex.message(center.index)
        let place = PeerAndThreadId(peerId: center.id.peerId, threadId: center.peers[center.id.peerId]?.isForumOrMonoForum == true ? center.threadId : nil)
        let signal = account.viewTracker.aroundMessageHistoryViewForLocation(place.location, index: index, anchorIndex: index, count: Self.page, fixedCombinedReadStates: nil, tag: .tag(tag))
        view.set((signal |> deliverOnMainQueue).start(next: { [weak self] in self?.apply($0.0) }))
    }

    private func apply(_ view: MessageHistoryView) {
        guard !view.isLoading else { return }
        messages = view.entries.map(\.message).filter { !$0.containsSecretMedia }
        more = (view.earlierId != nil, view.laterId != nil)
        found(messages)
    }
}
