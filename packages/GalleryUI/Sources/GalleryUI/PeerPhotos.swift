import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramUtils
import TelegramContext
import ChatModeTypes
import FoundationUtils

func buildPeerPhotoGalleryEntries(
    photos: [TelegramPeerPhoto],
    peer: EngineRawPeer,
    cachedData: EngineCachedPeerData?,
    peerId: EnginePeer.Id,
    firstStableId: AnyHashable,
    isLoading: Bool,
    opened: Int64? = nil
) -> (entries: [GalleryEntry], selected: Int, publicPhoto: TelegramMediaImage?) {
    var entries: [GalleryEntry] = []
    let publicPhoto = cachedData?.fallbackPhoto

    var origin: EngineRawMessage?
    if case let .message(message)? = firstStableId.base as? ChatHistoryEntryId {
        origin = message
    }
    var updatedImage: TelegramMediaImage?
    var updateMessage: EngineRawMessage?
    if case let .photoUpdated(image)? = (origin?.extendedMedia as? TelegramMediaAction)?.action {
        updatedImage = image
        updateMessage = origin
    }

    let representations = updatedImage?.representations ?? [peer.smallProfileImage, peer.largeProfileImage].compactMap { $0 }
    let match = updatedImage.flatMap { image in photos.lastIndex { $0.image.id == image.id } }
    let headerId = representations.lazy.compactMap { ($0.resource as? CloudPeerPhotoSizeMediaResource)?.photoId }.first
    let shown = opened == 0 ? headerId : opened
    let place = match ?? photos.firstIndex { $0.image.imageId.id == shown }
    let currentIndex = place ?? (origin != nil || (opened ?? 0) == 0 ? 0 : photos.count)
    let mergeCurrent = match != nil || origin == nil || peerId.namespace == Namespaces.Peer.CloudUser
    let isPersonal = representations.contains { $0.isPersonal }
    var useHistoryImage = false
    if origin == nil, peerId.namespace == Namespaces.Peer.CloudUser, !isPersonal,
       let current = photos.dropFirst(currentIndex).first, !current.image.representations.isEmpty, let headerId, headerId != current.image.imageId.id {
        useHistoryImage = photos.contains { $0.image.imageId.id == headerId }
    }
    entries.reserveCapacity(max(1, photos.count) + (publicPhoto != nil && !isLoading ? 1 : 0))
    for (index, photo) in photos.enumerated() {
        if index == currentIndex && mergeCurrent {
            let mergedImage = useHistoryImage ? photo.image : TelegramMediaImage(imageId: headerId.map { EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: $0) } ?? photo.image.imageId, representations: representations, videoRepresentations: photo.image.videoRepresentations, immediateThumbnailData: photo.image.immediateThumbnailData, reference: photo.image.reference, partialReference: photo.image.partialReference, flags: photo.image.flags)
            entries.append(.photo(index: photo.index, stableId: firstStableId, photo: mergedImage, reference: photo.reference, peer: peer, message: match == nil ? nil : updateMessage, date: TimeInterval(photo.date), caption: nil, publicPhoto: index == 0 ? publicPhoto : nil))
        } else {
            entries.append(.photo(index: photo.index, stableId: photo.image.imageId, photo: photo.image, reference: photo.reference, peer: peer, message: nil, date: TimeInterval(photo.date), caption: nil, publicPhoto: nil))
        }
    }

    if entries.isEmpty {
        let image = updatedImage ?? TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: 0), representations: representations, videoRepresentations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let caption = isPersonal ? L.gallery.contactPhotoByYou : nil
        entries.append(.photo(index: 0, stableId: firstStableId, photo: image, reference: nil, peer: peer, message: updateMessage, date: 0, caption: caption, publicPhoto: publicPhoto))
    }

    if let publicPhoto = publicPhoto, !isLoading {
        entries.append(.photo(index: .max, stableId: publicPhoto.imageId, photo: publicPhoto, reference: publicPhoto.reference, peer: peer, message: nil, date: 0, caption: L.gallery.publicPhoto, publicPhoto: nil))
    }
    return (entries: entries, selected: place ?? 0, publicPhoto: publicPhoto)
}

func peerPhotosGalleryEntries(context: any AccountContextProtocol, peerId: EnginePeer.Id, firstStableId: AnyHashable) -> Signal<(entries: [GalleryEntry], selected:Int, publicPhoto: TelegramMediaImage?), NoError> {
    var isLoading: Bool = cachedPeerPhotos(account: context.account.id, peerId: peerId) == nil, opened: Int64?
    let peer: Signal<EngineRawPeer, NoError> = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
    |> mapToSignal { $0.map { .single($0._asPeer()) } ?? .never() }
    let combined = combineLatest(queue: prepareQueue,
        peerPhotos(context: context, peerId: peerId, force: true), peer,
        context.engine.data.get(TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId)))
    return combined |> map { photos, peer, cachedData in
        defer { isLoading = false }
        let list = buildPeerPhotoGalleryEntries(photos: photos, peer: peer, cachedData: cachedData, peerId: peerId, firstStableId: firstStableId, isLoading: isLoading, opened: opened)
        opened = opened ?? list.entries.first { $0.stableId == firstStableId }?.photo?.imageId.id
        return list
    }
}
