import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import DataUsageUI

final class StorageUsageStatsTests: XCTestCase {
    func testClearingOneFilePreservesSelectedChatsAndRemainingFiles() {
        let first = MessageId(peerId: PeerId(1), namespace: 0, id: 1)
        let remaining = MessageId(peerId: first.peerId, namespace: 0, id: 2)
        let unchecked = MessageId(peerId: first.peerId, namespace: 0, id: 3)
        let second = MessageId(peerId: PeerId(2), namespace: 0, id: 1)
        var snapshot = StorageUsageSnapshot()
        snapshot.selectedPeers = [first.peerId, second.peerId]
        snapshot.selectedMessages = [first, remaining, second]

        snapshot.clearMessage(first)

        XCTAssertEqual(snapshot.selectedPeers, [first.peerId, second.peerId])
        XCTAssertEqual(snapshot.selectedMessages, [remaining, second])
        XCTAssertEqual(snapshot.ignoreMsgIds, [first])

        snapshot.clearMessage(unchecked)

        XCTAssertEqual(snapshot.selectedPeers, [first.peerId, second.peerId])
        XCTAssertEqual(snapshot.selectedMessages, [remaining, second])
        XCTAssertEqual(snapshot.ignoreMsgIds, [first, unchecked])
    }

    func testClearingSelectedChatsHidesOnlyThoseWithoutKeptFiles() {
        let cleared = MessageId(peerId: PeerId(1), namespace: 0, id: 1)
        let removed = MessageId(peerId: PeerId(2), namespace: 0, id: 1)
        let kept = MessageId(peerId: removed.peerId, namespace: 0, id: 2)
        var snapshot = StorageUsageSnapshot()
        snapshot.editing = true
        snapshot.selectedPeers = [cleared.peerId, removed.peerId]
        snapshot.selectedMessages = [cleared, removed]

        snapshot.clearSelection(removed: [cleared, removed], kept: [kept])

        XCTAssertEqual(snapshot.ignorePeerIds, [cleared.peerId])
        XCTAssertEqual(snapshot.ignoreMsgIds, [cleared, removed])
        XCTAssertEqual(snapshot.selectedPeers, [])
        XCTAssertEqual(snapshot.selectedMessages, [])
        XCTAssertFalse(snapshot.editing)
    }

    func testClearingOneChatRemovesOnlyItsSelectionBeforeStatsReload() {
        let first = MessageId(peerId: PeerId(1), namespace: 0, id: 1)
        let another = MessageId(peerId: first.peerId, namespace: 0, id: 2)
        let second = MessageId(peerId: PeerId(2), namespace: 0, id: 1)
        var snapshot = StorageUsageSnapshot()
        snapshot.selectedPeers = [first.peerId, second.peerId]
        snapshot.selectedMessages = [first, another, second]

        snapshot.clearPeer(first.peerId)

        XCTAssertEqual(snapshot.selectedPeers, [second.peerId])
        XCTAssertEqual(snapshot.selectedMessages, [second])
        XCTAssertEqual(snapshot.ignorePeerIds, [first.peerId])
    }

    func testClearingInOneScreenReloadsTheStatsOfEveryOpenScreen() {
        let changes = ValuePipe<Void>()
        var cacheSize = 600
        var allChats: [Int] = [], oneChat: [Int] = []
        let collect = { Signal<Int, NoError>.single(cacheSize) }
        let first = storageStats(changes: changes, collect: collect).start(next: { allChats.append($0) })
        let second = storageStats(changes: changes, collect: collect).start(next: { oneChat.append($0) })
        cacheSize = 100
        changes.putNext(())
        second.dispose()
        cacheSize = 0
        changes.putNext(())
        first.dispose()
        XCTAssertEqual(allChats, [600, 100, 0])
        XCTAssertEqual(oneChat, [600, 100])
    }

    func testMessagesLoadOnlyWhenTheStatsChange() {
        var snapshot = StorageUsageSnapshot()
        let states = Promise(snapshot)
        var loads = 0, results = 0
        func update(_ body: (inout StorageUsageSnapshot) -> Void) {
            body(&snapshot)
            states.set(.single(snapshot))
        }
        let loading = storageMessages(states: states.get()) { _ in
            loads += 1
            return .single([:])
        }.start(next: { messages in
            results += 1
            guard results < 10 else { return }
            update { $0.rawMessages = messages }
        })
        defer { loading.dispose() }
        XCTAssertEqual([loads, results], [0, 1])

        update { $0.stats = StorageUsageStats(categories: [:]) }
        XCTAssertEqual([loads, results], [1, 2])

        update { $0.editing = true }
        XCTAssertEqual([loads, results], [1, 2])

        update { $0.stats = StorageUsageStats(categories: [:]) }
        XCTAssertEqual([loads, results], [2, 3])

        update { $0.stats = nil }
        XCTAssertEqual([loads, results], [2, 4])
    }
}
