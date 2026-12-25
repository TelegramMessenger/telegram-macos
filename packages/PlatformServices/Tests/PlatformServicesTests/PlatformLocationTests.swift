import XCTest
@testable import PlatformServices

final class PlatformLocationTests: XCTestCase {
    func testCoordinatesOutsideTheGlobeAreRejected() {
        XCTAssertNil(PlatformCoordinate(latitude: 91, longitude: 0))
        XCTAssertNil(PlatformCoordinate(latitude: 0, longitude: -180.5))
        XCTAssertNil(PlatformCoordinate(latitude: .nan, longitude: 0))
        XCTAssertNotNil(PlatformCoordinate(latitude: -90, longitude: 180))
    }

    func testDistanceMatchesTheGreatCircle() throws {
        let moscow = try XCTUnwrap(PlatformCoordinate(latitude: 55.7558, longitude: 37.6173))
        let petersburg = try XCTUnwrap(PlatformCoordinate(latitude: 59.9343, longitude: 30.3351))
        XCTAssertEqual(moscow.distance(to: petersburg), 634_000, accuracy: 3_000)
        XCTAssertEqual(moscow.distance(to: moscow), 0, accuracy: 0.001)
    }

    @available(macOS 13, *)
    func testDistanceUnitsFollowTheRegionAndRoundAtTheMapBoundaries() {
        func short(_ meters: Double, _ region: String) -> String {
            PlatformDistance(meters: meters, locale: Locale(identifier: region))?.abbreviated ?? ""
        }
        XCTAssertEqual(short(3215, "ru_RU"), "3,2 km")
        XCTAssertEqual(short(3215, "en_US"), "2 mi")
        XCTAssertEqual(short(3215, "en_US@measure=metric"), "3.2 km")
        XCTAssertEqual(short(10.668, "en_US"), "40 ft")
        XCTAssertEqual(short(3.8, "en_CA"), "3 m")
        XCTAssertEqual(short(7.6, "en_CA"), "10 m")
        XCTAssertEqual(short(6, "en_GB"), "5 yd")
        XCTAssertEqual(short(125, "en_CA"), "150 m")
        XCTAssertEqual(short(1050, "en_CA"), "1.1 km")
        XCTAssertEqual(short(950.nextDown, "en_CA"), "900 m")
        XCTAssertEqual(short(950, "en_CA"), "1 km")
        XCTAssertEqual(short(289.56.nextDown, "en_US"), "900 ft")
        XCTAssertEqual(short(289.56, "en_US"), "0.2 mi")
        XCTAssertEqual(short(304.8.nextDown, "en_GB"), "330 yd")
        XCTAssertEqual(short(304.8, "en_GB"), "0.2 mi")
        XCTAssertEqual(short(12345, "en_CA"), "12 km")
        XCTAssertEqual(short(-0.0, "en_CA"), "0 m")
        XCTAssertFalse(short(.greatestFiniteMagnitude, "en_US").isEmpty)
        for meters in [-1, Double.nan, .infinity, -.infinity] {
            XCTAssertNil(PlatformDistance(meters: meters, locale: Locale(identifier: "en_US")))
        }
    }

    #if os(Linux) || os(Windows)
    func testLocationDistanceUsesFullLocalUnits() {
        func text(_ meters: Double, _ locale: String) -> String {
            PlatformDistance(meters: meters, locale: Locale(identifier: locale))?.formatted ?? ""
        }
        XCTAssertEqual(text(3215, "en_US"), "2 miles")
        XCTAssertEqual(text(3215, "en_GB"), "2 miles")
        XCTAssertEqual(text(3215, "en_CA"), "3.2 kilometres")
        XCTAssertEqual(text(3215, "en_US@measure=metric"), "3.2 kilometers")
        XCTAssertEqual(text(100, "en_US"), "350 feet")
        XCTAssertEqual(text(100, "en_GB"), "110 yards")
        XCTAssertEqual(text(0, "ru_RU"), "0 метров")
        XCTAssertEqual(text(1, "ru_RU"), "1 метр")
        XCTAssertEqual(text(3215, "ru_RU"), "3,2 километра")
        let platform = Platform.headless()
        XCTAssertEqual(platform.distanceString(meters: 3215), PlatformDistance(meters: 3215, locale: SystemLanguage.formats)?.formatted)
        XCTAssertFalse(platform.distanceString(meters: .greatestFiniteMagnitude).isEmpty)
        for meters in [-1, Double.nan, .infinity, -.infinity] {
            XCTAssertEqual(platform.distanceString(meters: meters), "")
        }
    }
    #endif

