import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMediaResources
import TelegramMediaImages
import TelegramMedia
import TelegramContext

struct InstantPageDrawnMedia {
    enum Role: Equatable {
        case photo
        case thumbnail
        case cover
        case map
        case video
    }

    let role: Role
    let media: Media
    let webpage: TelegramMediaWebpage
    let autoplay: Bool

    init(role: Role, image: TelegramMediaImage, webpage: TelegramMediaWebpage) {
        self.role = role
        self.media = image
        self.webpage = webpage
        self.autoplay = false
    }

    init(file: TelegramMediaFile, autoplay: Bool, webpage: TelegramMediaWebpage) {
        self.role = .video
        self.media = file
        self.webpage = webpage
        self.autoplay = autoplay
    }

    var image: TelegramMediaImage? {
        media as? TelegramMediaImage
    }

    var file: TelegramMediaFile? {
        media as? TelegramMediaFile
    }

    var fetches: Bool {
        role != .map && role != .thumbnail
    }

    var observesStatus: Bool {
        role == .photo || role == .cover || role == .video
    }

    var showsPlay: Bool {
        role == .cover || (role == .video && !autoplay)
    }

    var playsInline: Bool {
        role == .video && autoplay
    }

    func gifName(key: String) -> String? {
        guard playsInline, let file else { return nil }
        return "\(InstantPageDrawnMedia.gifPrefix)\(key)_\(file.fileId.id)"
    }

    static let gifPrefix = "instant-page-gif:"

    func isSame(as other: InstantPageDrawnMedia) -> Bool {
        role == other.role && autoplay == other.autoplay && media.isEqual(to: other.media)
    }

    private var usesSnippet: Bool {
        role == .cover || role == .map
    }

    private var imageReference: ImageMediaReference? {
        image.map { ImageMediaReference.webPage(webPage: WebpageReference(webpage), media: $0) }
    }

    private var fileReference: FileMediaReference? {
        file.map { FileMediaReference.webPage(webPage: WebpageReference(webpage), media: $0) }
    }

    var statusResource: MediaResource? {
        if let file {
            return file.resource
        }
        guard let image else { return nil }
        if role == .cover {
            return image.representations.last?.resource
        }
        return largestImageRepresentation(image.representations)?.resource
    }

    func item(account: Account) -> LoomMediaImages.Item {
        if let file, let reference = fileReference {
            let rendersImage = file.mimeType.hasPrefix("image/") && !file.mimeType.hasSuffix("gif")
            return LoomMediaImages.Item(media: file, dimensions: file.dimensions?.size, usesSharedCache: !rendersImage, signal: { scale in
                rendersImage
                    ? instantPageImageFile(account: account, fileReference: reference, scale: scale)
                    : chatMessageVideo(account: account, fileReference: reference, scale: scale)
            })
        }
        guard let image, let reference = imageReference else {
            return LoomMediaImages.Item(media: media, dimensions: nil, signal: { _ in .complete() })
        }
        let dimensions = largestImageRepresentation(image.representations)?.dimensions.size
        if usesSnippet {
            return LoomMediaImages.Item(media: image, dimensions: dimensions, usesSharedCache: role != .map, signal: { scale in
                chatWebpageSnippetPhoto(account: account, imageReference: reference, scale: scale, small: false)
            })
        }
        return LoomMediaImages.Item(media: image, dimensions: dimensions, signal: { scale in
            chatMessagePhoto(account: account, imageReference: reference, scale: scale, autoFetchFullSize: role == .thumbnail)
        })
    }

    func startFetch(context: any AccountContextProtocol) -> Disposable {
        if let reference = fileReference {
            return freeMediaFileInteractiveFetched(context: context, fileReference: reference).start()
        }
        guard let reference = imageReference else { return EmptyDisposable }
        return chatMessagePhotoInteractiveFetched(account: context.account, imageReference: reference).start()
    }

    func cancelFetch(context: any AccountContextProtocol) {
        if let file {
            cancelFreeMediaFileInteractiveFetch(context: context, resource: file.resource)
        } else if let image {
            chatMessagePhotoCancelInteractiveFetch(account: context.account, photo: image)
        }
    }

    static func map(latitude: Double, longitude: Double, zoom: Int32, dimensions: CGSize, webpage: TelegramMediaWebpage) -> InstantPageDrawnMedia {
        let resource = MapSnapshotMediaResource(latitude: latitude, longitude: longitude, width: Int32(dimensions.width), height: Int32(dimensions.height), zoom: zoom)
        let image = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(dimensions), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        return InstantPageDrawnMedia(role: .map, image: image, webpage: webpage)
    }
}
