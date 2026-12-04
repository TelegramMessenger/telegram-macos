import Foundation
import Postbox
import TelegramCore

public func mediaDecodeIdentity(_ resource: MediaResource, representation: CachedMediaResourceRepresentation? = nil, data: Data?, complete: Bool = true) -> String? {
    guard complete, let data, !data.isEmpty else { return nil }
    switch resource {
    case is CloudFileMediaResource, is CloudDocumentMediaResource, is CloudPhotoSizeMediaResource, is CloudDocumentSizeMediaResource, is CloudPeerPhotoSizeMediaResource, is CloudStickerPackThumbnailMediaResource:
        break
    default:
        return nil
    }
    let base = representation.map { "\(resource.id.stringRepresentation)|\($0.uniqueId)" } ?? resource.id.stringRepresentation
    return "cloud:\(base):\(data.count)"
}
