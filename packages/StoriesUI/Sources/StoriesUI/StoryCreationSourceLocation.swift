import ImageDecodeXPC
import AVFoundation
import CoreLocation
import ImageIO

struct StoryCreationSourceLocation: Codable, Equatable {
    let latitude: Double
    let longitude: Double

    init?(latitude: Double, longitude: Double) {
        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        guard latitude.isFinite, longitude.isFinite, CLLocationCoordinate2DIsValid(coordinate) else { return nil }
        self.latitude = latitude
        self.longitude = longitude
    }

    var coordinate: CLLocationCoordinate2D? {
        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        return CLLocationCoordinate2DIsValid(coordinate) ? coordinate : nil
    }

    static func photo(at url: URL, client: ImageDecodeClient = .shared) -> Self? {
        guard let data = isolatedImageData(contentsOf: url),
              let properties = client.decodeSynchronously(data, options: ImageDecodeOptions(thumbnail: false, transform: false, probeOnly: true))?.properties,
              let gps = properties[kCGImagePropertyGPSDictionary as String] as? [String: Any],
              let latitude = gps[kCGImagePropertyGPSLatitude as String] as? Double,
              let longitude = gps[kCGImagePropertyGPSLongitude as String] as? Double else { return nil }
        let latitudeRef = gps[kCGImagePropertyGPSLatitudeRef as String] as? String
        let longitudeRef = gps[kCGImagePropertyGPSLongitudeRef as String] as? String
        return Self(latitude: latitudeRef?.uppercased() == "S" ? -abs(latitude) : latitude,
                    longitude: longitudeRef?.uppercased() == "W" ? -abs(longitude) : longitude)
    }

    static func video(_ asset: AVAsset) -> Self? {
        for format in asset.availableMetadataFormats {
            for item in asset.metadata(forFormat: format) {
                guard item.commonKey == .commonKeyLocation || item.identifier == .quickTimeMetadataLocationISO6709
                        || item.identifier == .quickTimeUserDataLocationISO6709,
                      let value = item.stringValue, let location = Self(iso6709: value) else { continue }
                return location
            }
        }
        return nil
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
