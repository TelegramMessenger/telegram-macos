import Foundation

public struct SolarTimes {
    public let sunrise, sunset: Date

    public init?(date: Date, timeZone: TimeZone, latitude: Double, longitude: Double) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let year = day.year, let month = day.month, let number = day.day, let midnight = calendar.date(from: day) else { return nil }
        let hours = Self.hours(days: 367 * year - (7 * (year + (month + 9) / 12)) / 4 + (275 * month) / 9 + number - 730_530, latitude: latitude, longitude: longitude)
        (sunrise, sunset) = (midnight.addingTimeInterval(hours.rise * 3600), midnight.addingTimeInterval(hours.set * 3600))
    }

    static func hours(days: Int, latitude: Double, longitude: Double) -> (rise: Double, set: Double) {
        let radian = 180 / Double.pi
        func sine(_ angle: Double) -> Double { sin(angle * (Double.pi / 180)) }
        func cosine(_ angle: Double) -> Double { cos(angle * (Double.pi / 180)) }
        func revolution(_ angle: Double, _ half: Double = 0) -> Double { angle - 360 * floor(angle * (1 / 360) + half) }

        let day = Double(days) + 0.5 - longitude / 360
        let anomaly = revolution(356.0470 + 0.9856002585 * day), perihelion = 282.9404 + 4.70935e-5 * day, eccentricity = 0.016709 - 1.151e-9 * day
        let eccentric = anomaly + eccentricity * radian * sine(anomaly) * (1 + eccentricity * cosine(anomaly))
        let x = cosine(eccentric) - eccentricity, y = sqrt(1 - eccentricity * eccentricity) * sine(eccentric)
        let distance = sqrt(x * x + y * y), turned = radian * atan2(y, x) + perihelion, position = turned >= 360 ? turned - 360 : turned
        let across = distance * sine(position), obliquity = 23.4393 - 3.563e-7 * day
        let xEquatorial = distance * cosine(position), yEquatorial = across * cosine(obliquity)
        let ascension = radian * atan2(yEquatorial, xEquatorial)
        let declination = radian * atan2(across * sine(obliquity), sqrt(xEquatorial * xEquatorial + yEquatorial * yEquatorial))

        let sidereal = revolution(revolution((180 + 356.0470 + 282.9404) + (0.9856002585 + 4.70935e-5) * day) + 180 + longitude)
        let south = 12 - revolution(sidereal - ascension, 0.5) / 15, altitude = -35.0 / 60 - 0.2666 / distance
        let cost = (sine(altitude) - sine(latitude) * sine(declination)) / (cosine(latitude) * cosine(declination))
        let arc = cost >= 1 ? 0 : cost <= -1 ? 12 : radian * acos(cost) / 15
        return (south - arc, south + arc)
    }
}
