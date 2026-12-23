import Foundation
import Postbox
import TelegramCore

extension ClientSample {
    struct Topic {
        let id: Int32
        let title: String
        var color: Int32 = 0x6fb9f0
        var icon: Int64?
        var unread: Int32 = 0
        var isClosed = false
        var isMuted = false
        var isMine = false
        let lines: [(author: Int, minutes: Int32, text: String)]
    }

    static let forum = channel(11, "Layout Forum", .group(TelegramChannelGroupInfo(flags: [])), flags: [.isForum])
    static let archived = [user(12, "Lena Voss"), user(13, "Paul Rey")].map(\.peer)
    static let pinnedTopic: Int64 = 2
    static let topics = [
        Topic(id: 1, title: "General", unread: 0, lines: [(0, 3000, "Every layout question starts here"), (2, 400, "The weekly call moves to Tuesday"), (-1, 390, "Works for me")]),
        Topic(id: 2, title: "Announcements", color: 0xffd67e, isClosed: true, lines: [(0, 5000, "Only finished work is posted here"), (0, 1300, "The new grid is live on every screen")]),
        Topic(id: 3, title: "Releases", icon: emoji, unread: 3, lines: [(1, 900, "The build for Friday is ready"), (-1, 880, "I will check it on Linux"), (3, 70, "Icons are sharp on a small screen now"), (1, 45, "Night colours are in too"), (1, 44, "Please try the search field")]),
        Topic(id: 4, title: "Bugs & fixes", color: 0xfb6f5f, unread: 2, isMuted: true, lines: [(4, 700, "The badge jumps when the number grows"), (3, 300, "Fixed, the width is measured first"), (4, 280, "Confirmed, it stays in place")]),
        Topic(id: 5, title: "Ideas", color: 0xcb86db, isMine: true, lines: [(-1, 2100, "Collect sketches here"), (2, 2000, "A calmer empty state would help")]),
    ]

    private static let neighbours: [(name: String, text: String)] = [
        ("Ines Moreau", "The tickets are in your mail"), ("Pavel Novak", "Two rooms left, shall I book one?"), ("Greta Olsen", "Thanks for the book"), ("Hugo Marin", "The bike is repaired"), ("Selma Aydin", "Call me when you land"),
        ("Jonas Weiss", "Let's meet at the harbour"), ("Rosa Iglesias", "The recipe needs less salt"), ("Emil Lund", "Keys are with the neighbour"), ("Vera Castel", "Happy new year!"), ("Milo Strand", "The photos are scanned"),
    ]

    private struct Writer {
        let transaction: Transaction
        let now: Int32
        let own: PeerId
        let peer: PeerId
        var thread: Int64?

