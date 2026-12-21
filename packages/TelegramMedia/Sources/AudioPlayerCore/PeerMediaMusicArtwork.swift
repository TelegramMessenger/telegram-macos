import Foundation
import FoundationUtils
import Postbox
import TelegramCore
import TelegramMediaResources
import TelegramUtils

public func peerMediaMusicArtworkResource(_ file: TelegramMediaFile) -> TelegramMediaResource? {
    if let resource = file.previewRepresentations.first?.resource {
        return resource
    }
    guard !file.mimeType.contains("ogg") else { return nil }
    let (title, performer) = file.musicText
    return ExternalMusicAlbumArtResource(title: title, performer: performer, isThumbnail: true)
}

public func peerMediaMusicArtworkReference(_ file: TelegramMediaFile, message: Message, resource: TelegramMediaResource) -> FileMediaReference {
    let preview = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 40, height: 40), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
    let cover = TelegramMediaFile(fileId: MediaId(namespace: 0, id: arc4random64()), partialReference: nil, resource: file.resource, previewRepresentations: [preview], videoThumbnails: [], immediateThumbnailData: nil, mimeType: file.mimeType, size: file.size, attributes: file.attributes, alternativeRepresentations: [])
    return .message(message: MessageReference(message), media: cover)
}
