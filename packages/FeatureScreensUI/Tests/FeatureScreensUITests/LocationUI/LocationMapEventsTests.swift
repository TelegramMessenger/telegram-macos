import AppKit
import LoomCore
import LoomUI
import PlatformServices
import XCTest
@testable import FeatureScreensUI

final class LocationMapEventsTests: XCTestCase {
    override func setUp() {
        super.setUp()
        FeatureScreensTestTheme.install()
    }

    private final class FakeMap: PlatformMapView {
        let surface = NSView()
        var host: PlatformHost { surface }
        var style = PlatformMapStyle.standard
        var showsUserLocation = false
        var showsZoomControls = false
        var showsBuildings = false
        var showsPitchControl = false
        var isDark = false
        var cornerRadius: CGFloat = 0
        var accessibilityLabel = ""
        var onEvent: ((PlatformMapEvent) -> Void)?
        var pin: (coordinate: PlatformCoordinate?, style: PlatformMapPin)?
        var focuses: [(coordinate: PlatformCoordinate?, span: Double, animated: Bool)] = []

        func focus(_ coordinate: PlatformCoordinate?, span: Double, animated: Bool) {
            focuses.append((coordinate, span, animated))
        }
        func zoom(by _: Double) {}
        func coordinate(at _: CGPoint) -> PlatformCoordinate? { nil }
        func setPin(coordinate: PlatformCoordinate?, style: PlatformMapPin) {
            pin = (coordinate, style)
        }
    }

    func testVenuePinsReportPressesAndTheUserPosition() throws {
        var reported: [Value] = []
        let fake = FakeMap()
        let venue: Value = .record(["latitude": .double(25.2), "longitude": .double(55.3)])
        let map = try XCTUnwrap(LocationMapView(venue: venue, map: fake) { reported.append($0) })
        XCTAssertNil(LocationMapView(venue: .record(["latitude": .double(200), "longitude": .double(0)]), map: fake) { _ in })
        XCTAssertEqual(fake.pin?.coordinate, PlatformCoordinate(latitude: 25.2, longitude: 55.3))
        if case let .standard(_, label)? = fake.pin?.style {
            XCTAssertNotNil(label)
        } else {
            XCTFail("Expected standard pin style")
        }
        XCTAssertTrue(fake.showsZoomControls)
        XCTAssertTrue(fake.showsUserLocation)
        XCTAssertTrue(fake.showsBuildings)
        fake.onEvent?(.pinActivated)
        fake.onEvent?(.userLocation(try XCTUnwrap(PlatformLocationFix(latitude: 1, longitude: 2, accuracy: 5, date: Date()))))
        withExtendedLifetime(map) {}
        XCTAssertEqual(reported, ["pin", .record(["latitude": .double(1), "longitude": .double(2)])])
    }

    func testMapEventsStopWithTheirOwner() throws {
        let fake = FakeMap()
        try autoreleasepool {
            let map = try XCTUnwrap(LocationMapView(venue: .record(["latitude": .double(1), "longitude": .double(1)]), map: fake) { _ in })
            XCTAssertNotNil(fake.onEvent)
            withExtendedLifetime(map) {}
        }
        XCTAssertNil(fake.onEvent)
    }
}
