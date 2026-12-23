import CoreLocation
import LoomCore
import MapKit
import PlatformServices
import SwiftSignalKit
import XCTest
@testable import FeatureScreensUI

final class LocationLoomScreensTests: XCTestCase {
    func testNavigationRequestPreservesLocationAndMapsEachFailure() throws {
        let location = try XCTUnwrap(PlatformLocationFix(latitude: 37, longitude: -122, accuracy: 10, date: Date()))
        var delivered: PlatformLocationFix?
        LocationNavigation.navigationResults(from: .single(.success(location))).start(next: { if case let .success(loc) = $0 { delivered = loc } }).dispose()
        XCTAssertEqual(delivered, location)

        for failure: UserLocationError in [.restricted, .notDetermined, .denied, .wifiRequired, .disabled] {
            var emitted = false
            LocationNavigation.navigationResults(from: .fail(failure)).start(next: { result in
                emitted = true
                switch (failure, result) {
                case (.restricted, .restricted), (.notDetermined, .notDetermined), (.denied, .denied), (.wifiRequired, .wifiRequired), (.disabled, .disabled): break
                default: XCTFail("Unexpected navigation result for \(failure)")
                }
            }).dispose()
            XCTAssertTrue(emitted)
        }
    }

    func testALocationRequestUsesThePlatformAndMapsEachFailure() throws {
        let previous = Platform.current
        defer { Platform.install(previous) }
        Platform.install(Platform.headless(windows: HeadlessWindows()))
        let location = try XCTUnwrap(Platform.current.location as? HeadlessLocation)
        func request() -> (location: PlatformLocationFix?, error: UserLocationError?) {
            var found: PlatformLocationFix?, failure: UserLocationError?
            let ended = expectation(description: "ended")
            let request = requestUserLocation().start(next: { if case let .success(value) = $0 { found = value } }, error: { failure = $0; ended.fulfill() }, completed: { ended.fulfill() })
            wait(for: [ended], timeout: 5)
            request.dispose()
            return (found, failure)
        }
        for (error, expected) in [(.disabled, .disabled), (.restricted, .restricted), (.denied, .denied), (.unavailable, .wifiRequired)] as [(PlatformLocationError, UserLocationError)] {
            location.result = .failure(error)
            XCTAssertEqual(request().error, expected)
        }
        let fix = try XCTUnwrap(PlatformLocationFix(latitude: 50, longitude: 30, accuracy: 25, date: Date(timeIntervalSince1970: 1_000)))
        location.result = .success(fix)
        let answer = request()
        XCTAssertEqual(answer.location, fix)
        XCTAssertNil(answer.error)
    }

    func testPickerHelpersPlacemarkAndMapFocus() {
        let coord = CLLocationCoordinate2D(latitude: 37.7955, longitude: -122.3937), rec = coord.loomValue
        XCTAssertEqual(rec, .record(["latitude": .double(37.7955), "longitude": .double(-122.3937)]))
        XCTAssertEqual(CLLocationCoordinate2D(loomValue: rec), coord)
        XCTAssertEqual(CLLocationCoordinate2D(loomValue: ["latitude": 37.7955, "longitude": -122.3937, "title": "Pier", "address": .null]), coord)
        for invalid: Value in [.record(["latitude": .double(0), "longitude": .double(181)]), .record(["latitude": .double(91), "longitude": .double(0)]), .null] {
            XCTAssertNil(CLLocationCoordinate2D(loomValue: invalid))
        }
        XCTAssertEqual([SelectLocationDestination.chat, .business(nil), .select, .story(nil)].map(\.loomName), ["chat", "business", "select", "story"])
        let full = ReverseGeocodedPlacemark(street: "1 Main St", city: "Town", country: "Land", countryCode: "LD", state: "ST")
        XCTAssertEqual(full.fullAddress, "1 Main St, Town, Land")
        XCTAssertEqual(ReverseGeocodedPlacemark(street: nil, city: "Town", country: nil, countryCode: nil, state: nil).fullAddress, "Town")
        XCTAssertEqual(ReverseGeocodedPlacemark(street: nil, city: nil, country: nil, countryCode: nil, state: nil).fullAddress, "")

        let map = MKMapView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        map.focus(CLLocationCoordinate2D(latitude: 10, longitude: 20))
        XCTAssertEqual(map.region.center.latitude, 10, accuracy: 0.01); XCTAssertEqual(map.region.center.longitude, 20, accuracy: 0.01)
    }
}
