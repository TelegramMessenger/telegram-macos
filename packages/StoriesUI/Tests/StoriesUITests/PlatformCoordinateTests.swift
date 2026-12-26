import PlatformServices
import XCTest

final class PlatformCoordinateTests: XCTestCase {
    func testPlatformCoordinateRejectsInvalidValuesAndMeasuresDistance() throws {
        XCTAssertNil(PlatformCoordinate(latitude: 90.1, longitude: 0))
        XCTAssertNil(PlatformCoordinate(latitude: 0, longitude: -180.1))
        let moscow = try XCTUnwrap(PlatformCoordinate(latitude: 55.7558, longitude: 37.6173))
        let nearby = try XCTUnwrap(PlatformCoordinate(latitude: 55.7568, longitude: 37.6183))
        XCTAssertGreaterThan(moscow.distance(to: nearby), 0)
        XCTAssertLessThan(moscow.distance(to: nearby), 200)
    }
}
