import Foundation
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramContext

final class MemoryPressureMonitorTests: XCTestCase {
    private final class Shortage: PlatformMemoryPressure {
        private(set) var report: ((PlatformMemoryPressureLevel) -> Void)?

        func observe(on queue: DispatchQueue, _ handler: @escaping (PlatformMemoryPressureLevel) -> Void) -> PlatformObservation {
            report = handler
            return PlatformBlockObservation { self.report = nil }
        }
    }

    private final class Databases: SharedAccountCore {
        var called: (String) -> Void = { _ in }
        override func clearDatabaseMemoryCaches() { called("clear databases") }
        override func releaseDatabaseMemory(keepingPrimary: Bool = false) { called(keepingPrimary ? "release other accounts" : "release databases") }
    }

    private final class Clock {
        private var timers: [(time: Double, id: Int, action: () -> Void)] = [], now = 0.0, count = 0

        func schedule(after delay: Double, _ action: @escaping () -> Void) -> Disposable {
            count += 1
            let id = count
            timers.append((now + delay, id, action))
            return ActionDisposable { [weak self] in self?.timers.removeAll { $0.id == id } }
        }

        func advance(_ seconds: Double) {
            let end = now + seconds
            while let next = timers.filter({ $0.time <= end }).min(by: { ($0.time, $0.id) < ($1.time, $1.id) }) {
                timers.removeAll { $0.id == next.id }
                now = next.time
                next.action()
            }
            now = end
        }
    }

    private let shortage = Shortage(), clock = Clock()
    private var isActive = true, isOnScreen = true, calls: [String] = [], folder = URL(fileURLWithPath: "/")
    private var databases: Databases!, monitor: MemoryPressureMonitor?

    override class func setUp() {
        let logs = NSTemporaryDirectory() + "memory-pressure-tests-log", logger = Logger(rootPath: logs, basePath: logs)
        (logger.logToFile, logger.logToConsole) = (false, false)
        Logger.setSharedLogger(logger)
        initializeAccountManagement()
    }

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        databases = Databases(accountManager: AccountManager(basePath: folder.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true,
                                                             accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {})))
        databases.called = { [unowned self] in calls.append($0) }
        monitor = MemoryPressureMonitor(accounts: { [databases] in databases }, pressure: shortage, isActive: { [unowned self] in isActive }, isOnScreen: { [unowned self] in isOnScreen }, schedule: clock.schedule,
                                        trim: { [unowned self] in calls.append("trim"); return 0 }, purge: { [unowned self] in calls.append("purge") }, releaseUnused: { [unowned self] in calls.append("release unused") }, restore: { [unowned self] in calls.append("restore") })
    }

    override func tearDown() {
        monitor = nil
        let opened = expectation(description: "Account manager opened")
        let request = databases.accountManager.transaction { _ in () }.start(completed: { opened.fulfill() })
        wait(for: [opened], timeout: 10)
        request.dispose()
        try? FileManager.default.removeItem(at: folder)
    }

    private func post(_ event: PlatformApplicationEvent) {
        NotificationCenter.default.post(name: Platform.current.application.notification(event), object: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }

    private func setActive(_ active: Bool) {
        isActive = active
        post(active ? .didBecomeActive : .didResignActive)
    }

    private func calls(after seconds: Double) -> [String] {
        clock.advance(seconds)
        defer { calls = [] }
        return calls.filter { $0 != "release other accounts" }
    }

    func testEveryShortageEmptiesTheCaches() {
        shortage.report?(.warning)
        XCTAssertEqual(calls(after: 0), ["purge", "clear databases", "trim"])
        shortage.report?(.critical)
        XCTAssertEqual(calls(after: 0), ["purge", "clear databases", "trim"])
    }

    func testTheDatabasesAreReleasedTwentySecondsAfterTheAppBecomesInactive() {
        setActive(false)
        XCTAssertEqual(calls(after: 19), [])
        XCTAssertEqual(calls(after: 1), ["release databases"])
        XCTAssertEqual(calls(after: 600), ["trim"])
        setActive(true)
        XCTAssertEqual(calls(after: 600), ["restore"])
    }

    func testAShortAbsenceReleasesNothing() {
        setActive(false)
        XCTAssertEqual(calls(after: 19), [])
        setActive(true)
        XCTAssertEqual(calls(after: 600), ["restore"])
    }

    func testAnAppThatNobodySeesReleasesItsCachesOnceUntilItIsShownAgain() {
        for _ in 0 ..< 2 {
            isOnScreen = false
            setActive(false)
            XCTAssertEqual(calls(after: 179), ["release databases", "trim"])
            XCTAssertEqual(calls(after: 1), ["release unused", "clear databases"])
            post(.didChangeOcclusionState)
            XCTAssertEqual(calls(after: 3600), ["trim"])
            isOnScreen = true
            post(.didUnhide)
        }
        setActive(true)
        XCTAssertEqual(calls(after: 3600), ["restore"])
    }

    func testOnlyAWindowThatStaysMinimizedReleasesTheCaches() {
        setActive(false)
        XCTAssertEqual(calls(after: 60), ["release databases", "trim"])
        for _ in 0 ..< 2 {
            isOnScreen = false
            post(.windowDidMiniaturize)
            XCTAssertEqual(calls(after: 179), [])
            isOnScreen = true
            post(.windowDidDeminiaturize)
        }
        XCTAssertEqual(calls(after: 600), [])
        isOnScreen = false
        post(.windowDidMiniaturize)
        XCTAssertEqual(calls(after: 180), ["release unused", "clear databases"])
    }

    func testTheOtherAccountsAreReleasedEveryTwoMinutes() {
        for (seconds, count) in [(29.0, 0), (1, 1), (119, 1), (1, 2), (240, 4)] {
            clock.advance(seconds)
            XCTAssertEqual(calls, Array(repeating: "release other accounts", count: count))
        }
    }

    func testNothingIsReleasedAfterTheMonitorIsGone() {
        isOnScreen = false
        setActive(false)
        monitor = nil
        XCTAssertNil(shortage.report)
        setActive(true)
        clock.advance(3600)
        XCTAssertEqual(calls, [])
    }
}
