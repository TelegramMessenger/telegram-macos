import Foundation
import InputDataUI
import LoomCore
import FoundationUtils
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import MediaPlayerCore
import TelegramMediaImages
import TelegramTheme
import TelegramUtils

private final class ParticipantPhotoLayer: LoomSlotLayer {
    private let content = SimpleLayer(), imageLayer = LoomImageLoad()
    var nativeContent: LoomHostLayer { content }
    private let videoSurface: MediaPlayerSurface?
    private let player: MediaPlayer?
    private let fetch = MetaDisposable()

    init(size: NSSize, peer: EngineRawPeer, photo: TelegramPeerPhoto?, account: Account) {
        imageLayer.layer.frame = size.bounds
        content.addSublayer(imageLayer.layer)
        if let video = photo?.image.videoRepresentations.last {
            let surface = MediaPlayerSurface()
            let player = MediaPlayer(engine: TelegramEngine(account: account), userLocation: .peer(peer.id), userContentType: .avatar, reference: .standalone(resource: video.resource), streamable: true, video: true, preferSoftwareDecoding: false, enableSound: false, fetchAutomatically: true)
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

    func updateSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        imageLayer.layer.frame = size.bounds
        videoSurface?.layer.frame = size.bounds
        videoSurface?.bounds = size.bounds
    }

    func attached(to view: LoomHost?) {
        imageLayer.didDisplay = { [weak host = view] image in if let host { LoomScopedImageCache.noteDisplayed(image, in: host) } }
    }

    private func setPhoto(_ photo: TelegramPeerPhoto?, peer: EngineRawPeer, account: Account, size: CGSize) {
        let representations = peer.profileImageRepresentations
        guard let dimensions = representations.last?.dimensions.size else {
            imageLayer.display(generateEmptyRoundAvatar(size, peer: peer))
            return
        }
        let id = representations.first?.resource.id.hashValue ?? Int(peer.id.toInt64())
        let image = photo?.image ?? TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: EngineMedia.Id.Id(id)), representations: representations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: dimensions, boundingSize: size)
        let scale = System.backingScale
        imageLayer.display(chatMessagePhoto(account: account, imageReference: .standalone(media: image), peer: peer, scale: scale), arguments: arguments, cached: cachedMedia(media: image, arguments: arguments, scale: scale), clear: false, animate: true, cacheImage: {
            cacheMedia($0, media: image, arguments: arguments, scale: scale)
        })
        if let reference = PeerReference(peer), let resource = image.representations.last?.resource {
            fetch.set(TelegramEngine(account: account).resources.fetch(reference: .avatar(peer: reference, resource: resource), userLocation: .peer(peer.id), userContentType: .image).start())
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

    func loadPhotos(peer: EngineRawPeer, context: any AccountContextProtocol, size: NSSize, in loom: any LoomPageView) {
        let account = context.account
        request.set((peerPhotos(context: context, peerId: peer.id, force: true) |> filter { !$0.isEmpty } |> take(1) |> deliverOnMainQueue).start(next: { [weak loom, weak self] photos in
            guard let loom, let self else { return }
            loom.dispatch("photosLoaded", [.list(photos.map { .bool(!$0.image.videoRepresentations.isEmpty) })])
            guard let indices = loom.value(of: "photoIndices")?.asList else { return }
            self.layers = Dictionary(uniqueKeysWithValues: indices.compactMap { value in
                guard let index = value.asInt, photos.indices.contains(index) else { return nil }
                return (index, ParticipantPhotoLayer(size: size, peer: peer, photo: photos[index], account: account))
            })
        }))
    }

    func layer(for element: any LoomMediaSlot) -> LoomHostedLayer? {
        let prefix = "participantPhoto:"
        let source = element.image
        guard source.hasPrefix(prefix), let index = Int(source.dropFirst(prefix.count)) else { return nil }
        return index == -1 ? fallback : layers[index]
    }
}

final class GroupCallAvatarMenuItem: ContextMenuItem {
    private static let size = NSSize(width: 190, height: 194)
    private static let source = LoomScreenSource.bundled(id: "calls.participant.photos", bundle: .module)
    private let name: String
    init(_ peer: EngineRawPeer, context: any AccountContextProtocol) {
        name = peer.displayTitle
        super.init("")
        customImage = Self.makeSlot(peer: peer, context: context)
    }

    private static func makeSlot(peer: EngineRawPeer, context: any AccountContextProtocol) -> LoomViewSlot {
        #if DEBUG
        let document = try? source.developmentDocument()
        #else
        let document = try? source.bundledDocument()
        #endif
        guard let document, let environment = InputDataUIHooks.loomEnvironment(theme) else { return LoomViewSlot(LoomHostView(frame: size.bounds)) }
        let initialSize = NSSize(width: size.width + 2, height: size.height + 2)
        let gallery = ParticipantPhotoGallery(fallback: ParticipantPhotoLayer(size: initialSize, peer: peer, photo: nil, account: context.account))
        let page = LoomApplicationPage(id: "calls.participant.photos", document: document, context: environment.context, initialState: ["name": .string(peer.displayTitle)],
                                       frame: size.bounds, layers: gallery.layer(for:), trust: .app)
        guard let loom = page.platformView else { return LoomViewSlot(LoomHostView(frame: size.bounds)) }
        (loom.backgroundToken, loom.acceptsFocus, loom.autoresizingMask) = ("clear", false, [.width, .height])
        gallery.loadPhotos(peer: peer, context: context, size: initialSize, in: loom)
        loom.updateNow()
        return LoomViewSlot(loom, owner: page)
    }

    public override var rowFields: [String: Any] {
        let fields: [String: Value] = ["row": "media", "inert": true, "labelKey": "VoiceOver.Common.PhotoOf", "labelArgs": [.string(name)]]
        return fields
    }
}
