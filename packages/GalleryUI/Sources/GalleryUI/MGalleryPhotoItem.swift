import Foundation; import TelegramCore

import Postbox
import SwiftSignalKit
import LoomUI; import LoomCore; import PlatformServices
import TelegramTheme
import TelegramContext
import TelegramUtils
import TelegramMediaImages
import TelegramMedia

import MediaPlayerCore
import FoundationUtils

struct GalleryPhotoPreviewSize {
    let base: NSSize
    let magnification: CGFloat

    var renderSize: NSSize {
        let size = NSSize(width: ceil(base.width * magnification), height: ceil(base.height * magnification))
        let limit = CGFloat(8192)
        if max(size.width, size.height) > limit {
            return size.aspectFitted(NSSize(width: limit, height: limit))
        }
        return size
    }

    func correctedSize(decoded: NSSize, scale: CGFloat) -> NSSize? {
        guard magnification == 1, decoded.width > 0, decoded.height > 0 else { return nil }
        let fitted = decoded.aspectFitted(base)
        guard abs(fitted.width - base.width) > 1 || abs(fitted.height - base.height) > 1 else { return nil }
        return NSSize(width: decoded.width * scale, height: decoded.height * scale)
    }
}

class MGalleryPhotoItem: MGalleryItem {
    let media: TelegramMediaImage
    private let representation: TelegramMediaImageRepresentation
    private let livePhotoVideo: TelegramMediaFile?
    private var livePhotoPlayer: MediaPlayer?
    private weak var livePhotoPlayerView: MediaPlayerView?
    private var didAutoplayLivePhoto = false
    private var isRotated = false
    private(set) var isLivePlaybackActive = false
    private var isLiveAutoplaying = false
    private let livePlaying = ValuePromise<Bool>(false, ignoreRepeated: true)
    private var livePhotoViewDisposable: Disposable?
    private let livePhotoStatusDisposable = MetaDisposable()
    private var livePhotoRotateDisposable: Disposable?
    private let livePhotoFetching = MetaDisposable()
    private let livePhotoRetention = GalleryPlaybackRetention()
    private var livePhotoPlayerUsed = false

    override init(_ context: any AccountContextProtocol, _ entry: GalleryEntry, _ pagerSize: NSSize) {
        switch entry {
        case let .message(entry):
            let message = entry.message!
            let media = message.anyMedia ?? message.effectiveMedia.first(where: { $0 is TelegramMediaImage || ($0 as? TelegramMediaFile)?.isGraphicFile == true }) ?? message.effectiveMedia.first
            if let webpage = media as? TelegramMediaWebpage {
                guard case let .Loaded(content) = webpage.content, let resolved = content.image ?? content.file.map(Self.photoMedia) else {
                    fatalError("image for webpage not found")
                }
                self.media = resolved
            } else {
                self.media = Self.photoMedia(media!)
            }
        case let .instantMedia(media, _):
            self.media = media.media as! TelegramMediaImage
        case let .media(media, _, _):
            self.media = Self.photoMedia(media)
        default:
            fatalError("photo item not supported entry type")
        }
        self.representation = media.representationForDisplayAtSize(PixelDimensions(NSMakeSize(1280, 1280)))!
        self.livePhotoVideo = entry.message?.containsSecretMedia == false ? media.video : nil
        super.init(context, entry, pagerSize)

        if let video = livePhotoVideo {
            self.livePhotoPlayer = makeLivePhotoPlayer(video)
            livePhotoViewDisposable = view.get().start(next: { [weak self] view in
                if let playerView = view.childHosts.compactMap({ $0 as? MediaPlayerView }).first {
                    self?.livePhotoPlayerView = playerView
                    self?.livePhotoPlayer?.attachPlayerView(playerView)
                }
            })
            livePhotoRotateDisposable = rotate.get().start(next: { [weak self] orientation in
                self?.isRotated = orientation != nil
                if orientation != nil { self?.stopLivePhoto(animated: false) }
            })
        }
    }

