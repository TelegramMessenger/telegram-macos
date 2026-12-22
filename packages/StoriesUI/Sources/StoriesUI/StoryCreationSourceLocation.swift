import ImageDecodeXPC
import AVFoundation
import ImageIO

extension StoryCreationSourceLocation {
    static func photo(at url: URL, client: ImageDecodeClient = .shared) -> Self? {
        guard let data = isolatedImageData(contentsOf: url),
              let properties = client.decodeSynchronously(data, options: ImageDecodeOptions(thumbnail: false, transform: false, probeOnly: true))?.properties,
              let gps = properties[kCGImagePropertyGPSDictionary as String] as? [String: Any],
              let latitude = gps[kCGImagePropertyGPSLatitude as String] as? Double,
              let longitude = gps[kCGImagePropertyGPSLongitude as String] as? Double else { return nil }
        let latitudeRef = gps[kCGImagePropertyGPSLatitudeRef as String] as? String
        let longitudeRef = gps[kCGImagePropertyGPSLongitudeRef as String] as? String
        return Self(latitude: latitude, longitude: longitude, latitudeRef: latitudeRef, longitudeRef: longitudeRef)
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
}
