import MapKit
import XCTest
@testable import PlatformMac

final class MacMapViewTests: XCTestCase {
    private final class FixedUserLocation: MKUserLocation {
        private let fixed: CLLocation?
        init(_ location: CLLocation?) { fixed = location; super.init() }
        override var location: CLLocation? { fixed }
    }

    private func makeMap(size: CGSize = CGSize(width: 360, height: 440)) throws -> (map: LocationPickerMap, native: MKMapView) {
        let map = try XCTUnwrap(MacPlatform.makePlatformServices().makeMapView(accessibilityLabel: "Map") as? LocationPickerMap)
        map.host.frame = CGRect(origin: .zero, size: size)
        return (map, try XCTUnwrap(map.host as? MKMapView))
    }

    func testThePickerMapKeepsItsNativeSetup() throws {
        let (map, native) = try makeMap()
        XCTAssertTrue(native.isZoomEnabled && native.isScrollEnabled && native.wantsLayer)
        XCTAssertFalse(native.showsZoomControls || native.showsUserLocation)
        XCTAssertEqual(native.accessibilityLabel(), "Map")
        XCTAssertTrue(native.delegate === map)
        for (style, type) in [(.satellite, .satellite), (.hybrid, .hybrid), (.standard, .standard)] as [(PlatformMapStyle, MKMapType)] {
            map.style = style
            XCTAssertEqual(native.mapType, type)
            XCTAssertEqual(map.style, style)
        }
    }

    func testFocusCentersTheCoordinate() throws {
        let (map, native) = try makeMap()
        map.focus(try XCTUnwrap(PlatformCoordinate(latitude: 48.2, longitude: 16.37)), span: 0.005, animated: false)
        XCTAssertEqual(native.region.center.latitude, 48.2, accuracy: 0.0005)
        XCTAssertEqual(native.region.center.longitude, 16.37, accuracy: 0.0005)
        let center = try XCTUnwrap(map.coordinate(at: CGPoint(x: 180, y: 220)))
        XCTAssertEqual(center.latitude, 48.2, accuracy: 0.0005)
        XCTAssertEqual(center.longitude, 16.37, accuracy: 0.0005)
    }

    func testFocusWithoutACoordinateFollowsTheUserLocation() throws {
        let (map, native) = try makeMap()
        map.focus(nil, span: 0.005, animated: false)
        XCTAssertEqual(native.region.center.latitude, native.userLocation.coordinate.latitude, accuracy: 0.0005)
        XCTAssertEqual(native.region.center.longitude, native.userLocation.coordinate.longitude, accuracy: 0.0005)
    }

    func testAZoomBeforeLayoutKeepsTheCamera() throws {
        let (map, native) = try makeMap(size: .zero)
        let altitude = native.camera.altitude
        map.zoom(by: 2)
        XCTAssertEqual(native.camera.altitude, altitude)
    }

    func testLayoutIsReportedWhileTheFrameIsBeingSet() throws {
        let (map, _) = try makeMap(size: .zero)
        var sizes: [CGSize] = []
        let observation = map.host.observeLayout { [weak map] in sizes.append(map?.host.bounds.size ?? .zero) }
        map.host.frame = CGRect(x: 0, y: 0, width: 360, height: 440)
        XCTAssertEqual(sizes, [CGSize(width: 360, height: 440)])
        observation.cancel()
        map.host.frame = CGRect(x: 0, y: 0, width: 360, height: 390)
        XCTAssertEqual(sizes.count, 1)
    }

    func testDelegateCallbacksBecomePlatformEvents() throws {
        let (map, native) = try makeMap()
        var events: [PlatformMapEvent] = []
        map.onEvent = { events.append($0) }
        let location = CLLocation(coordinate: CLLocationCoordinate2D(latitude: 10, longitude: 20), altitude: 0, horizontalAccuracy: 30, verticalAccuracy: -1, timestamp: Date(timeIntervalSince1970: 1))
        map.mapView(native, didUpdate: FixedUserLocation(nil))
        map.mapView(native, didUpdate: FixedUserLocation(location))
        map.mapView(native, regionWillChangeAnimated: false)
        map.mapView(native, regionDidChangeAnimated: true)
        map.mapView(native, didFailToLocateUserWithError: MKError(.unknown))
        for code in [CLError.locationUnknown, .network, .deferredFailed, .denied] { map.mapView(native, didFailToLocateUserWithError: CLError(code)) }
        XCTAssertEqual(events, [.userLocation(try XCTUnwrap(PlatformLocationFix(location))), .regionWillChange, .regionDidChange, .locationDenied])
    }

