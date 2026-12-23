import TelegramCore
import Postbox
import SwiftSignalKit
import LoomUI; import PlatformServices; import FoundationUtils
import Foundation
import LoomCore
import TelegramMedia
import LottiePlayer
import TelegramTheme
import TelegramContext
import TelegramUtils
import TelegramMediaImages

class MGalleryVideoItem: MGalleryItem {
    var startTime: TimeInterval = 0
    private let playback: SVideoController
    private let playbackRetention = GalleryPlaybackRetention()
    private var isPausedGlobalPlayer = false
    private let updateMagnifyDisposable = MetaDisposable()
    private let rotateDisposable = MetaDisposable()
    private let dimensionsDisposable = MetaDisposable()
    private var examinatedSize: CGSize?

    func videoQualityState() -> (current: Int, preferred: UniversalVideoContentVideoQuality, available: [Int])? {
        playback.isLoaded ? playback.mediaPlayer.videoQualityState() : nil
    }

    override init(_ context: any AccountContextProtocol, _ entry: GalleryEntry, _ pagerSize: CGSize) {
        playback = SVideoController(context: context, reference: entry.reference(for: entry.file!), message: entry.message, isProtected: entry.isProtected, isControlsLimited: entry.message?.adAttribute != nil)
        super.init(context, entry, pagerSize)

        rotateDisposable.set((rotate.get() |> deliverOnMainQueue).start(next: { [weak self] orientation in
            guard let self, orientation != nil || self.playback.isLoaded else { return }
            let view = self.playback.view
            self.applyMediaRotation(orientation, to: view) { turn in
                view.rotation = GalleryVideoRotation(degrees: turn?.viewRotationDegrees ?? 0) { image in
                    turn.flatMap { LoomImageTransform.undoOrientation($0, of: image) } ?? image
                }
            }
        }))

        playback.togglePictureInPictureImpl = { [weak self] enter, control in
            guard let self else { return }
            if enter, let viewer {
                let origin = control.view.window?.convertToScreen(control.view.convert(control.view.bounds, to: nil)).origin ?? Platform.current.input.mouseLocation
                for item in viewer.pager.items where item !== self { item.releaseResources() }
                closeGalleryViewer(false)
                showPipVideo(control: control, viewer: viewer, item: self, origin: origin)
            } else if !enter {
                exitPictureInPicture()
            }
        }
    }

    deinit {
        [updateMagnifyDisposable, rotateDisposable, dimensionsDisposable].forEach { $0.dispose() }
    }

    override func singleView() -> LoomHost { playback.view }
    override var maxMagnify: CGFloat { min(pagerSize.width / sizeValue.width, pagerSize.height / sizeValue.height) }
    override var status: Signal<MediaResourceStatus, NoError> { media.isStreamable ? .single(.Local) : realStatus }
    override var realStatus: Signal<MediaResourceStatus, NoError> { resourceFileStatus(media) }
    var media: TelegramMediaFile { entry.file! }
    var dimensions: CGSize? { examinatedSize ?? media.dimensions?.size ?? media.previewRepresentations.last?.dimensions.size }
    override var notFittedSize: CGSize { dimensions?.fitted(pagerSize) ?? pagerSize }
    override var sizeValue: CGSize { galleryVideoSize(dimensions) }
    var isFullscreen: Bool { playback.isFullscreen }
    override func toggleFullScreen() { playback.toggleFullScreen() }
    override func togglePlayerOrPause() { playback.playOrPause() }
    func pause() { playback.pause() }

    private func releasePlayerIfDistant() {
        let playback = self.playback
        playbackRetention.requestRelease(isLoaded: playback.isLoaded, isPictureInPicture: playback.isPictureInPicture || playback.style == .pictureInPicture, isFullscreen: playback.isFullscreen, position: {
            playback.playbackPosition ?? (0, 0)
        }, release: {
            playback.releasePlayer(resumeAt: playbackRetention.resumeTimestamp ?? 0)
        })
    }

    private func restorePlayerIfNeeded() {
        playbackRetention.cancelPendingRelease()
        if let timestamp = playbackRetention.restore() { playback.restorePlayer(resumeAt: timestamp) }
    }

