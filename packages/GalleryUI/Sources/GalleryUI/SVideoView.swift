import Cocoa
import LoomAppKit; import FoundationUtils; import Colors
import LoomUI
import RangeSet
import MediaPlayerCore
import TelegramCore
import Postbox
import TelegramTheme
import TelegramContext
import InputDataUI

final class SVideoAdsArguments {
    let removeAd: (Message, Bool, Bool) -> Void
    let maybeNext: (Message) -> Void
    let markAsSeen: (Message) -> Void
    let invoke: (Message) -> Void
    init(removeAd: @escaping (Message, Bool, Bool) -> Void, maybeNext: @escaping (Message) -> Void, markAsSeen: @escaping (Message) -> Void, invoke: @escaping (Message) -> Void) {
        self.removeAd = removeAd
        self.maybeNext = maybeNext
        self.markAsSeen = markAsSeen
        self.invoke = invoke
    }
}

public func roundToStandardQuality(size: Int) -> Int {
    [360, 480, 720, 1080, 1440, 2160].min(by: { abs($0 - size) < abs($1 - size) }) ?? size
}

struct SVideoInteractions {
    let playOrPause: () -> Void
    let rewind: (Double) -> Void
    let scrobbling: (Double?) -> Void
    let volume: (Float) -> Void
    let toggleFullScreen: () -> Void
    let togglePictureInPicture: () -> Void
    let closePictureInPicture: () -> Void
    let setBaseRate: (Double) -> Void
    let pause: () -> Void
    let play: () -> Void
}

public class SVideoView: NSView {
    public var initialedSize: NSSize = NSZeroSize
    private var playerVisualFrame: NSRect = .zero
    public private(set) var mediaPlayer: (NSView & UniversalVideoContentView)
    private var overlayPreview: LoomPresentationHost?
    private var frameStepOverlay: LoomPresentationHost?
    weak var messageCaption: GalleryCaptionPanel?
    private let videoPlayback: GalleryVideoPlayback?
    private var overlayController: LoomScreenHost?
    private(set) var isInPictureInPicture = false
    private var controlsMouseTracking = false

    private func rotatedPreviewImage(_ image: CGImage) -> CGImage {
        rotation.flatMap { LoomImageTransform.undoOrientation($0, of: image) } ?? image
    }

    public var rotation: CGImagePropertyOrientation? {
        didSet { if oldValue != rotation { updateLayout(size: frame.size, transition: .immediate) } }
    }

    var interactions: SVideoInteractions? {
        didSet { videoPlayback?.interactions = interactions }
    }

    public var isStreamable = true {
        didSet { videoPlayback?.setIsStreamable(isStreamable) }
    }

    public var isControlsLimited = false {
        didSet { videoPlayback?.setIsControlsLimited(isControlsLimited) }
    }

    public var status: MediaPlayerStatus? = nil {
        didSet {
            guard status != oldValue else { return }
            videoPlayback?.setStatus(status)
            if let status, status.status != oldValue?.status, !mouseDownIncontrols {
                switch status.status {
                case .playing, .paused: hideScrubblerPreviewIfNeeded(live: true)
                default: break
                }
            }
        }
    }

    public var bufferingStatus: (RangeSet<Int64>, Int64)? {
        didSet { videoPlayback?.setBufferingStatus(bufferingStatus) }
    }

    public var insideControls: Bool {
        window.map { containsControls(at: $0.mouseLocationOutsideOfEventStream) } ?? false
    }

    func containsControls(at windowPoint: NSPoint) -> Bool {
        videoPlayback?.insideControls(in: self, at: convert(windowPoint, from: nil)) ?? false
    }