    private static func photoMedia(_ media: Media) -> TelegramMediaImage {
        guard let file = media as? TelegramMediaFile else { return media as! TelegramMediaImage }
        var representations = file.previewRepresentations
        representations.append(TelegramMediaImageRepresentation(
            dimensions: file.dimensions ?? PixelDimensions(0, 0), resource: file.resource,
            progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false
        ))
        return TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: representations,
                                  immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func makeLivePhotoPlayer(_ video: TelegramMediaFile) -> MediaPlayer {
        let fileReference = entry.reference(for: video)
        let player = MediaPlayer(postbox: context.account.postbox, userLocation: fileReference.userLocation, userContentType: fileReference.userContentType, reference: fileReference.resourceReference(video.resource), streamable: video.isStreamable, video: true, preferSoftwareDecoding: false, enableSound: false, fetchAutomatically: false, appliesContentFilter: false)
        livePhotoStatusDisposable.set((player.status |> deliverOnMainQueue).start(next: { [weak self] status in
            switch status.status {
            case .playing: self?.setLivePhotoVideoVisible(true, animated: true)
            case .paused: self?.setLivePhotoVideoVisible(false, animated: true)
            case .buffering: break
            }
        }))
        return player
    }

    private static func makeLivePhotoPlayerView(frame: NSRect) -> MediaPlayerView {
        let playerView = MediaPlayerView()
        playerView.setVideoGravity(.resizeAspectFill)
        playerView.autoresizingMask = [.width, .height]
        playerView.frame = frame
        playerView.layer?.opacity = 0
        playerView.layer?.zPosition = 1
        return playerView
    }

    private func releaseLivePhotoPlayerIfDistant() {
        guard let video = livePhotoVideo else { return }
        livePhotoRetention.requestRelease(isLoaded: livePhotoPlayerUsed, isPictureInPicture: false, isFullscreen: false, position: { (0, 0) }, release: {
            let previous = self.livePhotoPlayer
            let player = makeLivePhotoPlayer(video)
            self.livePhotoPlayer = player
            self.livePhotoPlayerUsed = false
            self.isLivePlaybackActive = false
            self.isLiveAutoplaying = false
            self.livePlaying.set(false)
            previous?.pause()
            if let current = self.livePhotoPlayerView, let superview = current.superview {
                let playerView = Self.makeLivePhotoPlayerView(frame: current.frame)
                superview.replaceSubview(current, with: playerView)
                self.livePhotoPlayerView = playerView
                player.attachPlayerView(playerView)
            }
            _ = self.livePhotoRetention.restore()
        })
    }

    var isLivePhoto: Bool { livePhotoVideo != nil }
    var isLivePlaying: Bool { isLivePlaybackActive || isLiveAutoplaying }
    var livePlayingValue: Signal<Bool, NoError> { livePlaying.get() }
    override var status: Signal<MediaResourceStatus, NoError> { chatMessagePhotoStatus(account: context.account, photo: media) }
    override var backgroundColor: LoomColor { entry.isProtected(cachedData: cachedPeerData) ? PlatformColor.clear.cgColor : theme.colors.transparentBackground }

    func toggleLivePlayback() {
        if isLivePlaying { stopLivePhoto(animated: true) } else { setLivePlayback(true) }
    }

    func setLivePlayback(_ active: Bool) {
        guard let player = livePhotoPlayer, isLivePlaybackActive != active else { return }
        guard active else {
            stopLivePhoto(animated: true)
            return
        }
        guard !isRotated else { return }
        isLivePlaybackActive = true
        isLiveAutoplaying = false
        livePhotoPlayerUsed = true
        livePlaying.set(true)
        player.actionAtEnd = .loop(nil)
        player.playOnceWithSound(playAndRecord: false)
    }

    private func stopLivePhoto(animated: Bool) {
        guard let player = livePhotoPlayer, livePhotoPlayerUsed else { return }
        isLivePlaybackActive = false
        isLiveAutoplaying = false
        livePlaying.set(false)
        player.actionAtEnd = .stop
        player.setSoundEnabled(false)
        player.seek(timestamp: 0, play: false)
        setLivePhotoVideoVisible(false, animated: animated)
    }

    private func setLivePhotoVideoVisible(_ visible: Bool, animated: Bool) {
        guard let layer = livePhotoPlayerView?.layer else { return }
        let opacity: Float = visible ? 1 : 0
        guard layer.opacity != opacity else { return }
        layer.opacity = opacity
        if animated { layer.animateAlpha(from: visible ? 0 : 1, to: CGFloat(opacity), duration: 0.2) }
    }

    override func singleView() -> LoomHost {
        let view = super.singleView()
        if livePhotoVideo != nil { (view as? LoomPlatformView)?.addSubview(Self.makeLivePhotoPlayerView(frame: view.bounds)) }
        return view
    }

    override func appear(for view: PlatformHost?) {
        super.appear(for: view)
        livePhotoRetention.appeared()
        if let player = livePhotoPlayer, !didAutoplayLivePhoto, !isRotated {
            didAutoplayLivePhoto = true
            isLiveAutoplaying = true
            livePhotoPlayerUsed = true
            livePlaying.set(true)
            player.actionAtEnd = .action({ [weak self] in
                Queue.mainQueue().async {
                    guard let self, self.isLiveAutoplaying else { return }
                    self.isLiveAutoplaying = false
                    self.livePlaying.set(self.isLivePlaying)
                }
            })
            player.seek(timestamp: 0, play: true)
        }
    }

    override func disappear(for view: PlatformHost?) {
        super.disappear(for: view)
        stopLivePhoto(animated: false)
        if livePhotoRetention.disappeared() { releaseLivePhotoPlayerIfDistant() }
    }

    override var sizeValue: NSSize {
        guard let largest = media.representations.last else { return NSZeroSize }
        return (modifiedSize ?? largest.dimensions.size).fitted(pagerSize)
    }

    func smallestValue(for size: NSSize) -> NSSize {
        guard let largest = media.representations.last else { return pagerSize }
        if let modifiedSize, modifiedSize.width / modifiedSize.height != largest.dimensions.size.width / largest.dimensions.size.height {
            return modifiedSize.fitted(size)
        }
        return largest.dimensions.size.fitted(size)
    }

    override func request(immediately: Bool) {
        guard lockdownAllowsRequest else { return }
        livePhotoRetention.cancelPendingRelease()
        guard !hasRequested else { return }
        hasRequested = true
        let context = self.context
        let entry = self.entry
        let media = self.media

        let sizeValue: Signal<NSSize, NoError> = size.get() |> map {
            NSMakeSize(floorToScreenPixels(System.backingScale, $0.width), floorToScreenPixels(System.backingScale, $0.height))
        } |> distinctUntilChanged(isEqual: ==)

        let signal = combineLatest(sizeValue, rotate.get()) |> mapToSignal { [weak self] size, orientation -> Signal<(NSSize, GalleryTurn?), NoError> in
            guard let self else { return .complete() }
            var size = size
            if (self.sizeValue.width > self.sizeValue.height && size.width < size.height)
                || (self.sizeValue.width < self.sizeValue.height && size.width > size.height) {
                size = NSMakeSize(size.height, size.width)
            }
            var newSize = self.smallestValue(for: size)
            if orientation?.isQuarterTurn == true { newSize = self.rotatedSize(newSize) }
            return .single((newSize, orientation))
        }

        let result = combineLatest(signal, magnify.get() |> distinctUntilChanged) |> mapToSignal { [weak self] data, magnify -> Signal<(GPreviewValue, NSSize?), NoError> in
            let (size, orientation) = data
            return chatGalleryPhoto(account: context.account, imageReference: entry.reference(for: media), scale: System.backingScale, synchronousLoad: true, drawChessboard: true)
                |> deliverOn(graphicsThreadPool)
                |> map { [weak self] transform in
                    let preview = GalleryPhotoPreviewSize(base: size, magnification: magnify)
                    let renderSize = preview.renderSize
                    let image = transform(TransformImageArguments(corners: LoomImageOptions(), imageSize: renderSize, boundingSize: renderSize))
                    let corrected = orientation == nil ? image.flatMap { preview.correctedSize(decoded: $0.size, scale: System.backingScale) } : nil
                    let value = self?.orientedPreview(image, orientation: orientation, size: preview.base, preserveNilOrientation: true) ?? .image(nil, orientation)
                    return (value, corrected)
                }
        }
        bindResourcePath(representation.resource, extension: kMediaImageExt)
        image.set(result |> deliverOnMainQueue |> map { [weak self] value, corrected in
            if let corrected { self?.modifiedSize = corrected }
            return value
        })
        fetch()
    }

    override func fetch() {
        if let message = entry.message, let file = message.anyMedia as? TelegramMediaFile {
            fetching.set(messageMediaFileInteractiveFetched(context: context, messageId: message.id, messageReference: .init(message), file: file, userInitiated: true).start())
        } else {
            fetching.set(chatMessagePhotoInteractiveFetched(account: context.account, imageReference: entry.reference(for: media)).start())
        }
        if let video = livePhotoVideo, let message = entry.message {
            livePhotoFetching.set(messageMediaFileInteractiveFetched(context: context, messageId: message.id, messageReference: .init(message), file: video, userInitiated: true).start())
        }
    }

    override func export(for window: PlatformWindow) -> MediaExport? {
        if let file = entry.file, file.resource.id == media.representations.last?.resource.id { return export(file, for: window) }
        return MediaExport(entry.reference(for: media), from: context.account.postbox, for: window)
    }

    override func releaseResources() {
        releaseLivePhotoPlayerIfDistant()
        stopLivePhoto(animated: false)
        releaseRequestedImage()
    }

    deinit {
        [livePhotoViewDisposable, livePhotoStatusDisposable, livePhotoRotateDisposable, livePhotoFetching].forEach { $0?.dispose() }
    }
}
