import XCTest
import AppAnalytics
import InputDataUI
import LoomCore
import CoreLocation
import SwiftSignalKit
import TelegramContext
@testable import LocationUI

final class LocationLoomScreensTests: XCTestCase {
    private let screenIds = [
        "location.livepreview",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        AppActions.unregister(.locationConfirmSend)
        super.tearDown()
    }

    func testRegisterPopulatesLocationScreensWithBundledDocuments() throws {
        LocationLoomScreens.register()
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            XCTAssertTrue(entry.requiresAccount, id)
            XCTAssertNotNil(entry.makeConfiguration, id)
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
    }

    func testNavigationRequestPreservesLocationAndMapsEachFailure() {
        let location = CLLocation(latitude: 37, longitude: -122)
        let success = LocationNavigation.navigationResults(from: .single(.success(location)))
        var deliveredLocation: CLLocation?
        let successDisposable = success.start(next: { result in
            if case let .success(location) = result {
                deliveredLocation = location
            }
        })
        successDisposable.dispose()
        XCTAssertEqual(deliveredLocation, location)

        let failures: [UserLocationError] = [.restricted, .notDetermined, .denied, .wifiRequired, .disabled]
        for failure in failures {
            let signal = LocationNavigation.navigationResults(from: .fail(failure))
            var emitted = false
            let disposable = signal.start(next: { result in
                emitted = true
                switch (failure, result) {
                case (.restricted, .restricted), (.notDetermined, .notDetermined), (.denied, .denied), (.wifiRequired, .wifiRequired), (.disabled, .disabled):
                    break
                default:
                    XCTFail("Unexpected navigation result for \(failure)")
                }
            })
            disposable.dispose()
            XCTAssertTrue(emitted)
        }
    }

    func testLocationAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(any LocationChatInteraction, AnalyticsContext, () -> Void), Void>.locationConfirmSend.name, "location.confirmSend")
        XCTAssertFalse(AppActions.isRegistered(.locationConfirmSend))
        AppActions.register(.locationConfirmSend) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.locationConfirmSend))
        AppActions.unregister(.locationConfirmSend)
        XCTAssertFalse(AppActions.isRegistered(.locationConfirmSend))
    }
}
