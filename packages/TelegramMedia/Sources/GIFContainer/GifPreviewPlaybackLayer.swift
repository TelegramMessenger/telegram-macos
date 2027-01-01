import Foundation
import PlatformServices
import GIFTiming
import LoomApp; import LoomCore
import FoundationUtils; import Colors
import LoomUI
import LoomSignalBridge
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramMediaImages
import TelegramMediaResources
import TelegramTheme
import TelegramUtils

public final class LoomMediaPlayerLayer: LoomSlotLayer {
    private let surface = MediaPlayerSurface(hidesUntilReady: true)
    private let photos = MetaDisposable()
    private var player: MediaPlayer?, playable = false
    public var nativeContent: LoomHostLayer { surface.layer }
    public var playsMedia: Bool { true }

    public static func avatarVideo(context: any AccountContextProtocol, peer: EngineRawPeer) -> Signal<TelegramMediaImage.VideoRepresentation?, NoError> {
        context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.PersonalPhoto(id: peer.id), TelegramEngine.EngineData.Item.Peer.Photo(id: peer.id)) |> mapToSignal { personal, photo in
            if let image = (personal.knownValue ?? nil) ?? (photo.knownValue ?? nil), let video = image.videoRepresentations.last { return .single(video) }
            return peerPhotos(context: context, peerId: peer.id) |> map { $0.first?.image.videoRepresentations.last }
        } |> distinctUntilChanged(isEqual: { $0?.resource.id == $1?.resource.id })
    }

    public init(context: any AccountContextProtocol, peer: EngineRawPeer, video: TelegramMediaImage.VideoRepresentation? = nil) {
        let stream: Signal<TelegramMediaImage.VideoRepresentation?, NoError> = video.map { .single($0) } ?? Self.avatarVideo(context: context, peer: peer)
        photos.set((stream |> deliverOnMainQueue).start(next: { [weak self, account = context.account] video in
            guard let self else { return }
            if let player = self.player { player.pause(); self.surface.detachPlayer(); self.player = nil }
            guard let video else { return }
            let reference: MediaResourceReference = PeerReference(peer).map { .avatar(peer: $0, resource: video.resource) } ?? .standalone(resource: video.resource)
            let player = MediaPlayer(engine: TelegramEngine(account: account), userLocation: .peer(peer.id), userContentType: .avatar, reference: reference, streamable: true, video: true, preferSoftwareDecoding: false, enableSound: false, fetchAutomatically: true)
            player.actionAtEnd = .loop(nil)
            if let time = video.startTimestamp { player.seek(timestamp: time) }
            self.player = player; player.attachPlayerSurface(self.surface)
            if self.playable { player.play() }
        }))
    }
    deinit { photos.dispose(); player?.pause() }
    public func updateSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) { surface.bounds = CGRect(origin: .zero, size: size) }
    public func setPlayable(_ playable: Bool) { self.playable = playable; if playable { player?.play() } else { player?.pause() } }
}

public final class GifPreviewPlaybackLayer: LoomSlotLayer {
    public let content = SimpleLayer()
    public var nativeContent: LoomHostLayer { content }
    public let playsMedia = true
    public let playbackVisibleAncestorID: String?
    public var startDelay: TimeInterval = 0.05
    private let needsKeyWindow: Bool
    private struct Shown { weak var layer: GifPreviewPlaybackLayer? }
    private static var shown: [ObjectIdentifier: Shown] = [:]
    private var shownIn: ObjectIdentifier?
    private let thumbnail = LoomImageLoad()
    private let account: Account
    private let reference: FileMediaReference
    private let fetch = MetaDisposable()
    private let playbackClock = GIFPlaybackClock()
    private weak var host: PlatformHost?
    private var size: CGSize = .zero
    private var scale: CGFloat = 0
    private var movie: (manager: SoftwareVideoLayerFrameManager, display: SampleBufferLayer)?
    private var clock: LoomFrameLink?
    private var start: DispatchWorkItem?
    private var release: DispatchWorkItem?
    private var thumbnailImage: LoomPixelImage?
    private var didRender = false
    private var isPlayable = false
    #if DEBUG
    public private(set) var labEnqueuedFrames = 0
    #endif

    public init(account: Account, reference: FileMediaReference, playbackVisibleAncestorID: String? = nil, needsKeyWindow: Bool = true) {
        self.needsKeyWindow = needsKeyWindow
        (self.account, self.reference, self.playbackVisibleAncestorID) = (account, reference, playbackVisibleAncestorID)
        if #available(macOS 10.15, *) { layer.cornerCurve = .continuous }
        layer.addSublayer(thumbnail.layer)
    }

    deinit {
        start?.cancel(); release?.cancel(); clock?.invalidate(); fetch.dispose(); movie?.display.layer.removeFromSuperlayer()
        if let shownIn, Self.shown[shownIn]?.layer == nil { Self.shown[shownIn] = nil }
    }