        func write(_ lines: [(id: Int32, author: PeerId, minutes: Int32, text: String, media: [Media])]) {
            let _ = transaction.addMessages(lines.map { line in
                StoreMessage(id: MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: line.id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: thread, timestamp: now - line.minutes * 60,
                             flags: line.author == own ? [] : [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: line.author, text: line.text, attributes: [], media: line.media)
            }, location: .UpperHistoryBlock)
            for thread in Set([nil, thread]) { transaction.closeHistoryRange(peerId: peer, threadId: thread, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max - 1) }
        }

        func list(_ group: PeerGroupId = .root, last: Int32, unread: Int32 = 0) {
            transaction.updatePeerChatListInclusion(peer, inclusion: .ifHasMessagesOrOneOf(groupId: group, pinningIndex: nil, minTimestamp: nil))
            transaction.resetIncomingReadStates([peer: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: last - unread, maxOutgoingReadId: last, maxKnownId: last, count: unread, markedUnread: false)]])
        }
    }

    static func sort(_ transaction: Transaction, _ now: Int32, own: PeerId) {
        let quiet = neighbours.enumerated().map { user(Int64(20 + $0), $1.name).peer }
        transaction.updatePeersInternal([forum] + archived + quiet) { $1 }
        let empty = MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1)
        transaction.replaceChatListHole(groupId: Namespaces.PeerGroup.archive, index: MessageIndex(id: empty, timestamp: Int32.max - 1), hole: nil)
        for (index, peer) in quiet.enumerated() {
            let chat = Writer(transaction: transaction, now: now, own: own, peer: peer.id)
            chat.write([(1, peer.id, Int32(14_000 + index * 2_900), neighbours[index].text, [])])
            chat.list(last: 1)
        }
        for (index, peer) in archived.enumerated() {
            let chat = Writer(transaction: transaction, now: now, own: own, peer: peer.id), minutes = Int32(500 + index * 9_000)
            chat.write([(1, own, minutes + 30, "Did the parcel arrive?", []), (2, peer.id, minutes, index == 0 ? "It is at the post office" : "Yes, thank you", []), (3, peer.id, minutes - 1, index == 0 ? "Bring your passport" : "All good", [])])
            chat.list(Namespaces.PeerGroup.archive, last: 3, unread: index == 0 ? 2 : 0)
        }
        discuss(transaction, now, own: own)
    }

    private static func discuss(_ transaction: Transaction, _ now: Int32, own: PeerId) {
        var last = Int32(topics.count)
        for topic in topics {
            func author(_ index: Int) -> PeerId { index < 0 ? own : people[index].peer.id }
            let first = topic.lines[0], created = TelegramMediaAction(action: .topicCreated(title: topic.title, iconColor: topic.color, iconFileId: topic.icon))
            var lines: [(id: Int32, author: PeerId, minutes: Int32, text: String, media: [Media])] = topic.id == 1 ? [] : [(topic.id, author(first.author), first.minutes + 1, "", [created])]
            for line in topic.lines {
                last += 1
                lines.append((last, author(line.author), line.minutes, line.text, []))
            }
            Writer(transaction: transaction, now: now, own: own, peer: forum.id, thread: Int64(topic.id)).write(lines)
            let settings = TelegramPeerNotificationSettings(muteState: topic.isMuted ? .muted(until: Int32.max) : .default, messageSound: .default, displayPreviews: .default, storySettings: .default)
            let data = MessageHistoryThreadData(creationDate: now - first.minutes * 60, isOwnedByMe: topic.isMine, author: author(first.author), info: EngineMessageHistoryThread.Info(title: topic.title, icon: topic.icon, iconColor: topic.color),
                                                incomingUnreadCount: topic.unread, isMarkedUnread: false, maxIncomingReadId: last - topic.unread, maxKnownMessageId: last, maxOutgoingReadId: last, isClosed: topic.isClosed, isHidden: false,
                                                notificationSettings: settings, isMessageFeeRemoved: false)
            if let entry = CodableEntry(data) {
                let summary = StoredMessageHistoryThreadInfo.Summary(totalUnreadCount: topic.unread, isMarkedUnread: false, mutedUntil: topic.isMuted ? Int32.max : nil, maxOutgoingReadId: last)
                transaction.setMessageHistoryThreadInfo(peerId: forum.id, threadId: Int64(topic.id), info: StoredMessageHistoryThreadInfo(data: entry, summary: summary))
            }
        }
        transaction.setPeerPinnedThreads(peerId: forum.id, threadIds: [pinnedTopic])
        transaction.setPeerThreadCombinedState(peerId: forum.id, state: StoredPeerThreadCombinedState(data: CodableEntry(data: Data()), validIndexBoundary: StoredPeerThreadCombinedState.Index(timestamp: 0, threadId: 1, messageId: 1)))
        Writer(transaction: transaction, now: now, own: own, peer: forum.id).list(last: last, unread: topics.reduce(0) { $0 + $1.unread })
    }

    static func arrange(_ engine: TelegramEngine) {
        func folder(_ id: Int32, _ title: String, _ marks: [MessageTextEntity] = [], categories: ChatListFilterPeerCategories = [], read: Bool = true, include: [PeerId] = [], pin: PeerId? = nil) -> ChatListFilter {
            var peers = ChatListFilterIncludePeers()
            for id in include.reversed() { _ = peers.addPeer(id) }
            if let pin { _ = peers.addPinnedPeer(pin) }
            return .filter(id: id, title: ChatFolderTitle(text: title, entities: marks, enableAnimations: true), emoticon: nil,
                           data: ChatListFilterData(isShared: false, hasSharedLinks: false, categories: categories, excludeMuted: false, excludeRead: !read, excludeArchived: true, includePeers: peers, excludePeers: [], color: nil))
        }
        let group = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(7))
        let folders = [folder(2, "Work", include: [forum.id, group], pin: people[1].peer.id), folder(3, "💎 Friends", [MessageTextEntity(range: 0 ..< 2, type: .CustomEmoji(stickerPack: nil, fileId: emoji))], categories: .contacts),
                       folder(4, "Unread", categories: .all, read: false)]
        let _ = engine.peers.updateChatListFiltersInteractively { $0.isEmpty ? folders : $0 }.start()
    }
}
