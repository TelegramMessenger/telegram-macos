import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientThread {
    let data: Signal<MessageHistoryThreadData?, NoError>
    private let context: ReplyThreadHistoryContext

    init(_ account: Account, peerId: PeerId, id: Int64) {
        data = Self.data(account.postbox, peerId, id)
        context = ReplyThreadHistoryContext(account: account, peerId: peerId, data: ChatReplyThreadMessage(
            peerId: peerId, threadId: id, channelMessageId: nil, isChannelPost: false, isForumPost: true, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil,
            unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false))
    }

    static func data(_ postbox: Postbox, _ peerId: PeerId, _ id: Int64) -> Signal<MessageHistoryThreadData?, NoError> {
        let key = PostboxViewKey.messageHistoryThreadInfo(peerId: peerId, threadId: id)
        return postbox.combinedView(keys: [key]) |> map { ($0.views[key] as? MessageHistoryThreadInfoView)?.info?.data.get(MessageHistoryThreadData.self) }
    }

    func read(_ index: MessageIndex) { context.applyMaxReadIndex(messageIndex: index) }
}

extension PeerAndThreadId {
    var location: ChatLocationInput { .peer(peerId: peerId, threadId: threadId) }

    var space: PeerActivitySpace { PeerActivitySpace(peerId: peerId, category: threadId.map { .thread($0) } ?? .global) }
}

extension MessageHistoryThreadData {
    func isMuted(in settings: PeerNotificationSettings?) -> Bool {
        if case .default = notificationSettings.muteState { return (settings as? TelegramPeerNotificationSettings)?.isMuted ?? false }
        return notificationSettings.isMuted
    }

    func isEditable(in peer: Peer?) -> Bool { isOwnedByMe || (peer as? TelegramChannel)?.hasPermission(.manageTopics) == true }

    func locks(_ peer: Peer?) -> Bool {
        guard isClosed, !isOwnedByMe, let channel = peer as? TelegramChannel else { return false }
        return channel.adminRights == nil && !channel.flags.contains(.isCreator)
    }
}

extension Message {
    var isInLockedTopic: Bool {
        associatedThreadInfo?.isClosed == true && (peers[id.peerId] as? TelegramChannel)?.hasPermission(.manageTopics) == false
    }
}

extension ClientChatHeader {
    mutating func enter(_ topic: MessageHistoryThreadData, of peer: Peer?, settings: PeerNotificationSettings?) {
        (status, title) = (title, topic.info.title)
        muted = topic.isMuted(in: settings)
        isClosed = writable && topic.locks(peer)
    }
}
