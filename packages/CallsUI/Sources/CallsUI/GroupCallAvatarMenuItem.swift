import Foundation
import InputDataUI
import LoomCore
import FoundationUtils
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import MediaPlayerCore
import TelegramMediaImages
import TelegramTheme
import TelegramUtils

private final class ParticipantPhotoLayer: LoomLayerProvider {
    private let content = SimpleLayer(), imageLayer = LoomImageLoad()
    var nativeContent: LoomHostLayer { content }
    private let videoSurface: MediaPlayerSurface?
    private let player: MediaPlayer?
    private let fetch = MetaDisposable()

    init(size: NSSize, peer: Peer, photo: TelegramPeerPhoto?, account: Account) {
        imageLayer.layer.frame = size.bounds
        content.addSublayer(imageLayer.layer)
        if let video = photo?.image.videoRepresentations.last {
            let surface = MediaPlayerSurface()
            let player = MediaPlayer(postbox: account.postbox, userLocation: .peer(peer.id), userContentType: .avatar, reference: .standalone(resource: video.resource), streamable: true, video: true, preferSoftwareDecoding: false, enableSound: false, fetchAutomatically: true)
            player.actionAtEnd = .loop(nil)
            if let start = video.startTimestamp { player.seek(timestamp: start) }
            videoSurface = surface
            self.player = player
            surface.layer.frame = size.bounds
            surface.bounds = size.bounds
            content.addSublayer(surface.layer)
            player.attachPlayerSurface(surface)
            player.play()
        } else {
            (videoSurface, player) = (nil, nil)
            setPhoto(photo, peer: peer, account: account, size: size)
        }
    }

    deinit { fetch.dispose() }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        imageLayer.layer.frame = size.bounds
        videoSurface?.layer.frame = size.bounds
        videoSurface?.bounds = size.bounds
    }

    func attached(to view: LoomHost?) {
        imageLayer.didDisplay = { [weak host = view] image in if let host { LoomScopedImageCache.noteDisplayed(image, in: host) } }
    }

    private func setPhoto(_ photo: TelegramPeerPhoto?, peer: Peer, account: Account, size: CGSize) {
        let representations = (peer as? TelegramUser)?.profileImageRepresentations
            ?? (peer as? TelegramChannel)?.profileImageRepresentations
            ?? (peer as? TelegramGroup)?.profileImageRepresentations ?? []
        guard let dimensions = representations.last?.dimensions.size else {
            imageLayer.display(generateEmptyRoundAvatar(size, peer: peer))
            return
        }
        let id = representations.first?.resource.id.hashValue ?? Int(peer.id.toInt64())
        let image = photo?.image ?? TelegramMediaImage(imageId: MediaId(namespace: 0, id: MediaId.Id(id)), representations: representations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: dimensions, boundingSize: size)
        let scale = System.backingScale
        imageLayer.display(chatMessagePhoto(account: account, imageReference: .standalone(media: image), peer: peer, scale: scale), arguments: arguments, cached: cachedMedia(media: image, arguments: arguments, scale: scale), clear: false, animate: true, cacheImage: {
            cacheMedia($0, media: image, arguments: arguments, scale: scale)
        })
        if let reference = PeerReference(peer), let resource = image.representations.last?.resource {
            fetch.set(fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: .peer(peer.id), userContentType: .image, reference: .avatar(peer: reference, resource: resource)).start())
        }
    }
}

private final class ParticipantPhotoGallery {
    private let fallback: ParticipantPhotoLayer
    private var layers: [Int: ParticipantPhotoLayer] = [:]
    private let request = MetaDisposable()

    init(fallback: ParticipantPhotoLayer) {
        self.fallback = fallback
    }

    deinit { request.dispose() }

    func setPhotos(_ photos: [TelegramPeerPhoto], in loom: LoomView, make: (TelegramPeerPhoto) -> ParticipantPhotoLayer) {
        guard !photos.isEmpty else { return }
        loom.runtime.handle("photosLoaded", [.list(photos.map { .bool(!$0.image.videoRepresentations.isEmpty) })])
        guard let indices = loom.runtime.value(of: "photoIndices")?.asList else { return }
        layers = Dictionary(uniqueKeysWithValues: indices.compactMap { value in
            guard let index = value.asInt, photos.indices.contains(index) else { return nil }
            return (index, make(photos[index]))
        })
    }

    func loadPhotos(peer: Peer, context: any AccountContextProtocol, in loom: LoomView) {
        let account = context.account
        request.set((peerPhotos(context: context, peerId: peer.id, force: true) |> filter { !$0.isEmpty } |> take(1) |> deliverOnMainQueue).start(next: { [weak loom, weak self] photos in
            guard let loom, let self else { return }
            self.setPhotos(photos, in: loom) { ParticipantPhotoLayer(size: loom.bounds.size, peer: peer, photo: $0, account: account) }
        }))
    }

    func layer(for element: Element) -> LoomHostedLayer? {
        let prefix = "participantPhoto:"
        let source = element.style.image
        guard source.hasPrefix(prefix), let index = Int(source.dropFirst(prefix.count)) else { return nil }
        return index == -1 ? fallback : layers[index]
    }
}

public final class GroupCallAvatarMenuItem: ContextMenuItem {
    private static let size = NSSize(width: 190, height: 194)
    private static let source = LoomScreenSource.bundled(id: "calls.participant.photos", bundle: .module)
    private let name: String
    private let makeMedia: () -> LoomViewSlot
    private lazy var media = makeMedia()
    public init(_ peer: Peer, context: any AccountContextProtocol) {
        name = peer.displayTitle
        makeMedia = { LoomViewSlot(Self.makeView(peer: peer, context: context)) }
        super.init("")
    }

    private static func makeView(peer: Peer, context: any AccountContextProtocol) -> LoomView {
        #if DEBUG
        let document = try? source.developmentDocument()
        #else
        let document = try? source.bundledDocument()
        #endif
        guard let document, let environment = InputDataUIHooks.shared.loomEnvironment(theme) else { return LoomView(document: Document(nodes: []), frame: size.bounds) }
        let initialSize = NSSize(width: size.width + 2, height: size.height + 2)
        let gallery = ParticipantPhotoGallery(fallback: ParticipantPhotoLayer(size: initialSize, peer: peer, photo: nil, account: context.account))
        let loom = LoomView(document: document, context: environment.context, initialState: ["name": .string(peer.displayTitle)],
                            frame: size.bounds, layers: gallery.layer(for:), trust: .app, rendersInitially: false)
        loom.backgroundToken = "clear"
        loom.acceptsFocus = false
        loom.autoresizingMask = [.width, .height]
        let cached = syncPeerPhotos(peerId: peer.id)
        gallery.setPhotos(cached, in: loom) { ParticipantPhotoLayer(size: initialSize, peer: peer, photo: $0, account: context.account) }
        loom.updateNow()
        if cached.isEmpty { gallery.loadPhotos(peer: peer, context: context, in: loom) }
        return loom
    }

    public override var rowFields: [String: Any] { ["row": "media", "inert": true, "labelKey": "VoiceOver.Common.PhotoOf", "labelArgs": [name], "media": ["view": media, "fillsWidth": true]] }
}
