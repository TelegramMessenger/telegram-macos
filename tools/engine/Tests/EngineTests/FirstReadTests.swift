import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore
import XCTest

final class FirstReadTests: FolderTests {
    private let saved = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7))
    private let other = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(8))
    private let held = DispatchSemaphore(value: 0)
    private let seen = Atomic<[String]>(value: [])

    private func note(_ step: String) {
        _ = seen.modify { $0 + [step] }
    }

    func testOnlyWhatIsFollowedGoesBeforeTheWaitingWrites() throws {
        let postbox = try XCTUnwrap(testPostbox(root))
        let data = TelegramEngine.EngineData(accountPeerId: saved, postbox: postbox)
        let done = expectation(description: "the last step")

        _ = postbox.transaction(changing: []) { _ in self.held.wait() }.start()
        _ = postbox.transaction(changing: [saved]) { _ in self.note("save") }.start()
        _ = postbox.transaction(changing: []) { _ in self.note("write") }.start()
        _ = postbox.first(history(of: .peer(peerId: saved, threadId: nil), in: postbox), of: saved).start(next: { _ in self.note("saved chat") })
        _ = postbox.first(history(of: .peer(peerId: other, threadId: nil), in: postbox), of: other).start(next: { _ in
            self.note("other chat")
            _ = postbox.transaction { _ in self.note("nested write") }.start()
        })
        _ = data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: other)).start(next: { _ in self.note("single read") })
        _ = data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: other)).start(next: { _ in self.note("followed") })
        _ = postbox.transaction { _ in self.note("last") }.start(completed: { done.fulfill() })
        held.signal()

        wait(for: [done], timeout: 30)
        XCTAssertEqual(seen.with { $0 }, ["other chat", "followed", "save", "saved chat", "write", "nested write", "single read", "last"])
    }

    func testReadsThatStartEachOtherLetTheWaitingWritesThrough() throws {
        let postbox = try XCTUnwrap(testPostbox(root))
        let done = expectation(description: "the last read")

        func read(_ number: Int) {
            _ = postbox.first(history(of: .peer(peerId: other, threadId: nil), in: postbox), of: other).start(next: { _ in
                self.note("read \(number)")
                number == 500 ? done.fulfill() : read(number + 1)
            })
        }

        _ = postbox.transaction(changing: []) { _ in self.held.wait() }.start()
        _ = postbox.transaction(changing: []) { _ in self.note("first write") }.start()
        _ = postbox.transaction(changing: []) { _ in self.note("second write") }.start()
        read(1)
        held.signal()

        wait(for: [done], timeout: 30)
        XCTAssertLessThan(try XCTUnwrap(seen.with { $0.firstIndex(of: "second write") }), 10)
    }

    func testTheFirstHistoryHasTheEarlierChangesOfItsChat() throws {
        for named in [Set([saved]), nil] {
            XCTAssertEqual(try firstHistory(after: named) { transaction in
                self.store([self.message(4, date: 40)], in: transaction)
            }, [1, 2, 7, 3, 4])
            XCTAssertEqual(try firstHistory(after: named) { transaction in
                transaction.deleteMessages([self.message(3, date: 30).index!.id], forEachMedia: nil)
            }, [1, 2, 7])
            XCTAssertEqual(try firstHistory(after: named) { transaction in
                let moved = self.message(7, date: 50, isSending: true)
                transaction.updateMessage(moved.index!.id) { _ in .update(moved) }
            }, [1, 2, 3, 7])
        }
    }

    func testReceivedUpdatesNameTheChatsTheyChange() {
        let state = AuthorizedAccountState.State(pts: 1, qts: 1, date: 1, seq: 1)
        let start = AccountInitialState(state: state, peerIds: [], peerIdsRequiringLocalChatState: [], channelStates: [:], peerChatInfos: [:],
                                        locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: [])
        var received = AccountMutableState(initialState: start, initialPeers: [:], initialReferencedReplyMessageIds: ReferencedReplyMessageIds(),
                                           initialReferencedGeneralMessageIds: [], initialStoredMessages: [], initialStoredStories: [:],
                                           initialReadInboxMaxIds: [:], storedMessagesByPeerIdAndTimestamp: [:], initialSentScheduledMessageIds: [])
        func named(delivered: [Int64: PeerId] = [:]) -> Set<PeerId>? {
            AccountFinalState(state: received, shouldPoll: false, incomplete: false, discard: false).changedChats(possiblyDelivered: delivered)
        }

        XCTAssertEqual(named(), [])
        received.addMessages([message(4, date: 40)], location: .UpperHistoryBlock)
        XCTAssertEqual(named(), [saved])
        XCTAssertEqual(named(delivered: [1: other]), [saved, other])
        received.deleteMessages([MessageId(peerId: other, namespace: Namespaces.Message.Cloud, id: 1)])
        XCTAssertEqual(named(), [saved, other])
        received.deleteMessagesWithGlobalIds([1])
        XCTAssertNil(named(), "a deletion by number alone can be in any chat")
    }

    private func firstHistory(after named: Set<PeerId>?, _ change: @escaping (Transaction) -> Void) throws -> [Int32] {
        let postbox = try XCTUnwrap(testPostbox(root.appendingPathComponent(UUID().uuidString)))
        _ = awaited(postbox.transaction { transaction in
            self.store([1, 2, 3].map { self.message($0, date: $0 * 10) } + [self.message(7, date: 25, isSending: true)], in: transaction)
        })
        let unrelated = Atomic(value: false)
        _ = postbox.transaction(changing: [other]) { _ in Thread.sleep(forTimeInterval: 0.08) }.start()
        _ = postbox.transaction(changing: named, change).start()
        _ = postbox.transaction(changing: [other]) { _ in _ = unrelated.swap(true) }.start()
        let first = postbox.first(history(of: .peer(peerId: saved, threadId: nil), in: postbox), of: saved)
        let shown = awaited(first |> map { view in
            XCTAssertFalse(unrelated.with { $0 })
            return view.0.entries.map { $0.message.id.id }
        })
        return try XCTUnwrap(shown)
    }

    private func store(_ messages: [StoreMessage], in transaction: Transaction) {
        _ = transaction.addMessages(messages, location: .Random)
        transaction.closeHistoryRange(peerId: saved, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max - 1)
    }

    private func message(_ number: Int32, date: Int32, isSending: Bool = false) -> StoreMessage {
        let namespace = isSending ? Namespaces.Message.Local : Namespaces.Message.Cloud
        return StoreMessage(id: MessageId(peerId: saved, namespace: namespace, id: number), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                            threadId: nil, timestamp: date, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil,
                            text: "", attributes: [], media: [])
    }
}
