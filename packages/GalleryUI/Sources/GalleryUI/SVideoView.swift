import Cocoa
import TGUIKit
import SwiftSignalKit
import ColorPalette
import RangeSet
import TelegramMedia
import TelegramMediaPlayer
import TelegramCore
import Postbox
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import ChatModeTypes
import ChatHistoryModel
import LocalAnimations
import TelegramMediaUtils
import AvatarUI
import MessageUtils
import InstantPageUI
import SecureIdUtils
import InAppSettings
import FoundationUtils
import ObjcUtils
import InlineStickerLayer
import InputDataUI

public final class SVideoAdsArguments {
    public let context: any AccountContextProtocol
    public let removeAd: (Message, Bool, Bool)->Void
    public let maybeNext:(Message)->Void
    public let markAsSeen:(Message)->Void
    public let invoke:(Message)->Void
    public init(context: any AccountContextProtocol, removeAd: @escaping(Message, Bool, Bool)->Void, maybeNext:@escaping(Message)->Void, markAsSeen:@escaping(Message)->Void, invoke:@escaping(Message)->Void) {
        self.context = context
        self.removeAd = removeAd
        self.maybeNext = maybeNext
        self.markAsSeen = markAsSeen
        self.invoke = invoke
    }
}


public func roundToStandardQuality(size: Int) -> Int {
    // List of standard video qualities
    let standardQualities = [360, 480, 720, 1080, 1440, 2160]
    
    // Find the closest value using `min` and a closure to calculate the absolute difference
    guard let closestQuality = standardQualities.min(by: { abs($0 - size) < abs($1 - size) }) else {
        return size // Return the original size if no standard qualities are found
    }
    
    return closestQuality
}





public enum SVideoControlsStyle : Equatable {
    case regular(pip: Bool, fullScreen: Bool, hideRewind: Bool)
    case compact(pip: Bool, fullScreen: Bool, hideRewind: Bool)
    
    public func withUpdatedPip(_ pip: Bool) -> SVideoControlsStyle {
        switch self {
        case let .regular(_, fullScreen, hideRewind):
            return .regular(pip: pip, fullScreen: fullScreen, hideRewind: hideRewind)
        case let .compact(_, fullScreen, hideRewind):
            return .compact(pip: pip, fullScreen: fullScreen, hideRewind: hideRewind)
        }
    }
    
    public func withUpdatedFullScreen(_ fullScreen: Bool) -> SVideoControlsStyle {
        switch self {
        case let .regular(pip, _, hideRewind):
            return .regular(pip: pip, fullScreen: fullScreen, hideRewind: hideRewind)
        case let .compact(pip, _, hideRewind):
            return .compact(pip: pip, fullScreen: fullScreen, hideRewind: hideRewind)
        }
    }
    
    public func withUpdatedStyle(compact: Bool) -> SVideoControlsStyle {
        switch self {
        case let .regular(pip, fullScreen, hideRewind), let .compact(pip, fullScreen, hideRewind):
            return compact ? .compact(pip: pip, fullScreen: fullScreen, hideRewind: hideRewind) : .regular(pip: pip, fullScreen: fullScreen, hideRewind: hideRewind)
        }
    }
    public func withUpdatedHideRewind(hideRewind: Bool) -> SVideoControlsStyle {
        switch self {
        case let .regular(pip, fullScreen, _):
            return .regular(pip: pip, fullScreen: fullScreen, hideRewind: hideRewind)
        case let .compact(pip, fullScreen, _):
            return .compact(pip: pip, fullScreen: fullScreen, hideRewind: hideRewind)
        }
    }
    
    public var isPip: Bool {
        switch self {
        case let .regular(pip, _, _), let .compact(pip, _, _):
            return pip
        }
    }
    public var isFullScreen: Bool {
        switch self {
        case let .regular(_, fullScreen, _), let .compact(_, fullScreen, _):
            return fullScreen
        }
    }
    public var hideRewind: Bool {
        switch self {
        case let .regular(_, _, hideRewind), let .compact(_, _, hideRewind):
            return hideRewind
        }
    }
    
    public var isCompact: Bool {
        switch self {
        case .compact:
            return true
        case .regular:
            return false
        }
    }
}



public final class SVideoInteractions {
    public let playOrPause: ()->Void
    public let rewind:(Double)->Void
    public let scrobbling:(Double?)->Void
    public let volume:(Float) -> Void
    public let toggleFullScreen:() -> Void
    public let togglePictureInPicture: ()->Void
    public let closePictureInPicture: ()->Void
    public let setBaseRate:(Double)->Void
    public let pause:()->Void
    public let play:()->Void
    public init(playOrPause: @escaping()->Void, rewind: @escaping(Double)->Void, scrobbling: @escaping(Double?)->Void, volume: @escaping(Float) -> Void, toggleFullScreen: @escaping()->Void, togglePictureInPicture: @escaping() -> Void, closePictureInPicture:@escaping()->Void, setBaseRate:@escaping(Double)->Void, pause: @escaping()->Void, play: @escaping()->Void) {
        self.playOrPause = playOrPause
        self.rewind = rewind
        self.scrobbling = scrobbling
        self.volume = volume
        self.toggleFullScreen = toggleFullScreen
        self.togglePictureInPicture = togglePictureInPicture
        self.closePictureInPicture = closePictureInPicture
        self.setBaseRate = setBaseRate
        self.play = play
        self.pause = pause
    }
}



