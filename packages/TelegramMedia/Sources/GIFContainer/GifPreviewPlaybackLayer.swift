import Foundation
import PlatformServices
import CoreMedia
import LoomCore
import FoundationUtils; import Colors
import LoomUI
import ObjcUtils
import SwiftSignalKit
import TelegramCore
import TelegramMediaImages
import TelegramMediaResources
import TelegramTheme
import TelegramUtils

public final class LoomMediaPlayerLayer: LoomLayerProvider {
    private let surface = MediaPlayerSurface()
    public let player: MediaPlayer
    public let resourceId: String
    public let source: String
    public var nativeContent: LoomHostLayer { surface.layer }
    public var playsMedia: Bool { true }
    private var playable = false
    public var locked = false { didSet { if locked != oldValue { applyPlayback() } } }
    private static let attached = NSMapTable<AnyObject, NSMutableDictionary>.weakToStrongObjects()
    public static func attach(source: String, resourceId: String, makePlayer: () -> MediaPlayer, to owner: AnyObject, current: LoomHostedLayerFactory?, install: (@escaping LoomHostedLayerFactory) -> Void) {
        let store: NSMutableDictionary
        if let existing = attached.object(forKey: owner) {
            store = existing
        } else {
            store = NSMutableDictionary()
            attached.setObject(store, forKey: owner)
            install { [weak store] element in (store?[element.style.image] as? LoomMediaPlayerLayer) ?? current?(element) }
        }
        if (store[source] as? LoomMediaPlayerLayer)?.resourceId != resourceId {
            store[source] = LoomMediaPlayerLayer(resourceId: resourceId, source: source, player: makePlayer())
        }
    }
    public init(resourceId: String, source: String, player: MediaPlayer) {
        (self.resourceId, self.source, self.player) = (resourceId, source, player)
        player.attachPlayerSurface(surface)
    }
    deinit { player.pause() }
    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) { surface.bounds = CGRect(origin: .zero, size: size) }
    public func setPlayable(_ playable: Bool) { self.playable = playable; applyPlayback() }
    private func applyPlayback() { if playable && !locked { player.play() } else { player.pause() } }
}

public final class GifPreviewPlaybackLayer: LoomLayerProvider {
    public let nativeContent: LoomHostLayer = SimpleLayer()
    public let playsMedia = true
    public let playbackVisibleAncestorID: String?
    private let thumbnail = LoomImageLoad()
    private let account: Account
    private let reference: FileMediaReference
    private let fetch = MetaDisposable()
    private let timebase = createTimebase()?.takeRetainedValue()
    private weak var host: PlatformHost?
    private var size: CGSize = .zero
    private var scale: CGFloat = 0
    private var movie: (manager: SoftwareVideoLayerFrameManager, display: SampleBufferLayer)?
    private var clock: LoomFrameLink?
    private var start: DispatchWorkItem?
    private var release: DispatchWorkItem?
    private var thumbnailImage: CGImage?
    private var didRender = false
    private var isPlayable = false
    #if DEBUG
    public private(set) var labEnqueuedFrames = 0
    #endif

    public init(account: Account, reference: FileMediaReference, playbackVisibleAncestorID: String? = nil) {
        (self.account, self.reference, self.playbackVisibleAncestorID) = (account, reference, playbackVisibleAncestorID)
        if let timebase { CMTimebaseSetRate(timebase, rate: 0) }
        if #available(macOS 10.15, *) { layer.cornerCurve = .continuous }
        layer.addSublayer(thumbnail.layer)
    }

    deinit {
        start?.cancel(); release?.cancel(); clock?.invalidate(); fetch.dispose(); movie?.display.layer.removeFromSuperlayer()
    }

    public func attached(to view: LoomHost?) {
        host = view as? PlatformHost
        thumbnail.didDisplay = { [weak host = view] image in if let host { LoomScopedImageCache.noteDisplayed(image, in: host) } }
        if view == nil { setPlayable(false) }
    }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        layer.cornerRadius = { if case let .record(c) = element.style.corners, let r = c["all"]?.asFiniteDouble { return CGFloat(r) }; return element.style.cornerRadius }()
        layer.masksToBounds = layer.cornerRadius > 0
        guard size.width > 0, size.height > 0, size != self.size || scale != self.scale else { return }
        let bounds = CGRect(origin: .zero, size: size)
        thumbnail.layer.frame = bounds
        movie?.display.layer.frame = bounds
        let arguments = TransformImageArguments(corners: LoomImageOptions(radius: 0), imageSize: (reference.media.dimensions?.size ?? size).aspectFilled(size), boundingSize: size)
        if !didRender {
            thumbnail.display(chatMessageVideo(account: account, fileReference: reference, scale: scale, autoFetchFullSize: true), arguments: arguments, cached: cachedMedia(media: reference.media, arguments: arguments, scale: scale), clear: self.size == .zero, cacheImage: { [reference] result in
                cacheMedia(result, media: reference.media, arguments: arguments, scale: System.backingScale)
            })
        }
        if self.size == .zero { fetch.set(fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: reference.userLocation, userContentType: reference.userContentType, reference: reference.resourceReference(reference.media.resource), statsCategory: .file).start()) }
        (self.size, self.scale) = (size, scale)
    }

    public func setPlayable(_ playable: Bool) {
        isPlayable = playable
        if playable, host?.hostWindow?.isKeyWindow == true {
            guard clock == nil, start == nil else { return }
            let start = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.start = nil
                guard self.isPlayable, let host = self.host, host.hostWindow?.isKeyWindow == true, !host.exposedBounds.isEmpty else { return }
                self.startMovie()
            }
            self.start = start
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: start)
        } else {
            start?.cancel(); start = nil; clock?.invalidate(); clock = nil
            if let timebase { CMTimebaseSetRate(timebase, rate: 0) }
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

    private func startMovie() {
        guard let timebase else { return }
        release?.cancel(); release = nil
        if movie == nil {
            let display = takeSampleBufferLayer()
            (display.layer.videoGravity, display.layer.backgroundColor, display.layer.frame) = (.resizeAspectFill, PlatformColor.clear.cgColor, CGRect(origin: .zero, size: size))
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
        clock = LoomScreenFrames.shared.link(maxFps: 25, { [weak self] _ in self?.movie?.manager.tick(timestamp: CMTimebaseGetTime(timebase).seconds) })
        CMTimebaseSetRate(timebase, rate: 1)
    }

    private func removeMovie() { movie?.display.layer.removeFromSuperlayer(); movie = nil; restoreThumbnail() }

    private func restoreThumbnail() { if didRender, thumbnail.image == nil { thumbnail.image = thumbnailImage }; didRender = false }
}
