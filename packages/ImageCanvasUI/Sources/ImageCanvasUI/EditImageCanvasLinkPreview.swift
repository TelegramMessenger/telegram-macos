import ImageDecodeXPC
import Foundation
import LoomCore; import PlatformServices

public struct EditImageCanvasLinkPreview: Codable, Equatable {
    private struct Thumbnail: Codable, Equatable {
        let data: Data
        let image: LoomPixelImage

        init?(data: Data) {
            guard !data.isEmpty, data.count <= ImageDecodeLimits.maximumInputBytes,
                  let image = ImageDecodeClient.shared.decodeSynchronously(data, options: ImageDecodeOptions(maxPixelSize: 720, thumbnail: true, transform: true))?.image else { return nil }
            self.data = data
            self.image = image
        }

        init(data: Data, image: LoomPixelImage) {
            self.data = data
            self.image = image
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            let data = try container.decode(Data.self)
            guard let thumbnail = Self(data: data) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid link thumbnail")
            }
            self = thumbnail
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(data)
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            return lhs.data == rhs.data
        }
    }

    public let site: String
    public let headline: String
    public let summary: String
    public var isVisible = true
    public var positionBelowText = false
    public var largeMedia = true
    private var thumbnail: Thumbnail?

    public init(site: String, headline: String, summary: String) {
        self.site = String(site.prefix(120))
        self.headline = String(headline.prefix(160))
        self.summary = String(summary.prefix(300))
    }

    public var hasImage: Bool { thumbnail != nil }

    public mutating func setThumbnail(_ bytes: Data) {
        guard let thumbnail = Thumbnail(data: bytes),
              let encoded = Platform.current.jpegData(thumbnail.image, quality: 0.85) else { return }
        self.thumbnail = Thumbnail(data: encoded, image: thumbnail.image)
    }

    var image: LoomPixelImage? { thumbnail?.image }

    var pictureSize: Value {
        image.map { [.int($0.width), .int($0.height)] } ?? .null
    }

    var page: Value {
        ["site": .string(site), "headline": .string(headline), "summary": .string(summary), "below": .bool(positionBelowText), "large": .bool(largeMedia)]
    }
}