public class SVideoView: NSView {
    public var initialedSize: NSSize = NSZeroSize
    private var playerVisualFrame: NSRect = .zero
    private let backgroundView: NSView = NSView()
    public private(set) var mediaPlayer: (NSView & UniversalVideoContentView)
    private var overlayPreview: ImageView?
    private var frameStepOverlay: ImageView?
    private let videoLibrary: GalleryVideoLoomLibrary?
    private var overlayController: ViewController?

    private func rotatedPreviewImage(_ image: CGImage) -> CGImage {
        guard let rotation = self.rotation, let rotated = image.createMatchingBackingDataWithImage(orienation: rotation, keepColorSpace: true) else {
            return image
        }
        return rotated
    }

    public var rotation: ImageOrientation? {
        didSet {
            if oldValue != rotation {
                updateLayout(size: frame.size, transition: .immediate)
            }
        }
    }

    public var controlsStyle: SVideoControlsStyle = .regular(pip: false, fullScreen: false, hideRewind: false) {
        didSet {
            if oldValue != controlsStyle {
                videoLibrary?.setControlsStyle(controlsStyle)
            }
        }
    }

    public var interactions: SVideoInteractions? {
        didSet {
            videoLibrary?.interactions = interactions
        }
    }

    public var isStreamable: Bool = true {
        didSet {
            videoLibrary?.setIsStreamable(isStreamable)
        }
    }

    public var isControlsLimited: Bool = false {
        didSet {
            videoLibrary?.setIsControlsLimited(isControlsLimited)
        }
    }

    public var status: MediaPlayerStatus? = nil {
        didSet {
            if status != oldValue {
                videoLibrary?.setStatus(status)
                if let status = status, status.status != oldValue?.status, !mouseDownIncontrols {
                    switch status.status {
                    case .playing, .paused:
                        hideScrubblerPreviewIfNeeded(live: true)
                    default:
                        break
                    }
                }
            }
        }
    }

    public var bufferingStatus: (RangeSet<Int64>, Int64)? {
        didSet {
            videoLibrary?.setBufferingStatus(bufferingStatus)
        }
    }

    public var insideControls: Bool {
        guard let window = window else { return false }
        return containsControls(at: window.mouseLocationOutsideOfEventStream)
    }

    func containsControls(at windowPoint: NSPoint) -> Bool {
        videoLibrary?.insideControls(in: self, at: convert(windowPoint, from: nil)) ?? false
    }

    private var controlsMouseTracking = false

