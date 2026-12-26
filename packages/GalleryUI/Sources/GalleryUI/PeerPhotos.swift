import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramUtils
import TelegramContext
import ChatModeTypes
import FoundationUtils

func buildPeerPhotoGalleryEntries(
    photos: [TelegramPeerPhoto],
    peer: Peer,
    cachedData: CachedPeerData?,
    peerId: PeerId,
    firstStableId: AnyHashable,
    isLoading: Bool
) -> (entries: [GalleryEntry], selected: Int, publicPhoto: TelegramMediaImage?) {
    var entries: [GalleryEntry] = []
    let publicPhoto = cachedData?.fallbackPhoto

    let origin: Message?
    if let entry = firstStableId.base as? ChatHistoryEntryId, case let .message(message) = entry {
        origin = message
    } else {
        origin = nil
    }
    let updatedImage: TelegramMediaImage?
    let updateMessage: Message?
    if let action = origin?.extendedMedia as? TelegramMediaAction, case let .photoUpdated(image) = action.action {
        updatedImage = image
        updateMessage = origin
    } else {
        updatedImage = nil
        updateMessage = nil
    }

    let representations = updatedImage?.representations ?? [peer.smallProfileImage, peer.largeProfileImage].compactMap { $0 }
    let match = updatedImage.flatMap { image in photos.lastIndex { $0.image.id == image.id } }
    let currentIndex = match ?? 0
    let mergeCurrent = match != nil || origin == nil || peerId.namespace == Namespaces.Peer.CloudUser
    entries.reserveCapacity(max(1, photos.count) + (publicPhoto != nil && !isLoading ? 1 : 0))
    for (index, photo) in photos.enumerated() {
        if index == currentIndex && mergeCurrent {
            let mergedImage = TelegramMediaImage(imageId: photo.image.imageId, representations: representations, videoRepresentations: photo.image.videoRepresentations, immediateThumbnailData: photo.image.immediateThumbnailData, reference: photo.image.reference, partialReference: photo.image.partialReference, flags: photo.image.flags)
            entries.append(.photo(index: photo.index, stableId: firstStableId, photo: mergedImage, reference: photo.reference, peer: peer, message: match == nil ? nil : updateMessage, date: TimeInterval(photo.date), caption: nil, publicPhoto: index == 0 ? publicPhoto : nil))
        } else {
            entries.append(.photo(index: photo.index, stableId: photo.image.imageId, photo: photo.image, reference: photo.reference, peer: peer, message: nil, date: TimeInterval(photo.date), caption: nil, publicPhoto: nil))
        }
    }

    if entries.isEmpty {
        let image = updatedImage ?? TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 0), representations: representations, videoRepresentations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let caption = representations.contains(where: { $0.isPersonal }) ? L.gallery.contactPhotoByYou : nil
        entries.append(.photo(index: 0, stableId: firstStableId, photo: image, reference: nil, peer: peer, message: updateMessage, date: 0, caption: caption, publicPhoto: publicPhoto))
    }

    if let publicPhoto = publicPhoto, !isLoading {
        entries.append(.photo(index: .max, stableId: publicPhoto.imageId, photo: publicPhoto, reference: publicPhoto.reference, peer: peer, message: nil, date: 0, caption: L.gallery.publicPhoto, publicPhoto: nil))
    }
    return (entries: entries, selected: currentIndex, publicPhoto: publicPhoto)
}

func peerPhotosGalleryEntries(context: any AccountContextProtocol, peerId: PeerId, firstStableId: AnyHashable) -> Signal<(entries: [GalleryEntry], selected:Int, publicPhoto: TelegramMediaImage?), NoError> {
    var isLoading: Bool = cachedPeerPhotos(account: context.account.id, peerId: peerId) == nil
    let photosSignal: Signal<[TelegramPeerPhoto], NoError> = peerPhotos(context: context, peerId: peerId, force: true)
    let peerSignal: Signal<Peer, NoError> = context.account.postbox.loadedPeerWithId(peerId)
    let cachedDataSignal: Signal<CachedPeerData?, NoError> = getCachedDataView(peerId: peerId, postbox: context.account.postbox) |> take(1)
    let combined = combineLatest(queue: prepareQueue, photosSignal, peerSignal, cachedDataSignal)
    return combined |> map { photos, peer, cachedData -> (entries: [GalleryEntry], selected: Int, publicPhoto: TelegramMediaImage?) in
        let result = buildPeerPhotoGalleryEntries(
            photos: photos,
            peer: peer,
            cachedData: cachedData,
            peerId: peerId,
            firstStableId: firstStableId,
            isLoading: isLoading
        )
        isLoading = false
        return result
    }
}
