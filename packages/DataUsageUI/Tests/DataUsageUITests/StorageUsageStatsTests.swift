import SwiftSignalKit
import TelegramCore
import XCTest
@testable import DataUsageUI

final class StorageUsageStatsTests: XCTestCase {
    private let first = EngineMessage.Id(peerId: EnginePeer.Id(1), namespace: 0, id: 1), another = EngineMessage.Id(peerId: EnginePeer.Id(1), namespace: 0, id: 2), second = EngineMessage.Id(peerId: EnginePeer.Id(2), namespace: 0, id: 1)

    private func selecting(_ messages: Set<EngineMessage.Id>) -> StorageUsageSnapshot {
        var snapshot = StorageUsageSnapshot()
        (snapshot.editing, snapshot.selectedPeers, snapshot.selectedMessages) = (true, Set(messages.map(\.peerId)), messages)
        return snapshot
    }

    func testClearingOneFilePreservesSelectedChatsAndRemainingFiles() {
        let unchecked = EngineMessage.Id(peerId: first.peerId, namespace: 0, id: 3)
        var snapshot = selecting([first, another, second])
        for message in [first, unchecked] {
            snapshot.clearMessage(message)
            XCTAssertEqual(snapshot.selectedPeers, [first.peerId, second.peerId])
            XCTAssertEqual(snapshot.selectedMessages, [another, second])
        }
        XCTAssertEqual(snapshot.ignoreMsgIds, [first, unchecked])
    }

    func testClearingSelectedChatsHidesOnlyThoseWithoutKeptFiles() {
        var snapshot = selecting([first, second])

        snapshot.clearSelection(removed: [first, second], kept: [another])

        XCTAssertEqual(snapshot.ignorePeerIds, [second.peerId])
        XCTAssertEqual(snapshot.ignoreMsgIds, [first, second])
        XCTAssertEqual(snapshot.selectedPeers, [])
        XCTAssertEqual(snapshot.selectedMessages, [])
        XCTAssertFalse(snapshot.editing)
    }

    func testClearingOneChatRemovesOnlyItsSelectionBeforeStatsReload() {
        var snapshot = selecting([first, another, second])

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
