import Foundation
import TelegramIconsTheme
import XCTest

private final class Picture {}
private typealias Theme = ThemeIconStore<Picture>

final class TelegramIconsThemeTests: XCTestCase {
    func testEveryIconResolvesOnceOnFirstUse() {
        var calls: [Theme.Key: Int] = [:]
        var made: [Theme.Key: Picture] = [:]
        let theme = Theme(scale: 2) { key, _ in
            calls[key, default: 0] += 1
            made[key] = Picture()
            return made[key]!
        }
        XCTAssertTrue(calls.isEmpty)
        for key in Theme.Key.allCases {
            let first = theme[key]
            XCTAssertTrue(first === made[key])
            XCTAssertTrue(theme[key] === first)
        }
        XCTAssertEqual(calls.count, Theme.Key.allCases.count)
        XCTAssertTrue(calls.values.allSatisfy { $0 == 1 })
    }

    func testChangingScaleKeepsTheOriginalCacheAndResolver() {
        var scales: [CGFloat] = []
        let original = Theme(scale: 1) { _, scale in
            scales.append(scale)
            return Picture()
        }
        let back = original[.chatNavigationBack]
        let retina = original.atScale(2)
        XCTAssertIdentical(original.atScale(1), original)
        XCTAssertEqual(scales, [1])
        let larger = retina[.chatNavigationBack]
        XCTAssertFalse(larger === back)
        XCTAssertIdentical(retina.atScale(2)[.chatNavigationBack], larger)
        XCTAssertIdentical(original[.chatNavigationBack], back)
        XCTAssertEqual(scales, [1, 2])
    }

    func testAnIconMayReadAnotherIconWhileItResolves() {
        var theme: Theme!
        theme = Theme(scale: 1) { key, _ in key == .chatSearchCancel ? theme[.chatSearch] : Picture() }
        XCTAssertTrue(theme[.chatSearchCancel] === theme[.chatSearch])
    }

    func testConcurrentFirstReadsAgreeOnOneImage() {
        let readers = 8
        let together = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var waiting = 0
        var seen: [Picture] = []
        let theme = Theme(scale: 2) { _, _ in
            lock.lock()
            waiting += 1
            if waiting == 2 { (0 ..< readers).forEach { _ in together.signal() } }
            lock.unlock()
            _ = together.wait(timeout: .now() + 5)
            return Picture()
        }
        let group = DispatchGroup()
        for _ in 0 ..< readers {
            group.enter()
            Thread.detachNewThread {
                let image = theme[.generalCheck]
                lock.lock()
                seen.append(image)
                lock.unlock()
                group.leave()
            }
        }
        group.wait()
        XCTAssertGreaterThan(waiting, 1)
        XCTAssertEqual(seen.count, readers)
        XCTAssertTrue(seen.allSatisfy { $0 === theme[.generalCheck] })
    }
}
