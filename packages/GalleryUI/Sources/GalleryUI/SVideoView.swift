import Foundation
import PlatformServices; import FoundationUtils; import Colors
import LoomCore; import LoomUI
import RangeSet
import MediaPlayerCore
import TelegramCore
import TelegramTheme
import TelegramContext
import InputDataUI

final class SVideoAdsArguments {
    let removeAd: (EngineRawMessage, Bool, Bool) -> Void
    let markAsSeen: (EngineRawMessage) -> Void
    let invoke: (EngineRawMessage) -> Void
    init(removeAd: @escaping (EngineRawMessage, Bool, Bool) -> Void, markAsSeen: @escaping (EngineRawMessage) -> Void, invoke: @escaping (EngineRawMessage) -> Void) {
        self.removeAd = removeAd
        self.markAsSeen = markAsSeen
        self.invoke = invoke
    }
}

struct SVideoInteractions {
    let playOrPause: () -> Void
    let rewind: (Double) -> Void
    let scrobbling: (Double?) -> Void
    let volume: (Float) -> Void
    let toggleFullScreen: () -> Void
    let togglePictureInPicture: () -> Void
    let setBaseRate: (Double) -> Void
    let pause: () -> Void
    let play: () -> Void
    let controlsIdle: () -> Void
    let hideCursor: () -> Void
}

struct GalleryVideoRotation {
    var degrees: CGFloat = 0
    var preview: (LoomPixelImage) -> LoomPixelImage = { $0 }
    var isQuarterTurn: Bool { abs(degrees) == 90 }

    func frames(in size: CGSize, initial: CGSize) -> (player: CGRect, visual: CGRect) {
        guard isQuarterTurn else { return (size.bounds, size.bounds) }
        let video = initial == .zero ? size : initial
        let visual = CGSize(width: video.height, height: video.width).aspectFitted(size)
        func centered(_ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: floor((size.width - w) / 2), y: floor((size.height - h) / 2), width: w, height: h)
        }
        return (centered(visual.height, visual.width), centered(visual.width, visual.height))
    }
}

public class SVideoView: LoomHostView {
    public var initialedSize: CGSize = .zero
    private var playerVisualFrame: CGRect = .zero
    public private(set) var mediaPlayer: UniversalVideoContentView
    private var overlayPreview: LoomPresentationHost?
    private var frameStepOverlay: LoomPresentationHost?
    weak var messageCaption: GalleryCaptionPanel? {
        didSet {
            messageCaption?.view.onFrameSizeChange = { [weak self] _, _ in self?.refreshCaptions() }
            refreshCaptions()
        }
    }
    private var captionOnTop: GalleryCaptionPanel? { !isInFullScreen && window != nil && messageCaption?.view.window === window ? messageCaption : nil }
    private let videoPlayback: GalleryVideoPlayback?
    private var overlayController: LoomScreenHost?
    private var controlsMouseTracking = false
    private var isInFullScreen = false

    var rotation = GalleryVideoRotation() { didSet { updateLayout(size: frame.size) } }
    var interactions: SVideoInteractions? { didSet { videoPlayback?.interactions = interactions } }
    public var isStreamable = true { didSet { videoPlayback?.set(["streamable": .bool(isStreamable)]) } }
    public var isControlsLimited = false { didSet { videoPlayback?.set(["isControlsLimited": .bool(isControlsLimited)]) } }

    public var status: MediaPlayerStatus? = nil {
        didSet {
            guard let status, status != oldValue else { return }
            videoPlayback?.setStatus(status)
            guard status.status != oldValue?.status, !mouseDownIncontrols else { return }
            if status.status == .playing || status.status == .paused { hideScrubblerPreviewIfNeeded(live: true) }
        }
    }

    public var bufferingStatus: (RangeSet<Int64>, Int64)? {
        didSet { videoPlayback?.setBufferingStatus(bufferingStatus) }
    }

    public var insideControls: Bool { hostWindow.map { containsControls(at: $0.pointerLocation) } ?? false }

    func containsControls(at windowPoint: CGPoint) -> Bool {
        if mouseDownIncontrols { return true }
        if captionOnTop?.containsContent(at: windowPoint) == true { return false }
        return videoPlayback?.insideControls(in: self, at: point(windowPoint, fromHost: nil)) ?? false
    }

    func trackControlsMouse(_ event: PlatformInputEvent) -> Bool {
        let loomView = videoPlayback?.loomView
        switch event.kind {
        case .mouseDown:
            controlsMouseTracking = false
            guard event.hostWindow === window, event.hostWindow.map({ !LoomModals.has(in: $0) }) == true, videoPlayback?.isPipMode == false, loomView != nil, containsControls(at: event.locationInWindow) else { return false }
            controlsMouseTracking = true
        case .mouseDragged, .mouseUp:
            guard controlsMouseTracking, event.kind == .mouseUp || loomView != nil else { return false }
            controlsMouseTracking = event.kind == .mouseDragged
        default:
            return false
        }
        loomView?.deliver(event)
        return true
    }

