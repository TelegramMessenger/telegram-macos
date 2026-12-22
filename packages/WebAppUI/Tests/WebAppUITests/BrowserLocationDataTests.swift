import Foundation
import PlatformServices
import XCTest
@testable import WebAppUI

final class BrowserLocationDataTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_000)

    func testEveryKnownMeasurementReachesThePage() throws {
        let fix = try XCTUnwrap(PlatformLocationFix(latitude: 50.5, longitude: -30.25, accuracy: 25, altitude: -4, altitudeAccuracy: 3, course: 90, courseAccuracy: 5, speed: 1.5, speedAccuracy: 0.5, date: date))
        XCTAssertEqual(BrowserLocationAction.locationData(fix) as NSDictionary, [
            "available": true, "latitude": 50.5, "longitude": -30.25, "horizontal_accuracy": 25.0, "altitude": -4.0, "vertical_accuracy": 3.0,
            "course": 90.0, "course_accuracy": 5.0, "speed": 1.5, "speed_accuracy": 0.5,
        ])
    }

    func testUnknownMeasurementsAreNull() throws {
        let fix = try XCTUnwrap(PlatformLocationFix(latitude: 1, longitude: 2, accuracy: 0, date: date))
        XCTAssertEqual(BrowserLocationAction.locationData(fix) as NSDictionary, [
            "available": true, "latitude": 1.0, "longitude": 2.0, "horizontal_accuracy": 0.0, "altitude": NSNull(), "vertical_accuracy": NSNull(),
            "course": NSNull(), "course_accuracy": NSNull(), "speed": NSNull(), "speed_accuracy": NSNull(),
        ])
    }
}
