import Foundation
import PlatformServices
import PlatformTestSupport
import XCTest

final class DesktopNotificationRunTests: XCTestCase {
    private final class Center: DesktopNotifications {
        let log = Locked<[String]>([])
        private let pause: TimeInterval

        init(pause: TimeInterval = 0, quitTimeout: TimeInterval = 1, isolate: ((@escaping () -> Void) -> Void)? = { $0() }) {
            self.pause = pause
            super.init(label: "run", isolate: isolate, deliver: { $0() }, quitTimeout: quitTimeout)
        }

        override func removeEarlierRuns() { log.add("earlier") }
        override func removeShown() {
            if pause > 0 { Thread.sleep(forTimeInterval: pause) }
            log.add("shown")
        }
    }

    func testQuitWaitsForRemovalAndStopsWhenTheServiceHangs() {
        let unused = Center()
        var released: Center? = Center(), hangs = false
        weak var gone = released
        released?.setCategories([])
        released = nil
        XCTAssertNil(gone)
        do {
            let hung = Center(quitTimeout: 0.05, isolate: { if !hangs { $0() } })
            for _ in 0 ..< 2 { hung.setCategories([]) }
            hangs = true
            let start = ProcessInfo.processInfo.systemUptime
            NotificationCenter.default.post(name: Platform.current.application.notification(.willTerminate), object: nil)
            XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 0.9)
            XCTAssertEqual(hung.log.value, ["earlier"])
        }
        let center = Center(pause: 0.05, isolate: nil), started = expectation(description: "started")
        center.setCategories([])
        center.delivered { _ in started.fulfill() }
        wait(for: [started], timeout: 10)
        NotificationCenter.default.post(name: Platform.current.application.notification(.willTerminate), object: nil)
        XCTAssertEqual(center.log.value, ["earlier", "shown"])
        XCTAssertEqual(unused.log.value, [])
    }
}
