import SwiftSignalKit
import XCTest
@testable import TelegramCoreBackend

final class LoomStorageUsageStoreTests: XCTestCase {
    func testClearingInOneScreenReloadsTheStatsOfEveryOpenScreen() {
        let store = LoomStorageUsageStore()
        var cacheSize = 600
        var allChats: [Int] = [], oneChat: [Int] = []
        let collect = { Signal<Int, NoError>.single(cacheSize) }
        let first = LoomStorageUsageStore.stats(changes: store.statsChanges, collect: collect).start(next: { allChats.append($0) })
        let second = LoomStorageUsageStore.stats(changes: store.statsChanges, collect: collect).start(next: { oneChat.append($0) })
        cacheSize = 100
        store.statsChanges.putNext(())
        second.dispose()
        cacheSize = 0
        store.statsChanges.putNext(())
        first.dispose()
        XCTAssertEqual(allChats, [600, 100, 0])
        XCTAssertEqual(oneChat, [600, 100])
    }
}
