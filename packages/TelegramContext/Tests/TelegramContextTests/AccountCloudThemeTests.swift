import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramContext

final class AccountCloudThemeTests: XCTestCase {
    private func theme(_ id: Int64, _ title: String) -> TelegramTheme {
        TelegramTheme(id: id, accessHash: 0, slug: "theme\(id)", emoticon: nil, title: title, file: nil, settings: nil, isCreator: true, isDefault: false, installCount: nil)
    }

    func testRenameAndReplacementReachLaterReaders() {
        Queue.mainQueue().sync {
            let cache = AccountCloudThemes()
            let updates = ValuePipe<[TelegramTheme]>()
            cache.observe(updates.signal())
            func current() -> [TelegramTheme]? {
                var result: [TelegramTheme]?
                let token = (cache.get() |> take(1)).start(next: { result = $0 })
                token.dispose()
                return result
            }
            let original = theme(1, "Moon")
            let renamed = theme(1, "Night")
            let replacement = theme(2, "Day")
            updates.putNext([original])
            XCTAssertEqual(current(), [original])
            updates.putNext([renamed])
            XCTAssertEqual(current(), [renamed])
            updates.putNext([replacement])
            XCTAssertEqual(current(), [replacement])
        }
    }

    func testReorderingIsVisibleAndEqualReplaysAreSuppressed() {
        Queue.mainQueue().sync {
            let cache = AccountCloudThemes()
            let updates = ValuePipe<[TelegramTheme]>()
            cache.observe(updates.signal())
            var received: [[Int64]] = []
            let token = cache.get().start(next: { received.append($0.map(\.id)) })
            defer { token.dispose() }
            updates.putNext([])
            updates.putNext([theme(1, "Moon"), theme(2, "Day")])
            updates.putNext([theme(1, "Moon"), theme(2, "Day")])
            updates.putNext([theme(2, "Day"), theme(1, "Moon")])
            updates.putNext([])
            updates.putNext([])
            XCTAssertEqual(received, [[], [1, 2], [2, 1], []])
        }
    }

