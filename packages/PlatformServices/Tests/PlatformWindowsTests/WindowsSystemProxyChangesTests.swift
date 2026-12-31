import CallSoundFixtures
import Foundation
import PlatformServices
import PlatformWindows
import XCTest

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
}
