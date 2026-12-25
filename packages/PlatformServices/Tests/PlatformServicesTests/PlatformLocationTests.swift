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