    func testClosingAccountDropsAQueuedUpdateAndStopsSource() {
        let drained = expectation(description: "main queue drained")
        let cache = AccountCloudThemes()
        let updates = ValuePipe<[TelegramTheme]>()
        var stopped = false
        cache.observe(updates.signal() |> afterDisposed { stopped = true })
        let original = theme(1, "Moon")
        let other = theme(2, "Day")
        var delivered: [[Int64]] = []
        var token: Disposable?
        defer { token?.dispose() }
        Queue.mainQueue().sync {
            updates.putNext([original])
            token = cache.get().start(next: { values in
                XCTAssertTrue(Thread.isMainThread)
                delivered.append(values.map(\.id))
            })
            let sent = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                updates.putNext([other])
                sent.signal()
            }
            XCTAssertEqual(sent.wait(timeout: .now() + 5), .success)
            cache.clear()
            XCTAssertTrue(stopped)
            updates.putNext([other])
            DispatchQueue.main.async { drained.fulfill() }
        }
        wait(for: [drained], timeout: 5)
        XCTAssertEqual(delivered, [[1], []])
    }

    func testReleasesOldSnapshotAndDetachesWhenOwnerGoesAway() {
        let source = ValuePipe<[TelegramTheme]>()
        var stopped = false
        var cache: AccountCloudThemes? = AccountCloudThemes()
        cache?.observe(source.signal() |> afterDisposed { stopped = true })
        weak var first: TelegramTheme?
        do {
            let value = theme(1, "Moon")
            first = value
            source.putNext([value])
        }
        XCTAssertNotNil(first)
        source.putNext([theme(2, "Day")])
        XCTAssertNil(first)
        cache = nil
        XCTAssertTrue(stopped)
    }

    func testReplacementAndCleanupDisposeEachSourceOnce() {
        let cache = AccountCloudThemes()
        let first = ValuePipe<[TelegramTheme]>()
        let second = ValuePipe<[TelegramTheme]>()
        var stopped: [Int] = []
        cache.observe(first.signal() |> afterDisposed { stopped.append(1) })
        cache.observe(second.signal() |> afterDisposed { stopped.append(2) })
        XCTAssertEqual(stopped, [1])
        cache.clear()
        cache.clear()
        XCTAssertEqual(stopped, [1, 2])
    }

    func testReplacingSourceDuringItsFirstValueKeepsTheReplacement() {
        Queue.mainQueue().sync {
            let cache = AccountCloudThemes()
            let replacement = ValuePipe<[TelegramTheme]>()
            var stopped: [Int] = []
            var titles: [String] = []
            let reader = cache.get().start(next: { values in
                titles.append(contentsOf: values.map(\.title))
                if values.first?.title == "First" {
                    cache.observe(replacement.signal() |> afterDisposed { stopped.append(2) })
                }
            })
            defer { reader.dispose() }
            cache.observe(Signal { subscriber in
                subscriber.putNext([self.theme(1, "First")])
                subscriber.putNext([self.theme(1, "Stale")])
                return ActionDisposable { stopped.append(1) }
            })
            XCTAssertEqual(stopped, [1])
            replacement.putNext([theme(2, "Current")])
            XCTAssertEqual(titles, ["First", "Current"])
            cache.clear()
            XCTAssertEqual(stopped, [1, 2])
        }
    }

    func testClosedAccountDoesNotStartANewSource() {
        let cache = AccountCloudThemes()
        cache.clear()
        var started = 0
        cache.observe(Signal { _ in
            started += 1
            return EmptyDisposable
        })
        XCTAssertEqual(started, 0)
    }

    func testAccountCachesWaitForTheFirstReaderToAllocateObserverStorage() {
        let count = 128
        var caches: [AccountCloudThemes] = []
        caches.reserveCapacity(count)
        #if os(macOS)
        var before = malloc_statistics_t()
        var after = malloc_statistics_t()
        malloc_zone_statistics(nil, &before)
        #endif
        for _ in 0..<count {
            caches.append(AccountCloudThemes())
        }
        #if os(macOS)
        malloc_zone_statistics(nil, &after)
        XCTAssertLessThan(Int(after.blocks_in_use) - Int(before.blocks_in_use), count * 4)
        #endif
        weak var first = caches.first
        caches.removeAll()
        XCTAssertNil(first)
    }

    func testReadersShareTheCachedThemesAndDetachIndependently() {
        Queue.mainQueue().sync {
            let cache = AccountCloudThemes()
            let updates = ValuePipe<[TelegramTheme]>()
            cache.observe(updates.signal())
            updates.putNext([theme(1, "Moon")])
            let count = 128
            var calls = 0
            let receive: ([TelegramTheme]) -> Void = { _ in calls += 1 }
            var readers: [Disposable] = []
            readers.reserveCapacity(count)
            #if os(macOS)
            var before = malloc_statistics_t()
            var after = malloc_statistics_t()
            malloc_zone_statistics(nil, &before)
            #endif
            for _ in 0..<count {
                readers.append(cache.get().start(next: receive))
            }
            #if os(macOS)
            malloc_zone_statistics(nil, &after)
            #endif
            XCTAssertEqual(calls, count)
            #if os(macOS)
            XCTAssertLessThan(Int(after.blocks_in_use) - Int(before.blocks_in_use), count * 7)
            #endif
            readers.prefix(count / 2).forEach { $0.dispose() }
            updates.putNext([theme(2, "Day")])
            XCTAssertEqual(calls, count + count / 2)
            readers.suffix(count / 2).forEach { $0.dispose() }
            cache.clear()
            XCTAssertEqual(calls, count + count / 2)
        }
    }

    func testBackgroundReaderReplaysOnMainAndCanCancelBeforeRegistration() {
        let cache = AccountCloudThemes()
        let updates = ValuePipe<[TelegramTheme]>()
        cache.observe(updates.signal())
        let replayed = expectation(description: "replayed on main")
        let reader = MetaDisposable()
        defer { reader.dispose() }
        Queue.mainQueue().sync {
            let ready = DispatchSemaphore(value: 0)
            let signal = cache.get()
            DispatchQueue.global().async {
                signal.start(next: { _ in XCTFail("Cancelled reader received themes") }).dispose()
                reader.set(signal.start(next: { values in
                    XCTAssertTrue(Thread.isMainThread)
                    XCTAssertEqual(values.map(\.title), ["Night"])
                    replayed.fulfill()
                }))
                ready.signal()
            }
            XCTAssertEqual(ready.wait(timeout: .now() + 5), .success)
            updates.putNext([theme(1, "Day")])
            updates.putNext([theme(2, "Night")])
        }
        wait(for: [replayed], timeout: 5)
    }

    func testNestedRenameCannotRestoreAnOlderTitleForTheNextReader() {
        Queue.mainQueue().sync {
            let cache = AccountCloudThemes()
            let updates = ValuePipe<[TelegramTheme]>()
            cache.observe(updates.signal())
            let renamed = theme(1, "Night")
            let first = cache.get().start(next: { values in
                if values.first?.title == "Moon" {
                    updates.putNext([renamed])
                }
            })
            defer { first.dispose() }
            var titles: [String] = []
            let second = cache.get().start(next: { titles.append(contentsOf: $0.map(\.title)) })
            defer { second.dispose() }
            updates.putNext([theme(1, "Moon")])
            XCTAssertEqual(titles, ["Night"])
        }
    }

    func testQueuedUpdatesStayOrderedWhenMainOvertakesAnEarlierDelivery() {
        let drained = expectation(description: "queued deliveries drained")
        let cache = AccountCloudThemes()
        let updates = ValuePipe<[TelegramTheme]>()
        cache.observe(updates.signal())
        let earlier = theme(1, "Moon")
        let current = theme(1, "Day")
        let renamed = theme(1, "Night")
        var titles: [String] = []
        var token: Disposable?
        defer { token?.dispose() }
        Queue.mainQueue().sync {
            token = cache.get().start(next: { titles.append(contentsOf: $0.map(\.title)) })
            let sent = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                updates.putNext([earlier])
                sent.signal()
            }
            XCTAssertEqual(sent.wait(timeout: .now() + 5), .success)
            updates.putNext([current])
            DispatchQueue.global().async {
                updates.putNext([renamed])
                updates.putNext([earlier])
                DispatchQueue.main.async { drained.fulfill() }
            }
        }
        wait(for: [drained], timeout: 5)
        XCTAssertEqual(titles, ["Day", "Night", "Moon"])
    }

    func testCleanupFromFirstCallbackCannotRestoreThemesForAnotherReader() {
        Queue.mainQueue().sync {
            let cache = AccountCloudThemes()
            let updates = ValuePipe<[TelegramTheme]>()
            cache.observe(updates.signal())
            let first = cache.get().start(next: { values in
                if !values.isEmpty {
                    cache.clear()
                }
            })
            var delivered: [[Int64]] = []
            let second = cache.get().start(next: { delivered.append($0.map(\.id)) })
            updates.putNext([theme(1, "Moon")])
            let late = cache.get().start(next: { delivered.append($0.map(\.id)) })
            first.dispose()
            second.dispose()
            late.dispose()
            XCTAssertEqual(delivered, [[], []])
        }
    }
}
