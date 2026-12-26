import InputDataUI
import LoomSignalBridge
import LoomCore
import LoomTelegram
import LoomUI
import PlatformServices
import SwiftSignalKit
import XCTest
@testable import FeatureScreensUI

final class LocationLoomScreensTests: XCTestCase {
    func testTheVenueMapFillsItsModalUnderItsButtonsAndTheModalFitsTheWindow() throws {
        FeatureScreensTestTheme.install()
        let environment = LoomUIEnvironment {
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.libraries = LoomLibraries(LoomTelegramLibraries.declarations)
            return context
        }
        for (window, expected) in [(CGSize(width: 900, height: 900), CGSize(width: 420, height: 560)), (CGSize(width: 400, height: 550), CGSize(width: 400, height: 420))] {
            let map = LoomHostView(), media: LoomNativeControlFactory = { _, _ in LoomViewSlot(map) }
            let host = FeatureTestWindow(window)
            let controller = try XCTUnwrap(LoomScreens.modal("location.preview", environment: environment, account: FeatureTestAccountContext(), state: ["venue": ["latitude": 51.5, "longitude": -0.12, "title": "Square", "address": "London"]], native: ["media": media]))
            let modal = LoomDocumentModal(controller: controller, for: host, animated: false, isOverlay: false, animationType: .bottomToCenter)
            modal.show()
            XCTAssertEqual(modal.size, expected)
            let view = try XCTUnwrap(controller.screen.loomView)
            view.updateNow()
            XCTAssertEqual(view.element(id: "map")?.frame, CGRect(origin: .zero, size: expected))
            XCTAssertEqual(view.element(id: "open-maps")?.frame.maxY, expected.height - 44)
            func hit(_ point: CGPoint) -> LoomPlatformView? { view.hitTest(view.convert(point, to: view.superview)) }
            for id in ["close", "map_data", "locate", "open-maps"] {
                let frame = view.rect(of: try XCTUnwrap(view.element(id: id)))
                XCTAssertTrue(hit(CGPoint(x: frame.midX, y: frame.midY)) === view, id)
            }
            XCTAssertTrue(hit(CGPoint(x: expected.width / 2, y: expected.height / 2)) === map)
            modal.dismiss(.noneDelayed(duration: 0))
        }
    }

    func testPickerHelpersAndPlacemark() throws {
        let coord = try XCTUnwrap(PlatformCoordinate(latitude: 37.7955, longitude: -122.3937)), rec = coord.loomValue
        XCTAssertEqual(rec, .record(["latitude": .double(37.7955), "longitude": .double(-122.3937)]))
        XCTAssertEqual(PlatformCoordinate(loomValue: rec), coord)
        XCTAssertEqual(PlatformCoordinate(loomValue: ["latitude": 37.7955, "longitude": -122.3937, "title": "Pier", "address": .null]), coord)
        for invalid: Value in [.record(["latitude": .double(0), "longitude": .double(181)]), .record(["latitude": .double(91), "longitude": .double(0)]), .null] {
            XCTAssertNil(PlatformCoordinate(loomValue: invalid))
        }
        XCTAssertEqual([SelectLocationDestination.chat, .business(nil), .select, .story(nil)].map(\.loomName), ["chat", "business", "select", "story"])
        let full = ReverseGeocodedPlacemark(street: "1 Main St", city: "Town", country: "Land", countryCode: "LD", state: "ST")
        XCTAssertEqual(full.fullAddress, "1 Main St, Town, Land")
        XCTAssertEqual(ReverseGeocodedPlacemark(street: nil, city: "Town", country: nil, countryCode: nil, state: nil).fullAddress, "Town")
        XCTAssertEqual(ReverseGeocodedPlacemark(street: nil, city: nil, country: nil, countryCode: nil, state: nil).fullAddress, "")
    }
}
