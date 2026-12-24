import XCTest
@testable import SpeechRoutingCore

final class SpeechModelPolicyTests: XCTestCase {
    func testExplicitDownloadRequiresConnectivity() {
        XCTAssertFalse(SpeechModelPolicy.allowsDownload(connected: false, wifi: false, autoDownload: true, replacingInstalled: false, explicit: true))
        XCTAssertTrue(SpeechModelPolicy.allowsDownload(connected: true, wifi: false, autoDownload: false, replacingInstalled: true, explicit: true))
    }

    func testAutomaticDownloadAndUpdatePolicy() {
        for wifi in [false, true] {
            for enabled in [false, true] {
                XCTAssertEqual(SpeechModelPolicy.allowsDownload(connected: true, wifi: wifi, autoDownload: enabled, replacingInstalled: false, explicit: false), enabled)
                XCTAssertEqual(SpeechModelPolicy.allowsDownload(connected: true, wifi: wifi, autoDownload: enabled, replacingInstalled: true, explicit: false), wifi && enabled)
            }
        }
    }

    func testRefreshCooldownAndAvailabilityIntervals() {
        XCTAssertFalse(SpeechModelPolicy.shouldRefresh(elapsedSinceAttempt: 59, elapsedInProcess: nil, cachedAge: .infinity, available: false, appUpdated: true, requested: true))
        XCTAssertTrue(SpeechModelPolicy.shouldRefresh(elapsedSinceAttempt: 60, elapsedInProcess: 0, cachedAge: 0, available: true, appUpdated: false, requested: true))
        for available in [false, true] {
            let interval: TimeInterval = available ? 86_400 : 3_600
            XCTAssertFalse(SpeechModelPolicy.shouldRefresh(elapsedSinceAttempt: nil, elapsedInProcess: nil, cachedAge: interval - 1, available: available, appUpdated: false, requested: false))
            XCTAssertTrue(SpeechModelPolicy.shouldRefresh(elapsedSinceAttempt: nil, elapsedInProcess: nil, cachedAge: interval, available: available, appUpdated: false, requested: false))
            XCTAssertFalse(SpeechModelPolicy.shouldRefresh(elapsedSinceAttempt: nil, elapsedInProcess: interval - 1, cachedAge: .infinity, available: available, appUpdated: true, requested: false))
            XCTAssertTrue(SpeechModelPolicy.shouldRefresh(elapsedSinceAttempt: nil, elapsedInProcess: interval, cachedAge: 0, available: available, appUpdated: false, requested: false))
        }
        XCTAssertTrue(SpeechModelPolicy.shouldRefresh(elapsedSinceAttempt: nil, elapsedInProcess: nil, cachedAge: 0, available: true, appUpdated: true, requested: false))
    }
}
