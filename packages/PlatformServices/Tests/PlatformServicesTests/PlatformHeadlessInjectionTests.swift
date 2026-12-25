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

    private final class CodeSigning: PlatformCodeSigning {
        var runningIdentity: PlatformCodeIdentity? { nil }
        func identity(ofBundleAt url: URL) -> PlatformCodeIdentity? { nil }
        func service(_ helper: IsolatedHelper, inBundleAt url: URL, signedAs identity: PlatformCodeIdentity) -> IsolatedService? { nil }
        func verify(_ signature: Data, of message: Data, algorithm: PlatformSignatureAlgorithm, certificate: Data) -> Bool { true }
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
        let geocoder = Geocoder(), sharing = Sharing(), glass = Glass(), codeSigning = CodeSigning()
        let platform = Platform.headless(geocoder: geocoder, sharing: sharing, glass: glass, codeSigning: codeSigning)
        XCTAssertTrue(platform.geocoder === geocoder)
        XCTAssertTrue(platform.sharing === sharing)
        XCTAssertTrue(platform.glass === glass)
        XCTAssertTrue(platform.codeSigning === codeSigning)
        XCTAssertTrue(platform.codeSigning.verify(Data([1]), of: Data([2]), algorithm: .ecdsaSHA256, certificate: Data([3])))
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

    func testTheInstalledSoundOutputAnswersOnAnyPlatformWithoutOneOfItsOwn() {
        let previous = Platform.current, output = HeadlessAudio(), own = HeadlessAudio()
        defer {
            Platform.installAudio(nil)
            Platform.install(previous)
        }
        Platform.install(Platform.headless())
        XCTAssertTrue(Platform.current.audio is UnavailableAudio)
        XCTAssertTrue(Platform.installAudio(output))
        XCTAssertTrue(Platform.current.audio === output)
        Platform.install(Platform.headless(audio: own))
        XCTAssertTrue(Platform.current.audio === own)
        XCTAssertFalse(Platform.installAudio(output))
        XCTAssertTrue(Platform.installAudio(nil))
        Platform.install(Platform.headless())
        XCTAssertTrue(Platform.current.audio is UnavailableAudio)
    }
}
