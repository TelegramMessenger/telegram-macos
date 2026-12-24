import XCTest
@testable import PlatformServices

final class PlatformHeadlessInjectionTests: XCTestCase {
    private final class Geocoder: PlatformGeocoder {
        func place(at coordinate: PlatformCoordinate, completion: @escaping (PlatformPlace?) -> Void) -> PlatformObservation {
            completion(PlatformPlace(street: "Road", city: nil, country: nil, countryCode: nil, state: nil))
            return PlatformBlockObservation {}
        }

        func coordinate(of address: String, completion: @escaping (PlatformCoordinate?) -> Void) -> PlatformObservation {
            completion(PlatformCoordinate(latitude: 1, longitude: 2))
            return PlatformBlockObservation {}
        }
    }

    private final class Sharing: PlatformSharing {
        var shared: [PlatformShareItem] = []

        func showPicker(items: [PlatformShareItem], relativeTo rectInWindow: CGRect, in window: AnyObject, preferredEdge: PlatformRectEdge, completion: ((Bool) -> Void)?) {
            shared += items
            completion?(true)
        }
    }

    private final class Glass: PlatformGlassFactory {
        var available: Bool { true }
        var enabled = true
        var blurEnabled = true
        func makeSurface(_ style: PlatformGlassStyle) -> PlatformGlassSurface? { nil }
        func makeGroup(flipped: Bool, spacing: CGFloat) -> PlatformGlassGroup? { nil }
        func beginRecording() {}
        func endRecording() {}
    }

    func testTheHeadlessPlatformAnswersNothingByDefault() {
        let platform = Platform.headless()
        var coordinate: PlatformCoordinate?, place: PlatformPlace?, shared: Bool?
        _ = platform.geocoder.coordinate(of: "Road") { coordinate = $0 }
        _ = platform.geocoder.place(at: PlatformCoordinate(latitude: 1, longitude: 2)!) { place = $0 }
        platform.sharing.showPicker(items: [.text("a")], relativeTo: .zero, in: NSObject(), preferredEdge: .maxY) { shared = $0 }
        XCTAssertNil(coordinate)
        XCTAssertNil(place)
        XCTAssertEqual(shared, false)
        XCTAssertFalse(platform.glass.available)
    }

    func testGeocoderSharingAndGlassGivenToTheHeadlessPlatformAreTheOnesItAnswersWith() {
        let geocoder = Geocoder(), sharing = Sharing(), glass = Glass()
        let platform = Platform.headless(geocoder: geocoder, sharing: sharing, glass: glass)
        XCTAssertTrue(platform.geocoder === geocoder)
        XCTAssertTrue(platform.sharing === sharing)
        XCTAssertTrue(platform.glass === glass)
        var coordinate: PlatformCoordinate?, shared: Bool?
        _ = platform.geocoder.coordinate(of: "Road") { coordinate = $0 }
        platform.sharing.showPicker(items: [.text("a")], relativeTo: .zero, in: NSObject(), preferredEdge: .maxY) { shared = $0 }
        XCTAssertEqual(coordinate, PlatformCoordinate(latitude: 1, longitude: 2))
        XCTAssertEqual(shared, true)
        XCTAssertEqual(sharing.shared.count, 1)
        XCTAssertTrue(platform.glass.available)
    }

    func testEachGivenServiceReplacesOnlyItsOwn() {
        let geocoder = Geocoder()
        let platform = Platform.headless(geocoder: geocoder)
        XCTAssertTrue(platform.geocoder === geocoder)
        XCTAssertFalse(platform.glass.available)
        var shared: Bool?
        platform.sharing.showPicker(items: [.text("a")], relativeTo: .zero, in: NSObject(), preferredEdge: .maxY) { shared = $0 }
        XCTAssertEqual(shared, false)
    }
}
