@_spi(Testing) import AccountTestSupport
import Foundation
import SwiftSignalKit
@_spi(Testing) import TelegramCore
import XCTest
@testable import TelegramEngineBackend

final class LoomCommunityReadTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func save(_ peers: [EngineRawPeer], in postbox: EngineTestDatabase) {
        let saved = expectation(description: "peer update")
        let request = (postbox.transaction { transaction in
            transaction.updatePeersInternal(peers) { _, peer in peer }
        } |> deliverOnMainQueue).start(completed: { saved.fulfill() })
        wait(for: [saved], timeout: 5)
        request.dispose()
    }

    private func community(_ id: Int64, _ title: String, collapsed: Bool? = nil) -> TelegramCommunity {
        TelegramCommunity(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)),
                          accessHash: nil, title: title, photo: [], creationDate: 0, participationStatus: .member,
                          flags: [], collapsedInDialogs: collapsed, adminRights: nil, defaultBannedRights: nil)
    }

    func testAllChatsComeOnceNoGapIsLeftInTheListAndTheArchive() throws {
        let chats = try PrivateChats(), postbox = chats.engine.account.postbox, ids = [chats.open.id.peerId, chats.locked.id.peerId]
        defer { chats.close() }
        func gap(_ time: Int32) -> EngineChatListHole { EngineChatListHole(index: EngineMessage.Index(id: EngineMessage.Id(peerId: ids[0], namespace: Namespaces.Message.Cloud, id: 1), timestamp: time)) }
        _ = try chats.value(postbox.transaction { transaction in
            for (id, group) in zip(ids, [EnginePeerGroupId.root, Namespaces.PeerGroup.archive]) {
                transaction.updatePeerChatListInclusion(id, inclusion: .ifHasMessagesOrOneOf(groupId: group, pinningIndex: nil, minTimestamp: nil))
                transaction.replaceChatListHole(groupId: group, index: gap(12).index, hole: nil)
                for hole in transaction.allChatListHoles(groupId: group) { transaction.replaceChatListHole(groupId: group, index: hole.index, hole: gap(12)) }
            }
        })
        let server = postbox.chatListHolesView().start(next: { view in
            for entry in view.entries {
                let next = entry.hole.index.timestamp - 1
                _ = (postbox.transaction { $0.replaceChatListHole(groupId: entry.groupId, index: entry.hole.index, hole: next > 9 ? gap(next) : nil) } |> delay(0.05, queue: .concurrentDefaultQueue())).start()
            }
        })
        defer { server.dispose() }
        var answers: [[EnginePeer.Id]?] = []
        let ended = expectation(description: "the whole list")
        let request = (chats.engine.loadAllChats() |> deliverOnMainQueue).start(next: { answers.append($0?.map(\.id)) }, completed: { ended.fulfill() })
        defer { request.dispose() }
        wait(for: [ended], timeout: 20)
        XCTAssertEqual(answers, Array(repeating: nil, count: 6) + [ids])
    }

    func testLiveCommunitiesFollowStoredPeersInMembershipOrder() throws {
        let postbox = try OfflineAccount.database(at: root.path)
        let first = community(1, "One")
        let second = community(2, "Two")
        save([first], in: postbox)
        var titles: [[String]] = []
        let initial = expectation(description: "first snapshot")
        let renamed = expectation(description: "new title without a membership change")
        let data = TelegramEngine.EngineData(accountPeerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7)), postbox: postbox)
        let request = (data.loomReadStoredPeers([second.id, first.id]) |> deliverOnMainQueue).start(next: { peers in
            let names = peers.map { $0._asPeer().debugDisplayTitle }
            titles.append(names)
            if titles.count == 1 { initial.fulfill() }
            if names == ["Two", "Renamed"] { renamed.fulfill() }
        })
        wait(for: [initial], timeout: 5)
        save([second], in: postbox)
        save([community(3, "Other")], in: postbox)
        save([community(1, "Renamed")], in: postbox)
        wait(for: [renamed], timeout: 2)
        request.dispose()
        save([community(1, "After disposal")], in: postbox)
        XCTAssertEqual(titles, [["One"], ["Two", "One"], ["Two", "Renamed"]])
    }

    func testHiddenChannelFollowsOnlyItsCurrentCommunity() throws {
        let postbox = try OfflineAccount.database(at: root.path)
        let first = community(1, "One")
        let second = community(2, "Two")
        let channel = PickerPeers.channel(3, "Channel", group: true, linkedCommunity: first.id)
        save([first, second, channel], in: postbox)
        let changes = ["initial", "collapse", "relink", "second collapse", "unlink"].map { expectation(description: $0) }
        var values: [Bool] = []
        let data = TelegramEngine.EngineData(accountPeerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7)), postbox: postbox)
        let request = (data.loomReadIsHiddenByCollapsedCommunity(channel.id) |> deliverOnMainQueue).start(next: { hidden in
            if values.count < changes.count { changes[values.count].fulfill() }
            values.append(hidden)
        })
        defer { request.dispose() }
        wait(for: [changes[0]], timeout: 5)
        save([community(1, "One", collapsed: true)], in: postbox)
        wait(for: [changes[1]], timeout: 2)
        save([community(1, "Renamed", collapsed: true)], in: postbox)
        save([channel.withUpdatedLinkedCommunityId(second.id)], in: postbox)
        wait(for: [changes[2]], timeout: 2)
        save([community(1, "One", collapsed: false)], in: postbox)
        save([community(1, "One", collapsed: true)], in: postbox)
        save([community(2, "Two", collapsed: true)], in: postbox)
        wait(for: [changes[3]], timeout: 2)
        save([channel.withUpdatedLinkedCommunityId(nil)], in: postbox)
        wait(for: [changes[4]], timeout: 2)
        XCTAssertEqual(values, [false, true, false, true, false])
    }

    func testRecentInlineBotsTrackPeerChangesAndKeepRatingsInListOrder() throws {
        let postbox = try OfflineAccount.database(at: root.path)
        func bot(_ id: Int64, _ name: String) -> TelegramUser {
            PickerPeers.user(id, name, bot: [], inlinePlaceholder: "Query")
        }
        func entry(_ user: TelegramUser, _ rating: Double) throws -> EngineOrderedItemListEntry {
            EngineOrderedItemListEntry(id: RecentPeerItemId(user.id).rawValue, contents: try XCTUnwrap(EngineCodableEntry(RecentPeerItem(rating: rating))))
        }
        let first = bot(11, "One")
        let second = bot(12, "Two")
        save([first], in: postbox)
        let list = ValuePipe<[EngineOrderedItemListEntry]>()
        let data = TelegramEngine.EngineData(accountPeerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7)), postbox: postbox)
        let signal = data.loomReadRecentInlineBots(list.signal())
        let initial = expectation(description: "initial")
        let rename = expectation(description: "new bot name")
        let changed = expectation(description: "new ranking")
        let empty = expectation(description: "empty ranking")
        var names: [[String]] = []
        var ratings: [[Double]] = []
        let request = (signal |> deliverOnMainQueue).start(next: { entries in
            let titles = entries.map { $0.peer._asPeer().debugDisplayTitle }
            let scores = entries.map(\.rating)
            names.append(titles)
            ratings.append(scores)
            if names.count == 1 { initial.fulfill() }
            if titles == ["Two", "Renamed"] { rename.fulfill() }
            if scores == [4] { changed.fulfill() }
            if titles.isEmpty { empty.fulfill() }
        })
        defer { request.dispose() }
        list.putNext(try [entry(second, 3), entry(first, 2)])
        wait(for: [initial], timeout: 5)
        save([second], in: postbox)
        save([bot(13, "Unrelated")], in: postbox)
        save([bot(11, "Renamed")], in: postbox)
        wait(for: [rename], timeout: 2)
        list.putNext(try [entry(second, 4)])
        wait(for: [changed], timeout: 2)
        save([bot(11, "Removed")], in: postbox)
        list.putNext([])
        wait(for: [empty], timeout: 2)
        save([bot(12, "No longer listed")], in: postbox)
        XCTAssertEqual(names, [["One"], ["Two", "One"], ["Two", "Renamed"], ["Two"], []])
        XCTAssertEqual(ratings, [[2], [3, 2], [3, 2], [4], []])
    }
}