    public func offerSnapshot(for host: LoomHostLayer) {
        shownIn = ObjectIdentifier(host)
        Self.shown[ObjectIdentifier(host)] = Shown(layer: self)
    }

    public static func snapshot(for host: LoomHostLayer?) -> LoomPixelImage? {
        guard let host, let player = shown[ObjectIdentifier(host)]?.layer else { return nil }
        return player.movie?.display.picture(filling: player.size) ?? player.thumbnail.image ?? player.thumbnailImage
    }

    public func attached(to view: LoomHost?) {
        host = view as? PlatformHost
        thumbnail.didDisplay = { [weak host = view] image in if let host { LoomScopedImageCache.noteDisplayed(image, in: host) } }
        if view == nil { setPlayable(false) }
    }

    public func updateSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        layer.cornerRadius = { if case let .record(c) = slot.corners, let r = c["all"]?.asFiniteDouble { return CGFloat(r) }; return slot.cornerRadius }()
        layer.masksToBounds = layer.cornerRadius > 0
        guard size.width > 0, size.height > 0, size != self.size || scale != self.scale else { return }
        let bounds = CGRect(origin: .zero, size: size)
        thumbnail.layer.frame = bounds
        movie?.display.layer.frame = bounds
        let arguments = TransformImageArguments(corners: LoomImageOptions(radius: 0), imageSize: (reference.media.dimensions?.size ?? size).aspectFilled(size), boundingSize: size)
        if !didRender || !needsKeyWindow {
            thumbnail.display(chatMessageVideo(account: account, fileReference: reference, scale: scale, autoFetchFullSize: true), arguments: arguments, cached: cachedMedia(media: reference.media, arguments: arguments, scale: scale), clear: self.size == .zero, cacheImage: { [reference] result in
                cacheMedia(result, media: reference.media, arguments: arguments, scale: scale)
            })
        }
        if self.size == .zero { fetch.set(TelegramEngine(account: account).resources.fetch(reference: reference.resourceReference(reference.media.resource), userLocation: reference.userLocation, userContentType: reference.userContentType, statsCategory: .file).start()) }
        (self.size, self.scale) = (size, scale)
    }

    public func fit(_ bounds: CGRect) {
        (layer.frame, thumbnail.layer.frame) = (bounds, bounds)
        movie?.display.layer.frame = bounds
    }

    public func setPlayable(_ playable: Bool) {
        isPlayable = playable
        if playable, canPlay {
            guard clock == nil, start == nil else { return }
            let start = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.start = nil
                guard self.isPlayable, self.canPlay, !self.needsKeyWindow || self.host?.exposedBounds.isEmpty == false else { return }
                self.startMovie()
            }
            self.start = start
            if startDelay > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + startDelay, execute: start) } else { start.perform() }
        } else {
            start?.cancel(); start = nil; clock?.invalidate(); clock = nil
            playbackClock.pause()
            guard host?.hostWindow != nil, layer.superlayer != nil else { release?.cancel(); release = nil; removeMovie(); return }
            guard movie != nil, release == nil else { return }
            let release = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.release = nil
                if self.clock == nil { self.removeMovie() }
            }
            self.release = release
            DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: release)
        }
    }

    private var canPlay: Bool {
        guard let window = host?.hostWindow else { return false }
        return !needsKeyWindow || window.isKeyWindow
    }

    private func startMovie() {
        release?.cancel(); release = nil
        if movie == nil {
            let display = takeSampleBufferLayer()
            display.video?.gravity = .resizeAspectFill
            (display.layer.backgroundColor, display.layer.frame) = (PlatformColor.clear.cgColor, thumbnail.layer.frame)
            layer.addSublayer(display.layer)
            let manager = SoftwareVideoLayerFrameManager(account: account, fileReference: reference, layerHolder: display)
            movie = (manager, display)
            manager.onRender = { [weak self, weak manager] in
                guard let self, self.movie?.manager === manager else { return }
                #if DEBUG
                self.labEnqueuedFrames += 1
                #endif
                if let image = self.thumbnail.image { self.thumbnailImage = image; self.thumbnail.clear(); self.didRender = true }
            }
            manager.onFailure = { [weak self, weak manager] in guard let self, self.movie?.manager === manager else { return }; self.restoreThumbnail() }
            manager.start()
        }
        clock = LoomScreenFrames.shared.link(maxFps: 25, { [weak self] _ in
            guard let self else { return }
            self.movie?.manager.tick(timestamp: self.playbackClock.seconds)
        })
        playbackClock.resume()
    }

    private func removeMovie() { movie?.display.layer.removeFromSuperlayer(); movie = nil; restoreThumbnail() }

    private func restoreThumbnail() { if didRender, thumbnail.image == nil { thumbnail.image = thumbnailImage }; didRender = false }
}