    func trackControlsMouse(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown:
            controlsMouseTracking = false
            guard event.window === window, let library = videoLibrary, !library.isPipMode, let loomView = library.loomView, containsControls(at: event.locationInWindow) else {
                return false
            }
            controlsMouseTracking = true
            loomView.mouseDown(with: event)
            return true
        case .leftMouseDragged:
            guard controlsMouseTracking, let loomView = videoLibrary?.loomView else {
                return false
            }
            loomView.mouseDragged(with: event)
            return true
        case .leftMouseUp:
            guard controlsMouseTracking else {
                return false
            }
            controlsMouseTracking = false
            videoLibrary?.loomView?.mouseUp(with: event)
            return true
        default:
            return false
        }
    }

    public var mouseDownIncontrols: Bool {
        return videoLibrary?.isScrubbing ?? false
    }

    public var isInMenu: Bool {
        return videoLibrary?.isInMenu ?? false
    }

    public override var mouseDownCanMoveWindow: Bool {
        return true
    }

    public override var isOpaque: Bool {
        return true
    }

    public override var isFlipped: Bool {
        return true
    }

    public override init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public init(frame frameRect: NSRect, mediaPlayer: (NSView & UniversalVideoContentView), context: (any AccountContextProtocol)? = nil) {
        self.mediaPlayer = mediaPlayer
        let library = context.map { GalleryVideoLoomLibrary(context: $0) }
        self.videoLibrary = library
        super.init(frame: frameRect)
        addSubview(backgroundView)
        addSubview(mediaPlayer)
        backgroundView.wantsLayer = true
        backgroundView.background = .black
        backgroundView.isHidden = true

        if let context, let library {
            library.mediaPlayer = mediaPlayer
            library.windowProvider = { [weak self] in self?.window as? Window }
            library.onStatusUpdated = { [weak self] status in self?.status = status }
            library.onHideLivePreview = { [weak self] in self?.hideScrubblerPreviewIfNeeded(live: true) }
            if let controller = galleryVideoLoomController(context: context, video: library) {
                controller.loadViewIfNeeded(bounds)
                library.loomView = (controller as? LoomScreenController)?.loomView
                controller.view.frame = bounds
                controller.view.autoresizingMask = [.width, .height]
                addSubview(controller.view)
                self.overlayController = controller
            }
        }
    }

    func replace(mediaPlayer: (NSView & UniversalVideoContentView)) {
        let previous = self.mediaPlayer
        guard previous !== mediaPlayer else {
            return
        }
        hideFrameStepOverlay()
        hideScrubblerPreviewIfNeeded(live: true)
        hideScrubblerPreviewIfNeeded(live: false)
        self.mediaPlayer = mediaPlayer
        videoLibrary?.mediaPlayer = mediaPlayer
        videoLibrary?.refreshOptions()
        addSubview(mediaPlayer, positioned: .above, relativeTo: previous)
        previous.removeFromSuperview()
        updateLayout(size: frame.size, transition: .immediate)
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if initialedSize == NSZeroSize {
            initialedSize = newSize
        }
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

        controlsStyle = controlsStyle
            .withUpdatedStyle(compact: size.width < 300)
            .withUpdatedHideRewind(hideRewind: size.width < 400)

        transition.updateFrame(view: backgroundView, frame: NSRect(origin: .zero, size: size))
        if let overlayView = overlayController?.view {
            transition.updateFrame(view: overlayView, frame: NSRect(origin: .zero, size: size))
            (overlayController as? LoomScreenController)?.viewDidResized(size)
        }
        videoLibrary?.setViewportSize(size)
    }

    public func hideControls(_ hide: Bool, animated: Bool) {
        if hide {
            hideScrubblerPreviewIfNeeded(live: false)
        }
        videoLibrary?.setControlsHidden(hide)
    }

    public func setMode(_ mode: PictureInPictureControlMode, animated: Bool) {
        videoLibrary?.setPipMode(mode == .pip)
    }

    public func set(isInPictureInPicture: Bool) {
        controlsStyle = controlsStyle.withUpdatedPip(isInPictureInPicture)
    }

    public func set(isInFullScreen: Bool) {
        controlsStyle = controlsStyle.withUpdatedFullScreen(isInFullScreen)
        backgroundView.isHidden = !isInFullScreen
    }

    public func set(adMessage: Message?, arguments: SVideoAdsArguments?, animated: Bool) {
        videoLibrary?.setAd(message: adMessage, arguments: arguments)
    }

    public func rewindBackward() {
        videoLibrary?.send("rewindBackward")
    }

    public func rewindForward() {
        videoLibrary?.send("rewindForward")
    }

    public func refreshOptions() {
        videoLibrary?.refreshOptions()
    }

    public func showScrubblerPreviewIfNeeded(live: Bool) {
        if live {
            if overlayPreview == nil {
                overlayPreview = ImageView(frame: playerVisualFrame)
                overlayPreview?.isAccessibilityDecorative = true
                addSubview(overlayPreview!, positioned: .above, relativeTo: mediaPlayer)
                overlayPreview?.background = theme.colors.blackTransparent
            }
            videoLibrary?.hidePreview()
        }
    }

    public func setCurrentScrubblingState(_ state: MediaPlayerFramePreviewResult?, live: Bool) {
        guard let state else { return }
        switch state {
        case let .image(image):
            let previewImage = rotatedPreviewImage(image)
            if live {
                overlayPreview?.image = previewImage
            } else {
                let previewBase = rotation?.isQuarterTurn == true ? NSMakeSize(initialedSize.height, initialedSize.width) : initialedSize
                let base = previewBase == .zero ? frame.size : previewBase
                let fitted = base.aspectFitted(NSMakeSize(150, 150))
                videoLibrary?.updatePreviewFrame(previewImage, size: fitted)
            }
        case .waitingForData:
            break
        }
    }

    public func hideScrubblerPreviewIfNeeded(live: Bool) {
        if live {
            overlayPreview?.removeFromSuperview()
            overlayPreview = nil
        } else {
            videoLibrary?.hidePreview()
        }
    }

    public func showFrameStepImage(_ image: CGImage) {
        if frameStepOverlay == nil {
            frameStepOverlay = ImageView(frame: playerVisualFrame)
            frameStepOverlay?.isAccessibilityDecorative = true
            addSubview(frameStepOverlay!, positioned: .above, relativeTo: mediaPlayer)
        }
        frameStepOverlay?.image = rotatedPreviewImage(image)
        frameStepOverlay?.frame = playerVisualFrame
    }

    public func hideFrameStepOverlay() {
        frameStepOverlay?.removeFromSuperview()
        frameStepOverlay = nil
    }
}