    override func appear(for view: PlatformHost?) {
        super.appear(for: view)
        pausepip()
        isPausedGlobalPlayer = GalleryHooks.shared.pauseGlobalAudio(context)
        playbackRetention.appeared()
        restorePlayerIfNeeded()
        playback.play(startTime)
        playback.activate()
        startTime = 0
        updateMagnifyDisposable.set((magnify.get() |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.playback.unhideControlsIfNeeded()
        }))
    }

    func deactivateMediaControls() {
        if !playback.isPictureInPicture { playback.deactivateMediaControls() }
    }

    override func disappear(for view: PlatformHost?) {
        super.disappear(for: view)
        deactivateMediaControls()
        if isPausedGlobalPlayer { GalleryHooks.shared.resumeGlobalAudio(context) }
        if playback.isLoaded {
            if playback.style != .pictureInPicture { playback.pause() }
            playback.deactivate()
        }
        updateMagnifyDisposable.set(nil)
        if playbackRetention.disappeared() { releasePlayerIfDistant() }
    }

    private func requestDimensions() {
        guard media.dimensions == nil, examinatedSize == nil else { return }
        dimensionsDisposable.set((context.account.postbox.mediaBox.resourceData(media.resource)
            |> filter { $0.complete }
            |> take(1)
            |> mapToSignal { [weak self] resource -> Signal<(LoomPixelImage?, CGSize?), NoError> in
                guard let self else { return .single((nil, nil)) }
                var sourceSize: CGSize?
                return isolatedMediaThumbnail(path: resource.storagePath, maximumSize: CGSize(width: 800, height: 800), identity: self.media.resource.id.stringRepresentation, sourceSize: { sourceSize = $0 })
                    |> map { ($0, sourceSize) }
            }
            |> deliverOnMainQueue).start(next: { [weak self] image, sourceSize in
                guard let self, self.hasRequested, let image, let sourceSize else { return }
                self.examinatedSize = sourceSize
                self.size.set(.single(self.sizeValue))
                self.image.set(.single(self.orientedPreview(image, orientation: nil, size: self.sizeValue, preserveNilOrientation: false)))
            }))
    }

    override func releaseResources() {
        releasePlayerIfDistant()
        guard playback.style != .pictureInPicture else { return }
        dimensionsDisposable.set(nil)
        releaseRequestedImage()
    }

    override func request(immediately: Bool) {
        guard lockdownAllowsRequest else { return }
        super.request(immediately: immediately)
        restorePlayerIfNeeded()
        guard !hasRequested else { return }
        hasRequested = true
        requestDimensions()
        let signal = chatMessageVideo(account: context.account, fileReference: entry.reference(for: media), scale: System.backingScale, synchronousLoad: true, noVideoCover: true)
        let size = sizeValue
        let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: size, resizeMode: .none)
        let result = signal |> mapToThrottled { data -> Signal<LoomPixelImage?, NoError> in
            Signal<ImageDataTransformation, NoError> { subscriber in
                let prepared = {
                    subscriber.putNext(data)
                    subscriber.putCompletion()
                }
                if let prepare = data.prepare { prepare(arguments, data.data, prepared) } else { prepared() }
                return EmptyDisposable
            } |> deliverOn(graphicsThreadPool) |> map { $0.execute(arguments, $0.data)?.makeImage() }
        }
        bindResourcePath(media.resource, extension: kMediaVideoExt)
        if media.previewRepresentations.isEmpty {
            image.set(.single(.image(nil, nil)) |> deliverOnMainQueue)
        } else {
            publishBackingPreview(result)
        }
        fetch()
    }

    override func fetch() {
        guard !media.isStreamable else { return }
        if let parent = entry.message {
            _ = messageMediaFileInteractiveFetched(context: context, messageId: parent.id, messageReference: .init(parent), file: media, userInitiated: true).start()
        } else {
            _ = freeMediaFileInteractiveFetched(context: context, fileReference: FileMediaReference.standalone(media: media)).start()
        }
    }
}
