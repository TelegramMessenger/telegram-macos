import MapKit
import XCTest
@testable import PlatformMac

final class MacPreviewMapTests: XCTestCase {
    private let place = PlatformCoordinate(latitude: 25.2, longitude: 55.3)!

    private func makeMap(pitch: Bool = false, buildings: Bool = true) throws -> (map: LocationPreviewMap, native: MKMapView) {
        let map = try XCTUnwrap(MacPlatform.makePlatformServices().makePreviewMap(showsPitchControl: pitch, showsBuildings: buildings) as? LocationPreviewMap)
        map.host.frame = CGRect(x: 0, y: 0, width: 380, height: 330)
        return (map, try XCTUnwrap(map.host as? MKMapView))
    }

    private func pinView(_ map: LocationPreviewMap, _ native: MKMapView) throws -> LocationPinAnnotationView {
        let pin = try XCTUnwrap(native.annotations.first { $0 is MacMapPin })
        return try XCTUnwrap(native.delegate?.mapView?(native, viewFor: pin) as? LocationPinAnnotationView)
    }

    private func image() throws -> PlatformImage {
        try XCTUnwrap(PlatformImage(width: 2, height: 2, pixels: PlatformPixels(premultipliedRGBA: Data(repeating: 255, count: 16))).flatMap(\.cgImage).map { PlatformImage($0) })
    }

    func testThePreviewKeepsItsNativeSetup() throws {
        let (map, native) = try makeMap()
        XCTAssertTrue(native.showsZoomControls && native.showsUserLocation && native.showsBuildings)
        let plain = MKMapView()
        plain.showsBuildings = false
        XCTAssertEqual(try makeMap(buildings: false).native.showsBuildings, plain.showsBuildings)
        XCTAssertTrue(native.delegate === map)
        XCTAssertNil(native.layer?.mask)
        if #available(macOS 11.0, *) {
            XCTAssertFalse(native.showsPitchControl)
            XCTAssertTrue(try makeMap(pitch: true).native.showsPitchControl)
        }
        map.setAccessibilityLabel("Location")
        XCTAssertEqual(native.accessibilityLabel(), "Location")
        map.setAppearance(isDark: true)
        XCTAssertEqual(native.appearance?.name, .darkAqua)
        map.setAppearance(isDark: false)
        XCTAssertEqual(native.appearance?.name, .aqua)
    }

    func testCornersFollowTheMapSize() throws {
        let (map, native) = try makeMap()
        map.roundCorners(20)
        let mask = try XCTUnwrap(native.layer?.mask as? CAShapeLayer)
        XCTAssertEqual(mask.path, CGPath(roundedRect: native.bounds, cornerWidth: 20, cornerHeight: 20, transform: nil))
        map.host.frame.size.height = 200
        map.roundCorners(0)
        XCTAssertTrue(native.layer?.mask === mask)
        XCTAssertEqual(mask.frame, native.bounds)
        XCTAssertEqual(mask.path, CGPath(roundedRect: native.bounds, cornerWidth: 0, cornerHeight: 0, transform: nil))
    }

    func testAPinIsAButtonOnlyWhenItCanBePressed() throws {
        let (map, native) = try makeMap(), icon = try image()
        var presses = 0
        map.setPin(PlatformMapPin(.icon(icon), accessibilityLabel: "Pin") { presses += 1 }, at: place)
        let view = try pinView(map, native)
        XCTAssertTrue(view.layer?.sublayers?.first?.contents as AnyObject? === icon.cgImage)
        XCTAssertTrue(view.isAccessibilityElement())
        XCTAssertEqual(view.accessibilityRole(), .button)
        XCTAssertEqual(view.accessibilityLabel(), "Pin")
        XCTAssertTrue(view.accessibilityPerformPress())
        XCTAssertEqual(presses, 1)
        XCTAssertNil(map.mapView(native, viewFor: native.userLocation))

        map.setPin(PlatformMapPin(.icon(icon)), at: place)
        XCTAssertEqual(native.annotations.filter { $0 is MacMapPin }.count, 1)
        XCTAssertNotEqual(try pinView(map, native).accessibilityLabel(), "Pin")
    }

    func testAPressCountsOnlyWhenItEndsOnThePin() throws {
        let (map, native) = try makeMap(), window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 400), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        var presses = 0
        map.setPin(PlatformMapPin(.icon(try image())) { presses += 1 }, at: place)
        let view = try pinView(map, native)
        window.contentView?.addSubview(view)
        view.frame.origin = NSPoint(x: 100, y: 100)
        func event(_ type: NSEvent.EventType, _ x: CGFloat) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 130), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        view.mouseUp(with: try event(.leftMouseUp, 130))
        view.mouseDown(with: try event(.leftMouseDown, 130))
        view.mouseUp(with: try event(.leftMouseUp, 300))
        XCTAssertEqual(presses, 0)
        view.mouseDown(with: try event(.leftMouseDown, 130))
        view.mouseUp(with: try event(.leftMouseUp, 110))
        XCTAssertEqual(presses, 1)
    }

    func testANewAvatarRequestCancelsTheOneBefore() throws {
        let (map, native) = try makeMap(), picture = try image()
        var requests: [(PlatformImage?) -> Void] = [], cancelled = 0
        let pin = PlatformMapPin(.avatar { scale, show in
            XCTAssertGreaterThan(scale, 0)
            requests.append(show)
            return PlatformBlockObservation { cancelled += 1 }
        })
        map.setPin(pin, at: place)
        let view = try pinView(map, native), before = requests.count
        XCTAssertGreaterThan(before, 0)
        XCTAssertEqual(cancelled, before - 1)
        requests.last?(picture)
        XCTAssertTrue(view.layer?.sublayers?.last?.contents as AnyObject? === picture.cgImage)
        view.annotation = MacMapPin(PlatformMapPin(.avatar(nil)), at: place)
        XCTAssertEqual(requests.count, before)
        XCTAssertNotNil(view.layer?.sublayers?.last?.contents)
        view.annotation = MacMapPin(pin, at: place)
        XCTAssertEqual(cancelled, before)
    }
}