    public var mouseDownIncontrols: Bool { videoPlayback?.isScrubbing ?? false }
    public override var mouseDownCanMoveWindow: Bool { true }
    public override var isOpaque: Bool { true }
    public required init(frame frameRect: CGRect) { fatalError("init(frame:) has not been implemented") }
    public required convenience init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public init(frame frameRect: CGRect, mediaPlayer: UniversalVideoContentView, context: (any AccountContextProtocol)? = nil) {
        self.mediaPlayer = mediaPlayer
        let playback = context.map { GalleryVideoPlayback(context: $0) }
        self.videoPlayback = playback
        super.init(frame: frameRect)
        addSubview(mediaPlayer.view)

        if let context, let playback {
            playback.captionInset = { [weak self] in
                guard let self, let panel = self.captionOnTop?.view, !panel.isHidden, panel.alphaValue > 0.01 else { return 0 }
                let rect = self.convert(panel.bounds, from: panel)
                return self.bounds.intersects(rect) ? max(0, self.bounds.maxY - rect.minY) : 0
            }
            playback.mediaPlayer = mediaPlayer
            playback.windowProvider = { [weak self] in self?.hostWindow }
            playback.onHideLivePreview = { [weak self] in self?.hideScrubblerPreviewIfNeeded(live: true) }
            if let environment = (context as? LoomUIContextProviding)?.loomUI,
               let controller = LoomScreens.make(.bundled(id: "gallery.video", bundle: .module), environment: environment, account: context, images: playback.images) as? LoomScreenController {
                controller.onPublish = playback.perform
                controller.loadViewIfNeeded(bounds)
                playback.attach(controller.loomView)
                controller.view.frame = bounds
                addSubview(controller.view)
                overlayController = controller
            }
        }
    }

    func replace(mediaPlayer: UniversalVideoContentView) {
        let previous = self.mediaPlayer
        guard previous !== mediaPlayer else { return }
        hideFrameStepOverlay()
        hideScrubblerPreviewIfNeeded(live: true)
        hideScrubblerPreviewIfNeeded(live: false)
        self.mediaPlayer = mediaPlayer
        videoPlayback?.mediaPlayer = mediaPlayer
        videoPlayback?.refreshOptions()
        addSubview(mediaPlayer.view, positioned: .above, relativeTo: previous.view)
        previous.view.removeFromSuperview()
        updateLayout(size: frame.size)
    }

    public override func setFrameSize(_ newSize: CGSize) {
        super.setFrameSize(newSize)
        if initialedSize == .zero { initialedSize = newSize }
    }

    public override func layout() {
        super.layout()
        updateLayout(size: frame.size)
    }

    private func updateLayout(size: CGSize) {
        let frames = rotation.frames(in: size, initial: initialedSize)
        let video = mediaPlayer.view
        video.frameCenterRotation = 0
        if video.frame != frames.player { video.frame = frames.player }
        video.frameCenterRotation = rotation.degrees
        playerVisualFrame = frames.visual
        overlayPreview?.frame = playerVisualFrame
        frameStepOverlay?.frame = playerVisualFrame
        if let overlayView = overlayController?.view {
            if overlayView.frame != size.bounds { overlayView.frame = size.bounds }
            (overlayController as? LoomScreenController)?.viewDidResized(size)
        }
        videoPlayback?.viewportSize = size
    }

    func send(_ event: String, _ facts: Value) { videoPlayback?.send(event, facts) }

    func setPipMode(_ isPipMode: Bool) { videoPlayback?.setPipMode(isPipMode) }
    public func set(isInPictureInPicture: Bool) { videoPlayback?.setStyle(.isPip, enabled: isInPictureInPicture) }

    public func set(isInFullScreen: Bool) {
        self.isInFullScreen = isInFullScreen
        for overlay in [overlayPreview, frameStepOverlay] {
            overlay?.layer?.contentsGravity = isInFullScreen ? .resizeAspect : .resize
        }
        videoPlayback?.setStyle(.isFullscreen, enabled: isInFullScreen)
        background = isInFullScreen ? .black : .clear
    }

    func set(adMessage: EngineRawMessage?, arguments: SVideoAdsArguments?) { videoPlayback?.setAd(message: adMessage, arguments: arguments) }
    func setCaptionSource(_ file: FileMediaReference?) { videoPlayback?.setCaptionSource(file) }
    func refreshCaptions() { videoPlayback?.refreshCaptions() }
    public func refreshOptions() { videoPlayback?.refreshOptions() }

    private func makeMediaOverlay(background: PlatformColor? = nil) -> LoomPresentationHost {
        let overlay = LoomPresentationHost(frame: playerVisualFrame)
        overlay.layer?.contentsGravity = isInFullScreen ? .resizeAspect : .resize
        overlay.layer?.masksToBounds = true
        addSubview(overlay, positioned: .above, relativeTo: mediaPlayer.view)
        if let background { overlay.background = background.cgColor }
        return overlay
    }

    func setCurrentScrubblingState(_ state: MediaPlayerFramePreviewResult, live: Bool) {
        if live {
            if overlayPreview == nil { overlayPreview = makeMediaOverlay(background: theme.colors.blackTransparent) }
            videoPlayback?.hidePreview()
        }
        guard case let .image(image) = state else { return }
        let previewImage = rotation.preview(image)
        if live {
            overlayPreview?.layer?.contents = previewImage
        } else {
            let useFrame = initialedSize == .zero
            videoPlayback?.updatePreviewFrame(previewImage, size: useFrame ? frame.size : initialedSize, quarterTurn: !useFrame && rotation.isQuarterTurn)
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

    public func showFrameStepImage(_ image: LoomPixelImage) {
        let overlay = frameStepOverlay ?? makeMediaOverlay()
        frameStepOverlay = overlay
        overlay.layer?.contents = rotation.preview(image)
    }

    public func hideFrameStepOverlay() {
        frameStepOverlay?.removeFromSuperview()
        frameStepOverlay = nil
    }
}

