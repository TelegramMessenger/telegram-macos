import ImageDecodeXPC
import CoreGraphics
import Foundation
import ImageIO
import LoomCore

public struct EditImageCanvasLinkPreview: Codable, Equatable {
    private struct Thumbnail: Codable, Equatable {
        let data: Data
        let image: CGImage

        init?(data: Data) {
            guard let source = remoteImageSourceCreateWithData(data as CFData, nil),
                  let image = remoteImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 720
                  ] as CFDictionary) else { return nil }
            self.data = data
            self.image = image
        }

        init(data: Data, image: CGImage) {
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
        guard let thumbnail = Thumbnail(data: bytes) else { return }
        let encoded = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(encoded, "public.jpeg" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, thumbnail.image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        if CGImageDestinationFinalize(destination) {
            self.thumbnail = Thumbnail(data: encoded as Data, image: thumbnail.image)
        }
    }

    var image: CGImage? { thumbnail?.image }

    var pictureSize: Value {
        image.map { [.int($0.width), .int($0.height)] } ?? .null
    }

    var page: Value {
        ["site": .string(site), "headline": .string(headline), "summary": .string(summary), "below": .bool(positionBelowText), "large": .bool(largeMedia)]
    }
}
