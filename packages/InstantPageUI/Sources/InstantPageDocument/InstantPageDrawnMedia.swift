import Foundation
import TelegramCore
import TelegramMediaResources

package struct InstantPageDrawnMedia {
    package enum Role: Equatable {
        case photo
        case thumbnail
        case cover
        case map
        case video
    }

    package let role: Role
    package let media: EngineMedia
    package let webpage: TelegramMediaWebpage
    package let autoplay: Bool

    package init(role: Role, image: TelegramMediaImage, webpage: TelegramMediaWebpage) {
        self.role = role
        self.media = .image(image)
        self.webpage = webpage
        self.autoplay = false
    }

    package init(file: TelegramMediaFile, autoplay: Bool, webpage: TelegramMediaWebpage) {
        self.role = .video
        self.media = .file(file)
        self.webpage = webpage
        self.autoplay = autoplay
    }

    package var image: TelegramMediaImage? {
        if case let .image(image) = media { image } else { nil }
    }

    package var file: TelegramMediaFile? {
        if case let .file(file) = media { file } else { nil }
    }

    package var fetches: Bool {
        role != .map && role != .thumbnail
    }

    package var observesStatus: Bool {
        role == .photo || role == .cover || role == .video
    }

    package var showsPlay: Bool {
        role == .cover || (role == .video && !autoplay)
    }

    package var playsInline: Bool {
        role == .video && autoplay
    }

    package func gifName(key: String) -> String? {
        guard playsInline, let file else { return nil }
        return "\(InstantPageDrawnMedia.gifPrefix)\(key)_\(file.fileId.id)"
    }

    package static let gifPrefix = "instant-page-gif:"

    package func isSame(as other: InstantPageDrawnMedia) -> Bool {
        role == other.role && autoplay == other.autoplay && media == other.media
    }

    package var statusResource: EngineMediaResource? {
        if let file { return EngineMediaResource(file.resource) }
        guard let image else { return nil }
        let representation = role == .cover ? image.representations.last : largestImageRepresentation(image.representations)
        return representation.map { EngineMediaResource($0.resource) }
    }

    package static func map(latitude: Double, longitude: Double, zoom: Int32, dimensions: CGSize, webpage: TelegramMediaWebpage) -> InstantPageDrawnMedia {
        let resource = MapSnapshotMediaResource(latitude: latitude, longitude: longitude, width: Int32(dimensions.width), height: Int32(dimensions.height), zoom: zoom)
        let image = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 0), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(dimensions), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        return InstantPageDrawnMedia(role: .map, image: image, webpage: webpage)
    }
}
