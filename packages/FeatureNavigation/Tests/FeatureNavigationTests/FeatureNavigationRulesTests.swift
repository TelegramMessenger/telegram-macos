import Foundation
import XCTest
import FeatureNavigation
import PlatformServices
import SwiftSignalKit

final class FeatureNavigationRulesTests: XCTestCase {
    func testLocationRequestUsesThePlatformAndMapsEachFailure() throws {
        let previous = Platform.current
        defer { Platform.install(previous) }
        Platform.install(Platform.headless(windows: HeadlessWindows()))
        let location = try XCTUnwrap(Platform.current.location as? HeadlessLocation)
        func request() -> UserLocationRequestResult? {
            var delivered: UserLocationRequestResult?
            let done = expectation(description: "location")
            let disposable = requestUserLocation().start(next: { delivered = $0 }, completed: { done.fulfill() })
            wait(for: [done], timeout: 5)
            disposable.dispose()
            return delivered
        }
        for (error, expected) in [(.disabled, .disabled), (.restricted, .restricted), (.denied, .denied), (.unavailable, .wifiRequired)] as [(PlatformLocationError, UserLocationRequestResult)] {
            location.result = .failure(error)
            XCTAssertEqual(request(), expected)
        }
        let fix = try XCTUnwrap(PlatformLocationFix(latitude: 50, longitude: 30, accuracy: 25, date: Date(timeIntervalSince1970: 1_000)))
        location.result = .success(fix)
        XCTAssertEqual(request(), .success(fix))
        XCTAssertFalse(FeatureNavigationHooks.hasFeatureModal(.premiumBoarding, nil))
        XCTAssertFalse(FeatureNavigationHooks.hasFeatureModal(.previewSender, nil))
    }
}