    func trackControlsMouse(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown:
            controlsMouseTracking = false
            guard event.window === window, let library = videoPlayback, !library.isPipMode, let loomView = library.loomView, containsControls(at: event.locationInWindow) else { return false }
            controlsMouseTracking = true
            loomView.mouseDown(with: event)
            return true
        case .leftMouseDragged:
            guard controlsMouseTracking, let loomView = videoPlayback?.loomView else { return false }
            loomView.mouseDragged(with: event)
            return true
        case .leftMouseUp:
            guard controlsMouseTracking else { return false }
            controlsMouseTracking = false
            videoPlayback?.loomView?.mouseUp(with: event)
            return true
        default:
            return false
        }
    }

    public var mouseDownIncontrols: Bool { videoPlayback?.isScrubbing ?? false }
    public var isInMenu: Bool { videoPlayback?.isInMenu ?? false }
    public override var mouseDownCanMoveWindow: Bool { true }
    public override var isOpaque: Bool { true }
    public override var isFlipped: Bool { true }

    public override init(frame frameRect: NSRect) { fatalError("init(frame:) has not been implemented") }
    public required convenience init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public init(frame frameRect: NSRect, mediaPlayer: (NSView & UniversalVideoContentView), context: (any AccountContextProtocol)? = nil) {
        self.mediaPlayer = mediaPlayer
        let playback = context.map { GalleryVideoPlayback(context: $0) }
        self.videoPlayback = playback
        super.init(frame: frameRect)
        addSubview(mediaPlayer)

        if let context, let playback {
            playback.captionInset = { [weak self] in
                guard let self, let panel = self.messageCaption?.view, let window = self.window, panel.window === window,
                      !panel.isHidden, panel.alphaValue > 0.01 else { return 0 }
                let rect = self.convert(panel.bounds, from: panel)
                return self.bounds.intersects(rect) ? max(0, self.bounds.maxY - rect.minY) : 0
            }
            playback.mediaPlayer = mediaPlayer
            playback.windowProvider = { [weak self] in self?.window as? Window }
            playback.onStatusUpdated = { [weak self] in self?.status = $0 }
            playback.onHideLivePreview = { [weak self] in self?.hideScrubblerPreviewIfNeeded(live: true) }
            if let environment = (context as? LoomUIContextProviding)?.loomUI,
               let controller = LoomScreens.make(.bundled(id: "gallery.video", bundle: .module), environment: environment, account: context, state: ["data": playback.initialState], images: playback.images) as? LoomScreenController {
                controller.onPublish = playback.perform
                controller.loadViewIfNeeded(bounds)
                playback.loomView = controller.loomView
                controller.view.frame = bounds
                addSubview(controller.view)
                overlayController = controller
            }
        }
    }

    func replace(mediaPlayer: (NSView & UniversalVideoContentView)) {
        let previous = self.mediaPlayer
        guard previous !== mediaPlayer else { return }
        hideFrameStepOverlay()
        hideScrubblerPreviewIfNeeded(live: true)
        hideScrubblerPreviewIfNeeded(live: false)
        self.mediaPlayer = mediaPlayer
        videoPlayback?.mediaPlayer = mediaPlayer
        videoPlayback?.refreshOptions()
        addSubview(mediaPlayer, positioned: .above, relativeTo: previous)
        previous.removeFromSuperview()
        updateLayout(size: frame.size, transition: .immediate)
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if initialedSize == NSZeroSize { initialedSize = newSize }
    }

    public override func layout() {
        super.layout()
        updateLayout(size: frame.size, transition: .immediate)
    }

    public func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        let isQuarterTurn = rotation?.isQuarterTurn == true
        var visualSize = size
        if isQuarterTurn {
            let videoSize = initialedSize == NSZeroSize ? size : initialedSize
            visualSize = NSMakeSize(videoSize.height, videoSize.width).aspectFitted(size)
        }
        let playerSize = isQuarterTurn ? NSMakeSize(visualSize.height, visualSize.width) : visualSize
        let center = NSMakePoint(size.width / 2, size.height / 2)
        mediaPlayer.frameCenterRotation = 0
        transition.updateFrame(view: mediaPlayer, frame: NSRect(origin: NSMakePoint(floor(center.x - playerSize.width / 2), floor(center.y - playerSize.height / 2)), size: playerSize))
        mediaPlayer.updateLayout(size: playerSize, transition: transition)
        mediaPlayer.frameCenterRotation = rotation?.viewRotationDegrees ?? 0
        playerVisualFrame = NSRect(origin: NSMakePoint(floor(center.x - visualSize.width / 2), floor(center.y - visualSize.height / 2)), size: visualSize)
        overlayPreview?.frame = playerVisualFrame
        frameStepOverlay?.frame = playerVisualFrame
        if let overlayView = overlayController?.view {
            transition.updateFrame(view: overlayView, frame: NSRect(origin: .zero, size: size))
            (overlayController as? LoomScreenController)?.viewDidResized(size)
        }
        videoPlayback?.setViewportSize(size)
    }

    public func hideControls(_ hide: Bool) {
        videoPlayback?.setControlsHidden(hide)
    }

    public func setMode(_ mode: PictureInPictureControlMode) {
        videoPlayback?.setPipMode(mode == .pip)
    }

    public func set(isInPictureInPicture: Bool) {
        self.isInPictureInPicture = isInPictureInPicture
        videoPlayback?.setStyle(.isPip, enabled: isInPictureInPicture)
    }

    public func set(isInFullScreen: Bool) {
        videoPlayback?.setStyle(.isFullscreen, enabled: isInFullScreen)
        background = isInFullScreen ? .black : .clear
    }

    func set(adMessage: Message?, arguments: SVideoAdsArguments?) {
        videoPlayback?.setAd(message: adMessage, arguments: arguments)
    }

    func setCaptionSource(_ file: FileMediaReference?) {
        videoPlayback?.setCaptionSource(file)
    }

    public func refreshOptions() { videoPlayback?.refreshOptions() }

    private func makeMediaOverlay(background: NSColor? = nil) -> LoomPresentationHost {
        let overlay = LoomPresentationHost(frame: playerVisualFrame)
        overlay.layer?.masksToBounds = true
        addSubview(overlay, positioned: .above, relativeTo: mediaPlayer)
        if let background { overlay.background = background }
        return overlay
    }

    public func showScrubblerPreviewIfNeeded(live: Bool) {
        guard live else { return }
        if overlayPreview == nil { overlayPreview = makeMediaOverlay(background: theme.colors.blackTransparent) }
        videoPlayback?.hidePreview()
    }

    public func setCurrentScrubblingState(_ state: MediaPlayerFramePreviewResult?, live: Bool) {
        guard case let .image(image)? = state else { return }
        let previewImage = rotatedPreviewImage(image)
        if live {
            overlayPreview?.layer?.contents = previewImage
        } else {
            let useFrame = initialedSize == .zero
            videoPlayback?.updatePreviewFrame(previewImage, size: useFrame ? frame.size : initialedSize, quarterTurn: !useFrame && rotation?.isQuarterTurn == true)
        }
    }

    public func hideScrubblerPreviewIfNeeded(live: Bool) {
        if live {
            overlayPreview?.removeFromSuperview()
            overlayPreview = nil
        } else {
            videoPlayback?.hidePreview()
        }
    }

    public func showFrameStepImage(_ image: CGImage) {
        let overlay = frameStepOverlay ?? makeMediaOverlay()
        frameStepOverlay = overlay
        overlay.layer?.contents = rotatedPreviewImage(image)
        overlay.frame = playerVisualFrame
    }

    public func hideFrameStepOverlay() {
        frameStepOverlay?.removeFromSuperview()
        frameStepOverlay = nil
    }
}

