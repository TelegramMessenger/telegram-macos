import Foundation
import PlatformServices

struct StoryCreationSourceLocation: Codable, Equatable {
    let latitude: Double
    let longitude: Double

    init?(latitude: Double, longitude: Double, latitudeRef: String? = nil, longitudeRef: String? = nil) {
        self.latitude = latitudeRef?.uppercased() == "S" ? -abs(latitude) : latitude
        self.longitude = longitudeRef?.uppercased() == "W" ? -abs(longitude) : longitude
        guard coordinate != nil else { return nil }
    }

    init?(photoProperties: [String: Any]) {
        guard let gps = photoProperties["{GPS}"] as? [String: Any],
              let latitude = gps["Latitude"] as? Double,
              let longitude = gps["Longitude"] as? Double else { return nil }
        self.init(latitude: latitude, longitude: longitude, latitudeRef: gps["LatitudeRef"] as? String,
                  longitudeRef: gps["LongitudeRef"] as? String)
    }

    var coordinate: PlatformCoordinate? {
        PlatformCoordinate(latitude: latitude, longitude: longitude)
    }

    init?(iso6709: String) {
        let value = iso6709.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.first == "+" || value.first == "-",
              let longitudeStart = value.dropFirst().firstIndex(where: { $0 == "+" || $0 == "-" }),
              let latitude = Double(value[..<longitudeStart]) else { return nil }
        let longitudeEnd = value[value.index(after: longitudeStart)...].firstIndex { $0 == "+" || $0 == "-" || $0 == "/" } ?? value.endIndex
        guard let longitude = Double(value[longitudeStart..<longitudeEnd]) else { return nil }
        self.init(latitude: latitude, longitude: longitude)
    }
}
