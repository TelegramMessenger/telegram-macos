import ImageDecodeXPC
import AVFoundation

extension StoryCreationSourceLocation {
    static func photo(at url: URL, client: ImageDecodeClient = .shared) -> Self? {
        guard let data = isolatedImageData(contentsOf: url),
              let properties = client.decodeSynchronously(data, options: ImageDecodeOptions(thumbnail: false, transform: false, probeOnly: true))?.properties else { return nil }
        return Self(photoProperties: properties)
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
