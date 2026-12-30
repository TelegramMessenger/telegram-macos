import CallSoundFixtures
import Foundation
import PlatformServices
@testable import PlatformWindows
import XCTest
#if os(Windows)
import WinSDK
#endif

private extension Shared where Value == Int {
    func add() { change { $0 += 1 } }
    func reaches(_ goal: Int, within seconds: TimeInterval) -> Bool { wait(seconds: seconds) { $0 >= goal } }
}

final class WindowsSystemProxyChangesTests: XCTestCase {
    private final class Host: WindowsSystemProxyHost, @unchecked Sendable {
        var settings = SystemProxySettings()
        private(set) var changed: (() -> Void)?

        func currentUserProxyConfig() -> SystemProxySettings? { settings }
        func autoProxy(for url: String, autoDetect: Bool, autoConfigURL: String?) -> WindowsWinHTTPProxyResult? { nil }
        func observeSettings(_ changed: @escaping () -> Void) -> PlatformObservation? {
            self.changed = changed
            return PlatformBlockObservation { [weak self] in self?.changed = nil }
        }
    }

    func testOnlySettingsThatDifferAreReported() throws {
        let host = Host(), proxy = WindowsSystemProxy(host: host), reports = Shared(0)
        let observation = try XCTUnwrap(proxy.observeSettings { reports.add() })
        host.changed?()
        XCTAssertFalse(reports.reaches(1, within: 0))
        host.settings = SystemProxySettings(proxy: "socks=127.0.0.1:1080")
        host.changed?()
        host.changed?()
        XCTAssertTrue(reports.reaches(1, within: 0))
        XCTAssertFalse(reports.reaches(2, within: 0))
        host.settings = SystemProxySettings()
        host.changed?()
        XCTAssertTrue(reports.reaches(2, within: 0))
        observation.cancel()
        XCTAssertNil(host.changed)
    }

    func testAChangeBeforeTheFirstNoticeIsNotLost() throws {
        let host = Host(), proxy = WindowsSystemProxy(host: host), reports = Shared(0)
        let observation = try XCTUnwrap(proxy.observeSettings { reports.add() })
        host.settings = SystemProxySettings(autoDetect: true)
        host.changed?()
        XCTAssertTrue(reports.reaches(1, within: 0))
        observation.cancel()
    }

    #if os(Windows)
    private func write(_ value: String, at path: String) {
        let units = Array(value.utf16) + [0]
        XCTAssertEqual(RegSetKeyValueW(HKEY_CURRENT_USER, Array(path.utf16) + [0], Array("Value".utf16) + [0], DWORD(REG_SZ), units, DWORD(units.count * 2)), ERROR_SUCCESS)
    }

    func testTheRegistryReportsAKeyAndTheKeysInsideUntilItIsCancelled() throws {
        let path = #"Software\TelegramRegistryWatchTests-"# + UUID().uuidString, notices = Shared(0)
        write("first", at: path)
        defer { RegDeleteTreeW(HKEY_CURRENT_USER, Array(path.utf16) + [0]) }
        let observation = try XCTUnwrap(WindowsRegistryWatch(path)).follow { notices.add() }
        XCTAssertTrue(notices.reaches(1, within: 10))
        write("second", at: path)
        XCTAssertTrue(notices.reaches(2, within: 10))
        write("inside", at: path + #"\Connections"#)
        XCTAssertTrue(notices.reaches(3, within: 10))
        Thread.sleep(forTimeInterval: 0.2)
        observation.cancel()
        Thread.sleep(forTimeInterval: 0.2)
        let late = Shared(0)
        let other = try XCTUnwrap(WindowsRegistryWatch(path)).follow { late.add() }
        XCTAssertTrue(late.reaches(1, within: 10))
        write("third", at: path)
        XCTAssertTrue(late.reaches(2, within: 10))
        XCTAssertFalse(notices.reaches(6, within: 0.2))
        other.cancel()
    }

    func testAMissingKeyIsNotFollowed() {
        XCTAssertNil(WindowsRegistryWatch(#"Software\TelegramRegistryWatchTests-missing"#))
    }

    func testTheWatchEndsWithItsObservation() throws {
        weak var watch: WindowsRegistryWatch?
        let notices = Shared(0)
        var observation: PlatformObservation?
        try {
            let made = try XCTUnwrap(WindowsRegistryWatch("Software"))
            watch = made
            observation = made.follow { notices.add() }
        }()
        XCTAssertTrue(notices.reaches(1, within: 10))
        XCTAssertNotNil(watch)
        observation?.cancel()
        observation = nil
        let limit = Date(timeIntervalSinceNow: 10)
        while watch != nil, Date() < limit { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertNil(watch)
    }

    func testTheSettingsOfThisUserAreFollowedAndReportNothingByThemselves() throws {
        let reports = Shared(0)
        let observation = try XCTUnwrap(WindowsSystemProxy.system.observeSettings { reports.add() })
        XCTAssertFalse(reports.reaches(1, within: 1))
        observation.cancel()
    }
    #endif
}
