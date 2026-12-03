#if DEBUG
import Cocoa
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

enum ChatLoomDrawnChromeLab {
    enum Kind: String, CaseIterable {
        case secret
        case share
        case comments
        case topics
        case empty
    }

    static let count: Int32 = 36
    static let secretId = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(7_770_880))
    static let secretUserId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_881))
    static let shareId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_770_870))
    static let commentsId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_770_871))
    static let discussionId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_770_872))
    static let topicsId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_770_873))
    static let emptyId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_885))
    static let topics: [(id: Int64, title: String, color: Int32)] = [(101, "Design", 0x6FB9F0), (102, "Release notes", 0xFFD67E), (103, "Bugs and crashes", 0xFF93B2)]

    static func kind(_ tokens: Set<String>) -> Kind? {
        Kind.allCases.first { tokens.contains($0.rawValue) }
    }

    static func peerId(_ kind: Kind) -> PeerId {
        switch kind {
        case .secret: return secretId
        case .share: return shareId
        case .comments: return commentsId
        case .topics: return topicsId
        case .empty: return emptyId
        }
    }

    static func channel(_ id: PeerId, title: String, info: TelegramChannelInfo, flags: TelegramChannelFlags) -> TelegramChannel {
        TelegramChannel(id: id, accessHash: nil, title: title, username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: info, flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private static var members: [Peer] {
        zip(ChatBubbleLoomLab.memberIds, ["Alice", "Bob", "Carol"]).map { ChatBubbleLoomBench.user($0.id._internalGetInt64Value(), $1, "Bubble") }
    }

    static func media(_ kind: Kind, _ i: Int32) -> [Media] {
        let p = ChatBubbleCorpus.position(i)
        switch kind {
        case .secret, .share, .topics:
            return p == 2 || p == 7 ? [ChatLoomDrawnVisualCorpus.photo(i, family: .photo)] : []
        case .comments:
            if p == 2 { return [ChatLoomDrawnVisualCorpus.photo(i, family: .photo)] }
            if p == 5 { return ChatBubbleCorpus.media(i, family: .stickers) }
            return []
        case .empty:
            return []
        }
    }

    static func text(_ kind: Kind, _ i: Int32) -> String {
        let p = ChatBubbleCorpus.position(i)
        if kind == .comments, p == 5 { return "" }
        if !media(kind, i).isEmpty { return p == 7 ? ChatLoomDrawnVisualCorpus.caption(i) : "" }
        return ChatBubbleCorpus.text(i)
    }

    static func seed(_ kind: Kind, context: any AccountContextProtocol) {
        let selfId = context.peerId
        ChatLoomDrawnVisualCorpus.store((1 ... count).flatMap { media(kind, $0) }, mediaBox: context.account.postbox.mediaBox)
        let semaphore = DispatchSemaphore(value: 0)
        _ = context.account.postbox.transaction { transaction -> Void in
            populate(kind, transaction: transaction, selfId: selfId)
        }.start(completed: {
            semaphore.signal()
        })
        _ = semaphore.wait(timeout: .now() + 5)
    }

    private static func attributes(_ kind: Kind, _ i: Int32, text: String) -> [MessageAttribute] {
        var attributes: [MessageAttribute] = []
        let entities = ChatBubbleCorpus.entities(text)
        if !entities.isEmpty { attributes.append(TextEntitiesMessageAttribute(entities: entities)) }
        switch kind {
        case .share, .comments:
            attributes.append(ViewCountMessageAttribute(count: Int(1_200 + i * 37)))
            if kind == .comments {
                let p = ChatBubbleCorpus.position(i)
                let replies = p % 4 == 3 ? 0 : Int32(1 + p * 3)
                let latest = Array(ChatBubbleLoomLab.memberIds.prefix(Int(p % 4)))
                attributes.append(ReplyThreadMessageAttribute(count: replies, latestUsers: latest, commentsPeerId: discussionId, maxMessageId: replies > 0 ? 40 : nil, maxReadMessageId: p % 2 == 0 ? 20 : 40))
            }
        default:
            break
        }
        return attributes
    }

    private static func message(_ kind: Kind, _ i: Int32, peerId: PeerId, selfId: PeerId) -> StoreMessage {
        let text = Self.text(kind, i)
        let outgoing: Bool
        let author: PeerId
        var namespace = Namespaces.Message.Cloud
        var threadId: Int64?
        switch kind {
        case .share, .comments:
            outgoing = false
            author = peerId
        case .secret:
            outgoing = ChatBubbleCorpus.isOutgoing(i)
            author = outgoing ? selfId : secretUserId
            namespace = outgoing ? Namespaces.Message.Local : Namespaces.Message.SecretIncoming
        case .topics:
            outgoing = ChatBubbleCorpus.isOutgoing(i)
            author = outgoing ? selfId : ChatBubbleLoomLab.memberIds[ChatBubbleCorpus.groupAuthor(i) % ChatBubbleLoomLab.memberIds.count]
            threadId = topics[Int((i - 1) / 3) % topics.count].id
        case .empty:
            outgoing = false
            author = peerId
        }
        return StoreMessage(id: MessageId(peerId: peerId, namespace: namespace, id: i), customStableId: nil, globallyUniqueId: kind == .secret ? Int64(7_770_880_000) + Int64(i) : nil,
                            groupingKey: nil, threadId: threadId, timestamp: ChatBubbleCorpus.timestamp(i), flags: outgoing ? [] : [.Incoming], tags: [],
                            globalTags: [], localTags: [], forwardInfo: nil, authorId: author, text: text, attributes: Self.attributes(kind, i, text: text), media: Self.media(kind, i))
    }

    private static func populate(_ kind: Kind, transaction: Transaction, selfId: PeerId) {
        let peerId = Self.peerId(kind)
        let probe = kind == .secret ? Namespaces.Message.SecretIncoming : Namespaces.Message.Cloud
        if transaction.getPeer(peerId) != nil, kind == .empty || transaction.getTopPeerMessageId(peerId: peerId, namespace: probe) != nil {
            return
        }
        var peers: [Peer] = members
        switch kind {
        case .secret:
            peers.append(ChatBubbleLoomBench.user(secretUserId.id._internalGetInt64Value(), "Secret", "Lab"))
            peers.append(TelegramSecretChat(id: secretId, creationDate: ChatBubbleCorpus.base, regularPeerId: secretUserId, accessHash: 0, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil))
        case .share:
            peers.append(channel(shareId, title: "Bubble Channel", info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: []))
        case .comments:
            peers.append(channel(discussionId, title: "Bubble Discussion", info: .group(TelegramChannelGroupInfo(flags: [])), flags: []))
            peers.append(channel(commentsId, title: "Bubble Comments", info: .broadcast(TelegramChannelBroadcastInfo(flags: [.hasDiscussionGroup])), flags: []))
        case .topics:
            peers.append(channel(topicsId, title: "Bubble Forum", info: .group(TelegramChannelGroupInfo(flags: [])), flags: [.isForum]))
        case .empty:
            peers.append(ChatBubbleLoomBench.user(emptyId.id._internalGetInt64Value(), "Empty", "Lab"))
        }
        transaction.updatePeersInternal(peers, update: { _, updated in updated })
        transaction.updatePeerChatListInclusion(peerId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
        if peerId.namespace == Namespaces.Peer.CloudChannel {
            transaction.setPeerChatState(peerId, state: ChannelState(pts: 1, invalidatedPts: nil, synchronizedUntilMessageId: count))
        }
        if kind == .topics {
            for topic in topics {
                let thread = MessageHistoryThreadData(creationDate: ChatBubbleCorpus.base, isOwnedByMe: false, author: ChatBubbleLoomLab.memberIds[0],
                                                      info: .init(title: topic.title, icon: nil, iconColor: topic.color), incomingUnreadCount: 0,
                                                      isMarkedUnread: false, maxIncomingReadId: count, maxKnownMessageId: count, maxOutgoingReadId: count,
                                                      isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
                guard let data = CodableEntry(thread) else { continue }
                let summary = StoredMessageHistoryThreadInfo.Summary(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: count)
                transaction.setMessageHistoryThreadInfo(peerId: topicsId, threadId: topic.id, info: StoredMessageHistoryThreadInfo(data: data, summary: summary))
            }
        }
        if kind != .empty {
            _ = transaction.addMessages((1 ... count).map { Self.message(kind, $0, peerId: peerId, selfId: selfId) }, location: .UpperHistoryBlock)
        }
        if kind != .secret {
            transaction.resetIncomingReadStates([peerId: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: count, maxOutgoingReadId: count, maxKnownId: count, count: 0, markedUnread: false)]])
        }
        for namespace in kind == .secret ? [Namespaces.Message.Cloud, Namespaces.Message.Local, Namespaces.Message.SecretIncoming] : [Namespaces.Message.Cloud] {
            transaction.removeHole(peerId: peerId, threadId: nil, namespace: namespace, space: .everywhere, range: 1 ... Int32.max)
        }
    }
}
#endif
