import XCTest
import SwiftSignalKit
import TelegramCore
@testable import DataUsageUI

final class CacheStorageEnforcementTests: XCTestCase {
    private func settings(timeout: Int32, gigabytes: Int32) -> CacheStorageSettings {
        var value = CacheStorageSettings.defaultSettings
        value.defaultCacheStorageTimeout = timeout
        value.defaultCacheStorageLimitGigabytes = gigabytes
        return value
    }

    func testEverySettingsChangeReachesTheCleanerAndRescansAlternateTheShortLivedTimeout() {
        let settings = ValuePromise(self.settings(timeout: Int32.max, gigabytes: Int32.max), ignoreRepeated: false)
        let rescans = ValuePromise(0, ignoreRepeated: false)
        var received: [CacheStorageLimits] = []
        let disposable = CacheStorageEnforcement.limits(settings: settings.get(), rescans: rescans.get()).start(next: { received.append($0) })
        defer { disposable.dispose() }

        XCTAssertEqual(received, [CacheStorageLimits(general: Int32.max, shortLived: 3600, gigabytes: Int32.max)])

        settings.set(self.settings(timeout: Int32.max, gigabytes: 16))
        XCTAssertEqual(received.last, CacheStorageLimits(general: Int32.max, shortLived: 3600, gigabytes: 16))

        settings.set(self.settings(timeout: Int32.max, gigabytes: 16))
        XCTAssertEqual(received.count, 2)

        rescans.set(1)
        XCTAssertEqual(received.last, CacheStorageLimits(general: Int32.max, shortLived: 3599, gigabytes: 16))
        rescans.set(2)
        XCTAssertEqual(received.last, CacheStorageLimits(general: Int32.max, shortLived: 3600, gigabytes: 16))

        settings.set(self.settings(timeout: 7 * 86400, gigabytes: 5))
        XCTAssertEqual(received.last, CacheStorageLimits(general: 7 * 86400, shortLived: 3600, gigabytes: 5))
        XCTAssertEqual(received.count, 5)
    }

    func testRescansTickOnTheInterval() {
        let ticks = expectation(description: "two rescans after the first value")
        var values: [Int] = []
        let lock = NSLock()
        let disposable = CacheStorageEnforcement.rescans(every: 0.05, queue: Queue()).start(next: { value in
            lock.lock()
            values.append(value)
            let count = values.count
            lock.unlock()
            if count == 3 {
                ticks.fulfill()
            }
        })
        wait(for: [ticks], timeout: 5)
        disposable.dispose()
        lock.lock()
        XCTAssertEqual(Array(values.prefix(3)), [0, 1, 2])
        lock.unlock()
    }
}
