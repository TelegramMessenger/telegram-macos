import Foundation
import Postbox
import TGUIKit
import TelegramCore
import TelegramMediaResources
import TelegramMediaUtils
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
    let preview = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: Int32(PeerMediaIconSize.width), height: Int32(PeerMediaIconSize.height)), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
    let cover = TelegramMediaFile(fileId: MediaId(namespace: 0, id: arc4random64()), partialReference: nil, resource: file.resource, previewRepresentations: [preview], videoThumbnails: [], immediateThumbnailData: nil, mimeType: file.mimeType, size: file.size, attributes: file.attributes, alternativeRepresentations: [])
    return .message(message: MessageReference(message), media: cover)
}
