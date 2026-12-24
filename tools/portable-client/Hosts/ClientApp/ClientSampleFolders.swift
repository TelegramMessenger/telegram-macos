import Foundation
import Postbox
import SwiftSignalKit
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
    static let tabbed = channel(14, "Studio Tabs", .group(TelegramChannelGroupInfo(flags: [])), flags: [.isForum, .displayForumAsTabs])
    static let merged = channel(15, "Garden Club", .group(TelegramChannelGroupInfo(flags: [])), flags: [.isForum])
    static let archived = [user(12, "Lena Voss"), user(13, "Paul Rey")].map(\.peer)
    static let pinnedTopic: Int64 = 2
    static let topics = [
        Topic(id: 1, title: "General", unread: 0, lines: [(0, 3000, "Every layout question starts here"), (2, 400, "The weekly call moves to Tuesday"), (-1, 390, "Works for me")]),
        Topic(id: 2, title: "Announcements", color: 0xffd67e, isClosed: true, lines: [(0, 5000, "Only finished work is posted here"), (0, 1300, "The new grid is live on every screen")]),
        Topic(id: 3, title: "Releases", icon: emoji, unread: 3, lines: [(1, 900, "The build for Friday is ready"), (-1, 880, "I will check it on Linux"), (3, 70, "Icons are sharp on a small screen now"), (1, 45, "Night colours are in too"), (1, 44, "Please try the search field")]),
        Topic(id: 4, title: "Bugs & fixes", color: 0xfb6f5f, unread: 2, isMuted: true, lines: [(4, 700, "The badge jumps when the number grows"), (3, 300, "Fixed, the width is measured first"), (4, 280, "Confirmed, it stays in place")]),
        Topic(id: 5, title: "Ideas", color: 0xcb86db, isMine: true, lines: [(-1, 2100, "Collect sketches here"), (2, 2000, "A calmer empty state would help")]),
    ]
    static let tabbedTopics = [
        Topic(id: 1, title: "General", lines: [(0, 3400, "Welcome to the studio"), (2, 640, "The room is booked for Thursday"), (-1, 630, "Thank you, I will bring the prints")]),
        Topic(id: 2, title: "Posters", color: 0xffd67e, lines: [(3, 2900, "The first sheet is at the printer"), (-1, 2890, "How does the blue look?"), (3, 620, "A little darker than on the screen"), (3, 619, "I will ask for another proof")]),
        Topic(id: 3, title: "Typefaces", icon: emoji, unread: 2, lines: [(1, 1500, "The narrow cut is ready to try"), (4, 610, "Numbers line up now"), (1, 520, "The new weights are uploaded")]),
        Topic(id: 4, title: "Photo walks", color: 0xfb6f5f, unread: 1, isMuted: true, lines: [(4, 2400, "Meeting at the bridge at nine"), (2, 510, "Bring a wide lens")]),
        Topic(id: 5, title: "Supplies", color: 0xcb86db, isMine: true, lines: [(-1, 1900, "Paper and ink go on this list"), (0, 615, "We are out of matte paper")]),
    ]
    static let mergedTopics = [
        Topic(id: 1, title: "General", lines: [(1, 4100, "Spring starts on Saturday"), (-1, 4080, "I am in"), (3, 760, "The shed has a new lock")]),
        Topic(id: 2, title: "Seeds", color: 0x8eee98, lines: [(4, 3900, "Who still needs tomatoes?"), (0, 780, "Two bags of beans are left"), (-1, 750, "I will take one")]),
        Topic(id: 3, title: "Watering", unread: 1, lines: [(2, 3600, "My week is the second one"), (2, 745, "The hose is fixed"), (0, 740, "Then I will water on Friday")]),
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

        func keep(_ title: String, _ color: Int32, _ icon: Int64?, author: PeerId, created: Int32, last: Int32, read: Int32? = nil, _ topic: Topic? = nil) {
            let isMuted = topic?.isMuted == true, unread = topic?.unread ?? 0
            let settings = TelegramPeerNotificationSettings(muteState: isMuted ? .muted(until: Int32.max) : .default, messageSound: .default, displayPreviews: .default, storySettings: .default)
            let data = MessageHistoryThreadData(creationDate: created, isOwnedByMe: topic?.isMine ?? true, author: author, info: EngineMessageHistoryThread.Info(title: title, icon: icon, iconColor: color),
                                                incomingUnreadCount: unread, isMarkedUnread: false, maxIncomingReadId: read ?? last - unread, maxKnownMessageId: last, maxOutgoingReadId: last, isClosed: topic?.isClosed == true, isHidden: false,
                                                notificationSettings: settings, isMessageFeeRemoved: false)
            guard let thread, let entry = CodableEntry(data) else { return }
            let summary = StoredMessageHistoryThreadInfo.Summary(totalUnreadCount: unread, isMarkedUnread: false, mutedUntil: isMuted ? Int32.max : nil, maxOutgoingReadId: last)
            transaction.setMessageHistoryThreadInfo(peerId: peer, threadId: thread, info: StoredMessageHistoryThreadInfo(data: entry, summary: summary))
        }

        func list(_ group: PeerGroupId = .root, last: Int32, unread: Int32 = 0) {
            transaction.updatePeerChatListInclusion(peer, inclusion: .ifHasMessagesOrOneOf(groupId: group, pinningIndex: nil, minTimestamp: nil))
            transaction.resetIncomingReadStates([peer: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: last - unread, maxOutgoingReadId: last, maxKnownId: last, count: unread, markedUnread: false)]])
        }
    }

    static func sort(_ transaction: Transaction, _ now: Int32, own: PeerId) {
        let quiet = neighbours.enumerated().map { user(Int64(20 + $0), $1.name).peer }
        transaction.updatePeersInternal([forum, tabbed, merged] + archived + quiet) { $1 }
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
        discuss(transaction, now, own: own, in: forum.id, topics, pinned: pinnedTopic)
        discuss(transaction, now, own: own, in: tabbed.id, tabbedTopics, pinned: pinnedTopic)
        discuss(transaction, now, own: own, in: merged.id, mergedTopics)
        transaction.updatePeerCachedData(peerIds: [merged.id]) { _, _ in CachedChannelData().withUpdatedViewForumAsMessages(.known(true)) }
    }

    private static func discuss(_ transaction: Transaction, _ now: Int32, own: PeerId, in peerId: PeerId, _ topics: [Topic], pinned: Int64? = nil) {
        let order = topics.flatMap { $0.lines.map(\.minutes) }.sorted(by: >), start = Int32(topics.count) + 1, end = start + Int32(order.count) - 1
        for topic in topics {
            func author(_ index: Int) -> PeerId { index < 0 ? own : people[index].peer.id }
            let first = topic.lines[0], created = TelegramMediaAction(action: .topicCreated(title: topic.title, iconColor: topic.color, iconFileId: topic.icon))
            var lines: [(id: Int32, author: PeerId, minutes: Int32, text: String, media: [Media])] = topic.id == 1 ? [] : [(topic.id, author(first.author), order[0] + Int32(topics.count) - topic.id + 1, "", [created])]
            for line in topic.lines { lines.append((start + Int32(order.firstIndex(of: line.minutes) ?? 0), author(line.author), line.minutes, line.text, [])) }
            let last = lines[lines.count - 1].id, read = lines[lines.count - 1 - Int(topic.unread)].id
            let writer = Writer(transaction: transaction, now: now, own: own, peer: peerId, thread: Int64(topic.id))
            writer.write(lines)
            writer.keep(topic.title, topic.color, topic.icon, author: author(first.author), created: now - first.minutes * 60, last: last, read: read, topic)
        }
        transaction.setPeerPinnedThreads(peerId: peerId, threadIds: pinned.map { [$0] } ?? [])
        transaction.setPeerThreadCombinedState(peerId: peerId, state: StoredPeerThreadCombinedState(data: CodableEntry(data: Data()), validIndexBoundary: StoredPeerThreadCombinedState.Index(timestamp: 0, threadId: 1, messageId: 1)))
        Writer(transaction: transaction, now: now, own: own, peer: peerId).list(last: end, unread: topics.reduce(0) { $0 + $1.unread })
    }

    static func welcome(_ transaction: Transaction, _ peer: Peer) {
        let chat = Writer(transaction: transaction, now: Int32(Date().timeIntervalSince1970), own: accounts[0].peer.id, peer: peer.id)
        chat.write([(1, peer.id, 40, "Welcome! The plan for this week is pinned", [])])
        chat.list(last: 1)
    }

    static func addTopic(_ transaction: Transaction, _ peer: PeerId, own: PeerId, title: String, color: Int32, icon: Int64?) -> Int64 {
        let id = (transaction.getTopPeerMessageId(peerId: peer, namespace: Namespaces.Message.Cloud)?.id ?? 1) + 1, now = Int32(Date().timeIntervalSince1970)
        let writer = Writer(transaction: transaction, now: now, own: own, peer: peer, thread: Int64(id))
        writer.write([(id, own, 0, "", [TelegramMediaAction(action: .topicCreated(title: title, iconColor: color, iconFileId: icon))])])
        writer.keep(title, color, icon, author: own, created: now, last: id)
        return Int64(id)
    }

    static func topicIcons(_ transaction: Transaction) -> [StickerPackItem] {
        (0 ..< 3).compactMap { index in
            let file = transaction.getMedia(MediaId(namespace: Namespaces.Media.CloudFile, id: emoji + Int64(index))) as? TelegramMediaFile
            return file.map { StickerPackItem(index: ItemCollectionItemIndex(index: Int32(index), id: $0.fileId.id), file: $0, indexKeys: []) }
        }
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

final class ClientSampleFolderLinks: ClientFolderRequests {
    static let trail = guest(30, "Trail Notes", .broadcast(TelegramChannelBroadcastInfo(flags: []))), harbour = guest(31, "Harbour Runs", .group(TelegramChannelGroupInfo(flags: [])))
    private static let title = ChatFolderTitle(text: "Weekend", entities: [], enableAnimations: true)

    private let engine: TelegramEngine
    private var exported: [Int32: [ExportedChatFolderLink]] = [:]
    private var folder: Int32?
    private var count = 0

    init(_ engine: TelegramEngine) { self.engine = engine }

    private static func guest(_ id: Int64, _ title: String, _ info: TelegramChannelInfo, _ status: TelegramChannelParticipationStatus = .left) -> TelegramChannel { ClientSample.channel(id, title, info, status: status) }

    private static func shared(_ transaction: Transaction) -> [Peer] { [ClientSampleChannels.club, trail, harbour].map { transaction.getPeer($0.id) ?? $0 } }

    private static func isMember(_ peer: Peer) -> Bool { (peer as? TelegramChannel)?.participationStatus == .member }

    private func answer<T, E>(_ work: @escaping () -> Signal<T, E>) -> Signal<T, E> { Signal<Void, E>.single(()) |> delay(0.3, queue: .mainQueue()) |> mapToSignal { work() } }

    private func update(_ change: @escaping ([ChatListFilter]) -> [ChatListFilter]) -> Signal<Never, NoError> { engine.peers.updateChatListFiltersInteractively(change) |> ignoreValues }

    func check(_ slug: String) -> Signal<ChatFolderLinkContents, CheckChatFolderLinkError> {
        answer { [self] in
            guard ["sample-weekend", "sample-crowded"].contains(slug) else { return .fail(.generic) }
            let peers = engine.account.postbox.transaction { transaction -> [Peer] in
                transaction.updatePeersInternal([Self.trail, Self.harbour]) { $0 ?? $1 }
                return Self.shared(transaction)
            }
            return combineLatest(peers, engine.peers.updatedChatListFilters() |> take(1)) |> map { [folder] peers, filters in
                ChatFolderLinkContents(localFilterId: filters.contains { $0.id == folder } ? folder : nil, title: Self.title, peers: peers.map { EnginePeer($0) }, alreadyMemberPeerIds: Set(peers.filter(Self.isMember).map(\.id)), memberCounts: [:])
            } |> castError(CheckChatFolderLinkError.self)
        }
    }

    func join(_ slug: String, _ peers: [PeerId]) -> Signal<JoinChatFolderResult, JoinChatFolderLinkError> {
        answer { [self] in
            guard slug != "sample-crowded" else { return .fail(.sharedFolderLimitExceeded(limit: 2, premiumLimit: 20)) }
            let id: Int32 = 20
            folder = id
            let added = engine.account.postbox.transaction { transaction -> Int in
                let new = [Self.guest(30, "Trail Notes", Self.trail.info, .member), Self.guest(31, "Harbour Runs", Self.harbour.info, .member)].filter { peers.contains($0.id) && !(transaction.getPeer($0.id).map(Self.isMember) ?? false) }
                transaction.updatePeersInternal(new) { $1 }
                new.forEach { ClientSample.welcome(transaction, $0) }
                return new.count
            }
            return added |> mapToSignal { [self] added in
                (update { filters in
                    var included = ChatListFilterIncludePeers()
                    let old = filters.first { $0.id == id }
                    if case let .filter(_, _, _, data)? = old { included = data.includePeers }
                    included.setPeers(included.peers + peers.filter { !included.peers.contains($0) })
                    let data = ChatListFilterData(isShared: true, hasSharedLinks: false, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: included, excludePeers: [], color: nil)
                    let folder = ChatListFilter.filter(id: id, title: Self.title, emoticon: nil, data: data)
                    return old == nil ? filters + [folder] : filters.map { $0.id == id ? folder : $0 }
                } |> map { _ -> JoinChatFolderResult in }) |> then(.single(JoinChatFolderResult(folderId: id, title: Self.title, newChatCount: added)))
            } |> castError(JoinChatFolderLinkError.self)
        }
    }

    func join(_ updates: ChatFolderUpdates, _ peers: [PeerId]) -> Signal<Never, JoinChatFolderLinkError> { .fail(.generic) }

    func hideUpdates(_ id: Int32) -> Signal<Never, NoError> { .complete() }

    func suggestions(_ id: Int32) -> Signal<[PeerId], NoError> {
        answer { [self] in id == folder ? engine.account.postbox.transaction { [Self.trail.id, Self.harbour.id].compactMap($0.getPeer).filter(Self.isMember).map(\.id) } : .single([]) }
    }

    func leave(_ id: Int32, _ peers: [PeerId]) -> Signal<Never, NoError> {
        let left = engine.account.postbox.transaction { transaction in
            transaction.updatePeersInternal([Self.trail, Self.harbour].filter { peers.contains($0.id) }) { $1 }
            peers.forEach { transaction.updatePeerChatListInclusion($0, inclusion: .notIncluded) }
        } |> ignoreValues
        return left |> then(update { $0.filter { $0.id != id } })
    }

    func links(_ id: Int32) -> Signal<[ExportedChatFolderLink]?, NoError> { answer { [self] in .single(exported[id] ?? []) } }

    func export(_ id: Int32, _ peers: [PeerId]) -> Signal<ExportedChatFolderLink, ExportChatFolderError> {
        answer { [self] in
            engine.account.postbox.transaction { peers.compactMap($0.getPeer).filter(ClientFolderSharing.isShareable).map(\.id) } |> deliverOnMainQueue |> castError(ExportChatFolderError.self) |> map { [self] shared in
                count += 1
                let link = ExportedChatFolderLink(title: "", link: "https://t.me/addlist/sample-\(count)", peerIds: shared, isRevoked: false)
                exported[id, default: []].append(link)
                return link
            }
        }
    }

    func edit(_ id: Int32, _ link: ExportedChatFolderLink, title: String, peers: [PeerId]?) -> Signal<ExportedChatFolderLink, EditChatFolderLinkError> {
        answer { [self] in
            guard let index = exported[id]?.firstIndex(where: { $0.slug == link.slug }) else { return .fail(.generic) }
            let saved = ExportedChatFolderLink(title: title, link: link.link, peerIds: peers ?? link.peerIds, isRevoked: false)
            exported[id]?[index] = saved
            return .single(saved)
        }
    }

    func delete(_ id: Int32, _ link: ExportedChatFolderLink) -> Signal<Never, RevokeChatFolderLinkError> {
        answer { [self] in
            exported[id]?.removeAll { $0.slug == link.slug }
            return .complete()
        }
    }
}