    func testHeadlessGeocoderAnswersNothing() {
        let platform = Platform.headless()
        var place: PlatformPlace? = PlatformPlace(street: nil, city: "x", country: nil, countryCode: nil, state: nil)
        var answered = false
        _ = platform.geocoder.place(at: PlatformCoordinate(latitude: 1, longitude: 2)!) { place = $0; answered = true }
        XCTAssertTrue(answered)
        XCTAssertNil(place)
        XCTAssertFalse(platform.biometricsAvailable)
        XCTAssertNil(platform.makeMapView(accessibilityLabel: ""))
        XCTAssertNil(platform.makePreviewMap(showsPitchControl: true, showsBuildings: true))
        XCTAssertFalse(platform.distanceString(meters: 1500).isEmpty)
    }

    private let date = Date(timeIntervalSince1970: 1_000)

    func testAPlaceMustBeOnTheGlobe() {
        for (latitude, longitude, accuracy) in [(90.1, 0, 1), (-90.1, 0, 1), (0, 180.1, 1), (0, -180.1, 1), (.nan, 0, 1), (0, .infinity, 1), (0, 0, -1), (0, 0, .nan), (0, 0, .infinity)] as [(Double, Double, Double)] {
            XCTAssertNil(PlatformLocationFix(latitude: latitude, longitude: longitude, accuracy: accuracy, date: date), "\(latitude) \(longitude) \(accuracy)")
        }
        XCTAssertNotNil(PlatformLocationFix(latitude: -90, longitude: 180, accuracy: 0, date: date))
    }

    func testUnknownMeasurementsAreLeftOut() throws {
        let fix = try XCTUnwrap(PlatformLocationFix(latitude: 1, longitude: 2, accuracy: 3, altitude: -4, altitudeAccuracy: -1, course: -1, courseAccuracy: 5, speed: .nan, speedAccuracy: 6, date: date))
        XCTAssertEqual(fix.altitude, -4)
        XCTAssertEqual([fix.altitudeAccuracy, fix.course, fix.courseAccuracy, fix.speed, fix.speedAccuracy], [nil, nil, nil, nil, nil])
        let moving = try XCTUnwrap(PlatformLocationFix(latitude: 1, longitude: 2, accuracy: 3, altitude: .infinity, course: 359.5, courseAccuracy: 5, speed: 0, speedAccuracy: 6, date: date))
        XCTAssertNil(moving.altitude)
        XCTAssertEqual([moving.course, moving.courseAccuracy, moving.speed, moving.speedAccuracy], [359.5, 5, 0, 6])
        XCTAssertNil(PlatformLocationFix(latitude: 1, longitude: 2, accuracy: 3, course: 360, date: date)?.course)
    }

    func testWithoutAProviderLocationIsDisabledAndCancellable() {
        let location = HeadlessLocation(), answered = expectation(description: "answered")
        var results: [Result<PlatformLocationFix, PlatformLocationError>] = []
        let cancelled = location.requestFix(accuracy: .street) { _ in XCTFail("cancelled") }
        let request = location.requestFix(accuracy: .street) {
            results.append($0)
            answered.fulfill()
        }
        cancelled.cancel()
        XCTAssertEqual(results, [])
        wait(for: [answered], timeout: 5)
        request.cancel()
        XCTAssertEqual(results, [.failure(.disabled)])
    }
}
