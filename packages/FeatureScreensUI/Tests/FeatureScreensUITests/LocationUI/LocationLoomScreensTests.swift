import CoreLocation
import LoomCore
import MapKit
import SwiftSignalKit
import XCTest
@testable import FeatureScreensUI

final class LocationLoomScreensTests: XCTestCase {
    func testNavigationRequestPreservesLocationAndMapsEachFailure() {
        let location = CLLocation(latitude: 37, longitude: -122)
        var delivered: CLLocation?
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

    func testPickerHelpersPlacemarkAndMapFocus() {
        let coord = CLLocationCoordinate2D(latitude: 37.7955, longitude: -122.3937), rec = coord.loomValue
        XCTAssertEqual(rec, .record(["latitude": .double(37.7955), "longitude": .double(-122.3937)]))
        XCTAssertEqual(CLLocationCoordinate2D(loomValue: rec), coord)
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
