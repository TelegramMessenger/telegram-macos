import InputDataUI
import LoomUI; import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMedia
import TelegramMediaImages
import TelegramUtils

final class StorySourceLifetime {
    private var close: (() -> Void)?
    var requests: Disposable?
    var observer: NSObjectProtocol?

    init(close: @escaping () -> Void) { self.close = close }

    func stop() {
        requests?.dispose()
        requests = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        close?()
        close = nil
    }

    deinit { stop() }
}

enum StoryTiles {
    static func transitionSlot(_ view: LoomView, _ peerId: PeerId, _ storyId: Int32) -> ObjectIdentifier? {
        let id = key(peerId, storyId)
        if let source = view.interactionView(id: id), source.visibleFraction >= 0.5 { return ObjectIdentifier(source) }
        _ = view.reveal(id: id, animated: false, flash: false)
        return view.interactionView(id: id).map(ObjectIdentifier.init)
    }

    static func key(_ peerId: PeerId, _ storyId: Int32) -> String {
        LoomMediaImages.key(MessageId(peerId: peerId, namespace: 0, id: storyId))
    }

    final class TileThumbnails: LoomImageSource {
        enum Kind: String {
            case tile = "storyTile:"
            case album = "storyAlbumPreview:"
        }
        private let kind: Kind
        private let media: LoomMediaImages

        init(_ media: LoomMediaImages, kind: Kind = .tile) {
            self.kind = kind
            self.media = media
        }

        func handles(_ name: String) -> Bool {
            name.hasPrefix(kind.rawValue) || media.handles(name)
        }

        func appliesTransforms(_ name: String) -> Bool {
            name.hasPrefix(kind.rawValue) || media.appliesTransforms(name)
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
            loadImage(name, size: size, scale: scale, options: LoomImageOptions(), update: update)
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
            guard name.hasPrefix(kind.rawValue) else {
                return media.appliesTransforms(name) ? media.loadImage(name, size: size, scale: scale, options: options, update: update) : media.loadImage(name, size: size, scale: scale, update: update)
            }
            let key = LoomMediaImages.name(String(name.dropFirst(kind.rawValue.count)))
            if kind == .album {
                return media.loadImage(key, size: size, scale: scale, options: LoomImageOptions(radius: 4, contentMode: "fill"), update: update)
            }
            var fill = options
            fill.contentMode = "fill"
            return media.loadImage(key, size: CGSize(width: size.width + 1, height: size.height), scale: scale, options: fill, update: update)
        }
    }

    static func thumbnail(account: Account, storyId: Int32, peer: PeerReference, image: TelegramMediaImage?, file: TelegramMediaFile?) -> LoomMediaImages.Item? {
        if let image, let dimensions = largestImageRepresentation(image.representations)?.dimensions.size {
            let reference = ImageMediaReference.story(peer: peer, id: storyId, media: image)
            return .init(media: image, dimensions: dimensions) { scale in
                mediaGridMessagePhoto(account: account, imageReference: reference, scale: scale)
            }
        }
        if let file {
            let dimensions = file.previewRepresentations.last?.dimensions.size ?? file.imageSize
            if file.previewRepresentations.isEmpty {
                let image = TelegramMediaImage(imageId: file.fileId, representations: [], immediateThumbnailData: file.immediateThumbnailData, reference: nil, partialReference: nil, flags: [])
                let reference = ImageMediaReference.story(peer: peer, id: storyId, media: image)
                return .init(media: image, dimensions: dimensions) { scale in
                    mediaGridMessagePhoto(account: account, imageReference: reference, scale: scale)
                }
            }
            let reference = FileMediaReference.story(peer: peer, id: storyId, media: file)
            return .init(media: file, dimensions: dimensions) { scale in
                chatMessageVideo(account: account, fileReference: reference, scale: scale)
            }
        }
        return nil
    }
}

public typealias StoryImageBindings = ([(String, StoryListContextState.Item, PeerReference)]) -> [(thumbnail: Bool, duration: Double?, streamable: Bool, author: String)]

final class StoryTileImages {
    let account: Account
    private let thumbnails: LoomMediaImages
    private let avatars: (any LoomPeerAvatarSource)?
    private(set) var items: [String: StoryListContextState.Item] = [:]

    init(account: Account, thumbnails: LoomMediaImages, avatars: (any LoomPeerAvatarSource)? = nil) {
        self.account = account
        self.thumbnails = thumbnails
        self.avatars = avatars
    }

    func update(_ rows: [(String, StoryListContextState.Item, PeerReference)]) -> [(thumbnail: Bool, duration: Double?, streamable: Bool, author: String)] {
        var next: [String: StoryListContextState.Item] = [:]
        var peers: [PeerId: Peer] = [:]
        var images: [String: LoomMediaImages.Item] = [:]
        var details: [(Bool, Double?, Bool, String)] = []
        details.reserveCapacity(rows.count)
        for (id, item, reference) in rows {
            next[id] = item
            let peer = avatars == nil ? nil : item.peer?._asPeer()
            if let peer { peers[peer.id] = peer }
            let media = item.storyItem.media._asMedia()
            let file = media as? TelegramMediaFile
            let image = media as? TelegramMediaImage
            if items[id]?.storyItem != item.storyItem || images[id] != nil {
                images[id] = StoryTiles.thumbnail(account: account, storyId: item.storyItem.id, peer: reference, image: image, file: file)
            }
            let supported = file != nil || image.flatMap { largestImageRepresentation($0.representations) } != nil
            details.append((supported, file?.videoDuration, file?.isStreamable ?? false, peer?.displayTitle ?? ""))
        }
        thumbnails.remove(items.keys.filter { next[$0] == nil })
        items = next
        thumbnails.update(images)
        avatars?.update(Array(peers.values))
        return details
    }
}