    func testReleasingTheMapStopsShowingTheUserLocation() throws {
        var held: LocationPickerMap?
        var native: MKMapView?
        try autoreleasepool {
            let made = try makeMap()
            (held, native) = (made.map, made.native)
        }
        held?.showsUserLocation = true
        XCTAssertEqual(native?.showsUserLocation, true)
        autoreleasepool { held = nil }
        XCTAssertEqual(native?.showsUserLocation, false)
        XCTAssertNil(native?.delegate)
    }

    func testDisplayPropertiesAndCornerRadiusMask() throws {
        let (map, native) = try makeMap()
        map.showsZoomControls = true
        map.showsBuildings = false
        map.showsPitchControl = true
        map.accessibilityLabel = "Venue"
        map.isDark = true
        XCTAssertTrue(native.showsZoomControls)
        XCTAssertFalse(map.showsBuildings)
        if #available(macOS 11.0, *) { XCTAssertTrue(native.showsPitchControl) }
        XCTAssertEqual(native.accessibilityLabel(), "Venue")
        if #available(macOS 10.14, *) {
            XCTAssertEqual(native.appearance?.name, .darkAqua)
        } else {
            XCTAssertEqual(native.appearance?.name, .vibrantDark)
        }
        map.isDark = false
        XCTAssertEqual(native.appearance?.name, .aqua)

        map.cornerRadius = 12
        XCTAssertEqual(native.layer?.mask?.cornerRadius, 12)
        XCTAssertEqual(native.layer?.mask?.frame, native.bounds)
        native.frame = CGRect(x: 0, y: 0, width: 200, height: 150)
        XCTAssertEqual(native.layer?.mask?.frame, native.bounds)
        map.cornerRadius = 0
        XCTAssertNil(native.layer?.mask)
    }

    func testPinStylesAndActivation() throws {
        let (map, native) = try makeMap()
        var events: [PlatformMapEvent] = []
        map.onEvent = { events.append($0) }
        let coord = try XCTUnwrap(PlatformCoordinate(latitude: 25.2, longitude: 55.3))
        map.setPin(coordinate: coord, style: .standard(image: nil, accessibilityLabel: "Location"))
        let annotation = try XCTUnwrap(native.annotations.first { $0 is MKPointAnnotation })
        let view = try XCTUnwrap(map.mapView(native, viewFor: annotation) as? MacMapPinView)
        XCTAssertTrue(view.isAccessibilityElement())
        XCTAssertEqual(view.accessibilityRole(), .button)
        XCTAssertEqual(view.accessibilityLabel(), "Location")
        XCTAssertTrue(view.accessibilityPerformPress())
        XCTAssertEqual(events, [.pinActivated])
        XCTAssertNil(map.mapView(native, viewFor: native.userLocation))

        map.setPin(coordinate: coord, style: .liveAvatar(image: nil, accessibilityLabel: "Live"))
        let liveView = try XCTUnwrap(map.mapView(native, viewFor: annotation) as? MacMapPinView)
        XCTAssertEqual(liveView.accessibilityLabel(), "Live")
        XCTAssertTrue(liveView.accessibilityPerformPress())
        XCTAssertEqual(events, [.pinActivated, .pinActivated])

        map.setPin(coordinate: coord, style: .standard(image: nil, accessibilityLabel: nil))
        let passiveView = try XCTUnwrap(map.mapView(native, viewFor: annotation) as? MacMapPinView)
        XCTAssertNotEqual(passiveView.accessibilityRole(), .button)

        map.setPin(coordinate: nil, style: .standard(image: nil, accessibilityLabel: nil))
        XCTAssertTrue(native.annotations.filter { $0 is MKPointAnnotation }.isEmpty)
    }

    func testUserDragEventEmitsUserDragged() throws {
        _ = NSApplication.shared
        let (map, native) = try makeMap()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 440), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(native)
        defer { window.close() }
        var events: [PlatformMapEvent] = []
        map.onEvent = { events.append($0) }
        let drag = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDragged, location: CGPoint(x: 100, y: 100), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        map.handleRegionWillChange(event: drag)
        let outside = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDragged, location: CGPoint(x: 500, y: 500), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        map.handleRegionWillChange(event: outside)
        map.handleRegionWillChange(event: nil)
        XCTAssertEqual(events, [.regionWillChange, .userDragged, .regionWillChange, .regionWillChange])
    }
}
