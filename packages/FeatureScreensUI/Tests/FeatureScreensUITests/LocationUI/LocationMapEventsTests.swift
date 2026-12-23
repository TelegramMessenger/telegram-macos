import LoomCore
import MapKit
import PlatformMac
import XCTest
@testable import FeatureScreensUI

final class LocationMapEventsTests: XCTestCase {
    func testVenuePinsReportPressesAndTheUserPosition() throws {
        var reported: [Value] = []
        let venue: Value = .record(["latitude": .double(25.2), "longitude": .double(55.3)])
        let map = try XCTUnwrap(LocationMapView(venue: venue) { reported.append($0) })
        XCTAssertNil(LocationMapView(venue: .record(["latitude": .double(200), "longitude": .double(0)])) { _ in })
        let pin = try XCTUnwrap(map.map.annotations.first { $0 is MKPointAnnotation })
        let view = try XCTUnwrap(map.map.delegate?.mapView?(map.map, viewFor: pin) as? LocationPinAnnotationView)
        XCTAssertTrue(view.accessibilityPerformPress())
        map.events.userMoved?(CLLocation(latitude: 1, longitude: 2))
        XCTAssertEqual(reported, ["pin", .record(["latitude": .double(1), "longitude": .double(2)])])
        XCTAssertNil(map.map.delegate?.mapView?(map.map, viewFor: map.map.userLocation))
    }

    func testMapEventsStopWithTheirOwner() throws {
        weak var events: MacMapEvents?
        try autoreleasepool {
            let map = try XCTUnwrap(LocationMapView(venue: .record(["latitude": .double(1), "longitude": .double(1)])) { _ in })
            events = map.events
            XCTAssertNotNil(map.map.delegate)
        }
        XCTAssertNil(events)
    }
}
