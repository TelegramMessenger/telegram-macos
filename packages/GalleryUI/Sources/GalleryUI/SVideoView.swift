import Foundation
import PlatformServices; import FoundationUtils; import Colors
import LoomApp; import LoomUI
import RangeSet
import MediaPlayerCore
import TelegramCore
import TelegramTheme
import TelegramContext
import InputDataUI

final class SVideoAdsArguments {
    let removeAd: (EngineRawMessage) -> Void
    let markAsSeen: (EngineRawMessage) -> Void
    let invoke: (EngineRawMessage) -> Void
    init(removeAd: @escaping (EngineRawMessage) -> Void, markAsSeen: @escaping (EngineRawMessage) -> Void, invoke: @escaping (EngineRawMessage) -> Void) {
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

    func playerFrame(in size: CGSize, initial: CGSize) -> CGRect {
        guard isQuarterTurn else { return size.bounds }
        let video = initial == .zero ? size : initial
        let visual = CGSize(width: video.height, height: video.width).aspectFitted(size)
        return CGRect(x: floor((size.width - visual.height) / 2), y: floor((size.height - visual.width) / 2), width: visual.height, height: visual.width)
    }
}

public class SVideoView: LoomHostView {
    public var initialedSize: CGSize = .zero
    public private(set) var mediaPlayer: UniversalVideoContentView
    weak var messageCaption: GalleryCaptionPanel? {
        didSet {
            messageCaption?.onResize = { [weak self] in self?.refreshCaptions() }
            refreshCaptions()
        }
    }
    private var captionOnTop: GalleryCaptionPanel? { !isInFullScreen && window != nil && messageCaption?.view.window === window ? messageCaption : nil }
    private let videoPlayback: GalleryVideoPlayback?
    private var overlayController: LoomScreenHost?
    private var controlsMouseTracking = false
    private var isInFullScreen = false

    var rotation = GalleryVideoRotation() {
        didSet {
            hideFrame("stepFrame")
            updateLayout(size: frame.size)
        }
    }
    var interactions: SVideoInteractions? { didSet { videoPlayback?.interactions = interactions } }
    public var isStreamable = true { didSet { videoPlayback?.set(["streamable": .bool(isStreamable)]) } }
    public var isControlsLimited = false { didSet { videoPlayback?.set(["isControlsLimited": .bool(isControlsLimited)]) } }

    public var status: MediaPlayerStatus? = nil {
        didSet {
            guard let status, status != oldValue else { return }
            videoPlayback?.setStatus(status)
            guard status.status != oldValue?.status, !mouseDownIncontrols else { return }
            if status.status == .playing || status.status == .paused { hideFrame("scrubFrame") }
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
        let page = videoPlayback?.page
        switch event.kind {
        case .mouseDown:
            controlsMouseTracking = false
            guard event.hostWindow === window, event.hostWindow.map({ !LoomModals.has(in: $0) }) == true, videoPlayback?.isPipMode == false, page != nil, containsControls(at: event.locationInWindow) else { return false }
            controlsMouseTracking = true
        case .mouseDragged, .mouseUp:
            guard controlsMouseTracking, event.kind == .mouseUp || page != nil else { return false }
            controlsMouseTracking = event.kind == .mouseDragged
        default:
            return false
        }
        page?.deliver(event)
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
                guard let self, let panel = self.captionOnTop, !panel.view.isHidden, panel.view.alphaValue > 0.01 else { return 0 }
                let rect = self.convert(panel.layoutFrame, from: panel.view)
                return self.bounds.intersects(rect) ? max(0, self.bounds.maxY - rect.minY) : 0
            }
            playback.mediaPlayer = mediaPlayer
            playback.windowProvider = { [weak self] in self?.hostWindow }
            if let environment = (context as? LoomUIContextProviding)?.loomUI,
               let controller = LoomScreens.make(.bundled(id: "gallery.video", bundle: .module), environment: environment, account: context, images: playback.images) as? LoomScreenController {
                controller.onPublish = playback.perform
                controller.loadViewIfNeeded(bounds)
                playback.attach(controller.platformView)
                controller.view.frame = bounds
                addSubview(controller.view)
                overlayController = controller
            }
        }
    }

    func replace(mediaPlayer: UniversalVideoContentView) {
        let previous = self.mediaPlayer
        guard previous !== mediaPlayer else { return }
        hideFrame("stepFrame")
        hideFrame("scrubFrame")
        hideFrame("previewFrame")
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
        let playerFrame = rotation.playerFrame(in: size, initial: initialedSize)
        let video = mediaPlayer.view
        video.frameCenterRotation = 0
        if video.frame != playerFrame { video.frame = playerFrame }
        video.frameCenterRotation = rotation.degrees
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
        videoPlayback?.setStyle(.isFullscreen, enabled: isInFullScreen)
        background = isInFullScreen ? .black : .clear
    }

    func set(adMessage: EngineRawMessage?, arguments: SVideoAdsArguments?) { videoPlayback?.setAd(message: adMessage, arguments: arguments) }
    func setCaptionSource(_ file: FileMediaReference?) { videoPlayback?.setCaptionSource(file) }
    func refreshCaptions() { videoPlayback?.refreshCaptions() }
    public func refreshOptions() { videoPlayback?.refreshOptions() }

    func setCurrentScrubblingState(_ state: MediaPlayerFramePreviewResult, live: Bool) {
        if live { videoPlayback?.hidePreview() }
        if case let .image(image) = state {
            showFrame(image, place: live ? "scrubFrame" : "previewFrame")
        } else if live {
            showFrame(nil, place: "scrubFrame")
        }
    }

    func showFrame(_ image: LoomPixelImage?, place: String) {
        let useFrame = initialedSize == .zero
        videoPlayback?.updatePreviewFrame(image.map(rotation.preview), size: useFrame ? frame.size : initialedSize, quarterTurn: !useFrame && rotation.isQuarterTurn, place: place)
    }

    func hideFrame(_ place: String) { videoPlayback?.hidePreview(place) }
}
