import ImageDecodeXPC
import AVFoundation
import Foundation

extension StoryCreationSourceLocation {
    static func photo(at url: URL, client: ImageDecodeClient = .shared) -> Self? {
        guard let data = isolatedImageData(contentsOf: url) else { return nil }
        let options = ImageDecodeOptions(thumbnail: false, transform: false, probeOnly: true)
        return client.decodeSynchronously(data, options: options).flatMap { Self(photoProperties: $0.properties) }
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
