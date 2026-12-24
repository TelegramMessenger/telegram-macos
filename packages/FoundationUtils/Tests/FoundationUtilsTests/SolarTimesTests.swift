@testable import FoundationUtils
import Foundation
import XCTest

final class SolarTimesTests: XCTestCase {
    func testHoursMatchTheOldSunriseCode() {
        let recorded: [(days: Int, latitude: Double, longitude: Double, rise: Double, set: Double)] = [
            (9855, 52.52, 13.405, 7.268085935, 14.929201887),
            (9669, 69.65, 18.96, -1.233714024, 22.766285976),
            (9852, 69.65, 18.96, 10.703325735, 10.703325735),
            (8826, -33.87, 151.21, -4.294915454, 8.549847640),
            (1, 0, 0, 5.993184058, 18.116982174),
            (13899, 64.15, -21.94, 10.736307675, 16.546725845),
            (-10956, 40.71, -74.01, 12.334727781, 21.653449248),
            (9576, 1.35, 103.82, -0.852163152, 11.260854468),
            (9763, -54.8, -68.3, 10.301449530, 22.548294987),
            (9317, 90, 0, 0.075097229, 24.075097229),
            (9136, -90, 180, -11.919333388, 12.080666612),
            (9795, 25.2, -179.99, 18.063298286, 29.402544253),
        ]
        for row in recorded {
            let hours = SolarTimes.hours(days: row.days, latitude: row.latitude, longitude: row.longitude)
            XCTAssertEqual(hours.rise, row.rise, accuracy: 1e-6, "\(row)")
            XCTAssertEqual(hours.set, row.set, accuracy: 1e-6, "\(row)")
        }
    }

    func testTheDayIsTheOneOfTheTimeZone() throws {
        let date = Date(timeIntervalSince1970: 1_798_063_200)
        let berlin = try XCTUnwrap(SolarTimes(date: date, timeZone: TimeZone(secondsFromGMT: 3600)!, latitude: 52.52, longitude: 13.405))
        let sydney = try XCTUnwrap(SolarTimes(date: date, timeZone: TimeZone(secondsFromGMT: 39600)!, latitude: 52.52, longitude: 13.405))
        XCTAssertEqual(berlin.sunrise.timeIntervalSince1970, 1_797_984_000 + SolarTimes.hours(days: 9854, latitude: 52.52, longitude: 13.405).rise * 3600, accuracy: 0.01)
        XCTAssertEqual(sydney.sunrise.timeIntervalSince(berlin.sunrise), 86_400, accuracy: 60)
        XCTAssertLessThan(berlin.sunrise, berlin.sunset)
    }
}
