import Foundation

public struct SunTimes: Equatable {
    public let sunrise: Date
    public let sunset: Date

    public init?(date: Date, timeZone: TimeZone, latitude: Double, longitude: Double) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = day.year, let month = day.month, let number = day.day, let utc = TimeZone(secondsFromGMT: 0) else { return nil }
        calendar.timeZone = utc
        guard let midnight = calendar.date(from: DateComponents(year: year, month: month, day: number)) else { return nil }

        let days = Double(367 * year - 7 * (year + (month + 9) / 12) / 4 + 275 * month / 9 + number - 730530) + 0.5 - longitude / 360
        let anomaly = Self.wrapped(356.0470 + 0.9856002585 * days)
        let perihelion = 282.9404 + 4.70935E-5 * days, eccentricity = 0.016709 - 1.151E-9 * days
        let eccentric = anomaly + eccentricity * 180 / .pi * Self.sin(anomaly) * (1 + eccentricity * Self.cos(anomaly))
        let x = Self.cos(eccentric) - eccentricity, y = (1 - eccentricity * eccentricity).squareRoot() * Self.sin(eccentric)
        let distance = (x * x + y * y).squareRoot(), sunLongitude = Self.atan2(y, x) + perihelion

        let tilt = 23.4393 - 3.563E-7 * days
        let east = distance * Self.cos(sunLongitude), north = distance * Self.sin(sunLongitude) * Self.cos(tilt), up = distance * Self.sin(sunLongitude) * Self.sin(tilt)
        let ascension = Self.atan2(north, east), declination = Self.atan2(up, (east * east + north * north).squareRoot())

        let sidereal = Self.wrapped(Self.wrapped(180 + 356.0470 + 282.9404 + (0.9856002585 + 4.70935E-5) * days) + 180 + longitude)
        let offset = sidereal - ascension
        let south = 12 - (offset - 360 * (offset / 360 + 0.5).rounded(.down)) / 15
        let horizon = -35.0 / 60 - 0.2666 / distance
        let cosine = (Self.sin(horizon) - Self.sin(latitude) * Self.sin(declination)) / (Self.cos(latitude) * Self.cos(declination))
        let arc = cosine >= 1 ? 0 : cosine <= -1 ? 12 : acos(cosine) * 180 / .pi / 15
        sunrise = midnight.addingTimeInterval((south - arc) * 3600)
        sunset = midnight.addingTimeInterval((south + arc) * 3600)
    }

    private static func wrapped(_ degrees: Double) -> Double { degrees - 360 * (degrees / 360).rounded(.down) }
    private static func sin(_ degrees: Double) -> Double { Foundation.sin(degrees * .pi / 180) }
    private static func cos(_ degrees: Double) -> Double { Foundation.cos(degrees * .pi / 180) }
    private static func atan2(_ y: Double, _ x: Double) -> Double { Foundation.atan2(y, x) * 180 / .pi }
}
