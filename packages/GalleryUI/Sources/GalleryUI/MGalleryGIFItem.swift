import Foundation
import TelegramCore
import MediaPlayerCore
import Postbox
import SwiftSignalKit
import PlatformServices; import FoundationUtils
import LoomUI
import TelegramTheme
import TelegramContext
import TelegramUtils
import TelegramMediaImages
import TelegramMedia

final class MGalleryGIFContainerView {
    private static let policy = GalleryInteractionPolicy()
    private(set) var player = MediaPlayerView(backgroundThread: true)

    let binding = MetaDisposable()
    var rotation: CGImagePropertyOrientation? {
        didSet { if oldValue != rotation { layout() } }
    }

    deinit { binding.dispose() }

    func replacePlayerView() -> MediaPlayerView {
        let previous = player
        let player = MediaPlayerView(backgroundThread: true)
        player.layerContentsRedrawPolicy = .duringViewResize
        self.player = player
        previous.superview?.replaceSubview(previous, with: player)
        layout()
        return player
    }

    func layout() {
        guard let bounds = player.superview?.bounds else { return }
        player.frameCenterRotation = 0
        player.frame = Self.policy.gifPlayerFrame(size: bounds.size, quarterTurn: rotation?.isQuarterTurn == true)
        player.frameCenterRotation = rotation?.viewRotationDegrees ?? 0
    }
}

class MGalleryGIFItem: MGalleryItem {
    private var mediaPlayer: MediaPlayer!
    private let playbackRetention = GalleryPlaybackRetention()
    private var hasPlayed = false
    private weak var containerView: MGalleryGIFContainerView?

    override init(_ context: any AccountContextProtocol, _ entry: GalleryEntry, _ pagerSize: NSSize) {
        super.init(context, entry, pagerSize)
        self.mediaPlayer = makeMediaPlayer()
    }

    private func makeMediaPlayer() -> MediaPlayer {
        let fileReference = entry.reference(for: media)
        let player = MediaPlayer(postbox: context.account.postbox, userLocation: entry.resourceUserLocation, userContentType: .video, reference: fileReference.resourceReference(media.resource), streamable: media.isStreamable, video: true, preferSoftwareDecoding: false, enableSound: false, fetchAutomatically: false, appliesContentFilter: false)
        player.actionAtEnd = .loop(nil)
        return player
    }

    private func releasePlayerIfDistant() {
        playbackRetention.requestRelease(isLoaded: hasPlayed, isPictureInPicture: false, isFullscreen: false, position: {
            var position: (timestamp: Double, duration: Double) = (0, 0)
            _ = (mediaPlayer.status |> take(1)).start(next: { position = ($0.timestamp, $0.duration) })
            return position
        }, release: {
            let previous = self.mediaPlayer
            self.mediaPlayer = makeMediaPlayer()
            self.hasPlayed = false
            previous?.pause()
            if let containerView = self.containerView {
                self.mediaPlayer.attachPlayerView(containerView.replacePlayerView())
            }
        })
    }

    override func appear(for view: PlatformHost?) {
        super.appear(for: view)
        playbackRetention.appeared()
        hasPlayed = true
        if let timestamp = playbackRetention.restore(), timestamp > 0 {
            mediaPlayer.seek(timestamp: timestamp, play: true)
        } else {
            mediaPlayer.play()
        }
    }

    override func disappear(for view: PlatformHost?) {
        super.disappear(for: view)
        mediaPlayer.pause()
        if playbackRetention.disappeared() { releasePlayerIfDistant() }
    }

    override var status: Signal<MediaResourceStatus, NoError> { resourceFileStatus(media) }
    override func singleView() -> LoomHost {
        let slot = LoomLayerSlot(interactive: true)
        let container = MGalleryGIFContainerView()
        container.player.layerContentsRedrawPolicy = .duringViewResize
        slot.view.autoresizesSubviews = false
        slot.view.addSubview(container.player)
        slot.onResize = { _ in container.layout() }
        let active = view.get() |> map { [weak container] view in container?.player.superview === view }
        container.binding.set((combineLatest(rotate.get(), active) |> deliverOnMainQueue).start(next: { [weak self, weak container] orientation, active in
            guard active, let self, let container, let view = container.player.superview else { return }
            if self.containerView !== container {
                self.containerView = container
                self.mediaPlayer.attachPlayerView(container.player)
            }
            self.applyMediaRotation(orientation, to: view) { container.rotation = $0 }
        }))
        return slot.view
    }
    override var sizeValue: NSSize { galleryVideoSize(media.dimensions?.size) }

    var media: TelegramMediaFile {
        switch entry {
        case let .message(entry):
            let resolved = entry.message!.media.first ?? entry.message!.effectiveMedia.first
            if let file = resolved as? TelegramMediaFile { return file }
            if let webpage = resolved as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content { return content.file! }
            fatalError("")
        case let .instantMedia(media, _):
            return media.media as! TelegramMediaFile
        case let .photo(_, _, photo, _, _, _, _, _, _):
            let video = photo.videoRepresentations.last!
            return TelegramMediaFile(fileId: photo.imageId, partialReference: nil, resource: video.resource, previewRepresentations: photo.representations, videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: video.resource.size, attributes: [.Video(duration: 0, size: PixelDimensions(640, 640), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
        case let .media(media, _, _):
            return media as! TelegramMediaFile
        }
    }

    override func releaseResources() {
        releasePlayerIfDistant()
        releaseRequestedImage()
    }

    override func request(immediately: Bool) {
        guard lockdownAllowsRequest else { return }
        super.request(immediately: immediately)
        playbackRetention.cancelPendingRelease()
        guard !hasRequested else { return }
        hasRequested = true
        let size = media.dimensions?.size.fitted(pagerSize) ?? sizeValue
        let signal = chatMessageVideo(account: context.account, fileReference: entry.reference(for: media), scale: System.backingScale)
        bindResourcePath(media.resource, extension: kMediaGifExt)
        publishBackingPreview(renderVideoPreview(signal, size: size))
        fetch()
    }

    override func fetch() {
        fetching.set(chatMessageFileInteractiveFetched(account: context.account, fileReference: entry.reference(for: media)).start())
    }
}
