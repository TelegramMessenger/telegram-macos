import Foundation
import LoomUI; import PlatformServices; import FoundationUtils; import Colors
import SwiftSignalKit
import LottiePlayer

public func makeSampleVideoLayer(_ layer: LoomVideoLayer) -> PlatformSampleVideoLayer? {
    #if canImport(AppKit)
    Platform.current.sampleVideoLayer(layer)
    #else
    PortableSampleVideoLayer(layer)
    #endif
}

public func makeSampleSynchronizer(_ layer: LoomVideoLayer?) -> (any PlatformSampleSynchronizer)? {
    #if canImport(AppKit)
    Platform.current.makeSampleSynchronizer(videoDisplay: layer)
    #else
    PortableSampleSynchronizer(videoDisplay: layer ?? LoomEffects.videoLayer(), sound: PortableSoundClock(audio: Platform.current.audio))
    #endif
}

public var sampleBuffers: (any PlatformSampleBuffers)? {
    #if canImport(AppKit)
    Platform.current.sampleBuffers
    #else
    PortableSampleBuffers.shared
    #endif
}

public final class MediaPlayerSurface: VideoPlayerSurface {
    private enum PollStatus {
        case waitingForLayer
        case finished
    }

    public let layer = SimpleLayer()
    #if canImport(AppKit)
    weak var container: LoomHostLayer?
    private lazy var cornersMask = LoomEffects.shapeLayer(scale: System.backingScale)
    #endif
    private var hasPlaybackClock = false
    weak var playerContext: VideoPlayerProxyContext<MediaPlayerSurface>? {
        didSet {
            guard self.playerContext != nil, self.hasPlaybackClock else { return }
            self.clearVideo(detachClock: true)
        }
    }

    var videoInHierarchy: Bool = true
    var updateVideoInHierarchy: ((Bool) -> Void)?

    var isActive: Bool {
        get { self.videoInHierarchy }
        set {
            guard self.videoInHierarchy != newValue else { return }
            self.videoInHierarchy = newValue
            if newValue {
                self.updateState()
            } else {
                self.stopWaitingForLayer()
            }
            self.updateVideoInHierarchy?(newValue)
        }
    }

    private var display: (layer: LoomVideoLayer, video: PlatformSampleVideoLayer)?
    private var lastVideoLayoutSize: CGSize?
    private var videoGravity: VideoGravity = .resize
    public var videoLayer: LoomVideoLayer? {
        self.makeDisplay()?.layer
    }

    private func makeDisplay() -> (layer: LoomVideoLayer, video: PlatformSampleVideoLayer)? {
        if let display { return display }
        let videoLayer = LoomEffects.videoLayer()
        guard let video = makeSampleVideoLayer(videoLayer) else { return nil }
        video.preventsCapture = self.preventsCapture
        video.gravity = self.videoGravity.sampleGravity
        self.updateVideoLayout(videoLayer)
        let display: (layer: LoomVideoLayer, video: PlatformSampleVideoLayer) = (videoLayer, video)
        self.display = display
        self.layer.insertSublayer(videoLayer, at: 0)
        return display
    }
    private var didNotifyVideoLayerReadyForDisplay: Bool = false
    public var hasSentFramesToDisplay: (() -> Void)?

    public var preventsCapture: Bool = false {
        didSet {
            if let display {
                display.video.preventsCapture = preventsCapture
            } else if preventsCapture {
                _ = self.videoLayer
            }
        }
    }

    public func setVideoLayerGravity(_ gravity: VideoGravity) {
        self.videoGravity = gravity
        self.display?.video.gravity = gravity.sampleGravity
    }

    public func setVideoGeometry(rotationAngle: Double, aspect: Double) {
        guard rotationAngle.isFinite, aspect.isFinite, aspect > 0.0 else {
            return
        }
        if self.currentRotationAngle != rotationAngle || self.currentAspect != aspect {
            self.currentRotationAngle = rotationAngle
            self.currentAspect = aspect
            var transform = CGAffineTransform(rotationAngle: CGFloat(rotationAngle))
            if abs(sin(rotationAngle)) > 0.1 {
                transform = transform.scaledBy(x: CGFloat(aspect), y: CGFloat(1.0 / aspect))
            }
            self.videoLayer?.setAffineTransform(transform)
        }
    }

    var takeFrameAndQueue: (Queue, () -> MediaTrackFrameResult)?
    private var waitingForLayer = false
    var polling = false
    private var pollingGeneration = 0
    private let frameRequestGeneration = Atomic(value: 0)

    var currentRotationAngle = 0.0
    var currentAspect = 1.0

    public var state: (timebase: AnyObject, requestFrames: Bool, rotationAngle: Double, aspect: Double)? {
        didSet {
            if oldValue?.timebase !== self.state?.timebase {
                self.invalidatePolling()
            }
            self.updateState()
        }
    }

    public var cornerRadius: CGFloat = .cornerRadius

    public var positionFlags: PlatformCorners? {
        didSet {
            if oldValue != positionFlags {
                self.updateCorners()
            }
        }
    }

    public var corners: LoomImageOptions? {
        didSet {
            if oldValue != corners {
                self.updateCorners()
            }
        }
    }

    public var bounds: CGRect = .zero {
        didSet {
            if oldValue != self.bounds {
                self.updateLayout()
            }
        }
    }

    public init() {}

    deinit {
        assert(Queue.mainQueue().isCurrent())
        self.invalidatePolling()
        self.display?.layer.removeFromSuperlayer()
        self.display?.video.flushAndRemoveImage()
    }

    #if canImport(AppKit)
    private func updateCorners() {
        let container = self.container?.appKitLayer
        if let corners = self.corners {
            container?.mask = nil
            container?.cornerRadius = 0.0
            container?.masksToBounds = false
            let radius = corners.topLeft
            if corners == LoomImageOptions(radius: radius) {
                self.layer.mask = nil
                self.layer.cornerRadius = radius
                self.layer.maskedCorners = CACornerMask(rawValue: PlatformCorners.all.rawValue)
                self.layer.masksToBounds = radius > 0
            } else {
                self.layer.cornerRadius = 0.0
                self.layer.masksToBounds = false
                self.updateCornerMask(corners)
                self.layer.mask = self.cornersMask
            }
            return
        }
        self.layer.mask = nil
        guard let container, let positionFlags = self.positionFlags else {
            container?.masksToBounds = false
            container?.cornerRadius = 0.0
            self.layer.masksToBounds = false
            self.layer.cornerRadius = 0.0
            return
        }
        let smallCorners = PlatformCorners.all.subtracting(positionFlags)

        container.mask = nil
        container.cornerRadius = .cornerRadius * 3 + 2
        container.maskedCorners = CACornerMask(rawValue: positionFlags.rawValue)
        container.masksToBounds = !positionFlags.isEmpty

        self.layer.cornerRadius = self.cornerRadius
        self.layer.maskedCorners = CACornerMask(rawValue: smallCorners.rawValue)
        self.layer.masksToBounds = !smallCorners.isEmpty
    }

    private func updateCornerMask(_ corners: LoomImageOptions) {
        let bounds = self.layer.bounds
        self.cornersMask.frame = bounds
        self.cornersMask.path = corners.cornerPath(in: bounds.size.bounds)
    }
    #else
    private func updateCorners() {
        let radii = self.corners.map { [$0.topLeft, $0.topRight, $0.bottomLeft, $0.bottomRight] }
        let radius = radii.map { $0.allSatisfy { $0 == radii?.first } ? $0[0] : 0 } ?? (self.positionFlags.map { $0.contains(.all) ? .cornerRadius * 3 + 2 : 0 } ?? 0)
        self.layer.cornerRadius = radius
        self.layer.masksToBounds = radius > 0
    }
    #endif

    private func updateState() {
        if let (timebase, requestFrames, rotationAngle, aspect) = self.state {
            if let video = self.makeDisplay()?.video {
                let timebaseChanged = video.clock !== timebase
                if timebaseChanged || video.hasFailed {
                    self.stopWaitingForLayer()
                    video.flush()
                    video.clock = timebase
                    self.hasPlaybackClock = true
                }

                self.setVideoGeometry(rotationAngle: rotationAngle, aspect: aspect)

                if requestFrames {
                    self.startPolling()
                } else {
                    self.stopWaitingForLayer()
                }
            }
        }
    }

    private func stopWaitingForLayer() {
        guard self.waitingForLayer else { return }
        self.waitingForLayer = false
        self.display?.video.stopRequestingMediaData()
    }

    private func startPolling() {
        guard self.videoInHierarchy, !self.polling, !self.waitingForLayer,
              let state = self.state, state.requestFrames else { return }
        self.polling = true
        let generation = self.pollingGeneration
        MediaPlayerSurface.pollInner(node: self, generation: generation) { [weak self] status in
            guard let self, self.pollingGeneration == generation else { return }
            self.polling = false
            guard self.videoInHierarchy, self.state?.requestFrames == true else { return }
            if case .waitingForLayer = status, let video = self.makeDisplay()?.video {
                self.waitingForLayer = true
                video.requestMediaDataWhenReady(on: .main) { [weak self] in
                    guard let self, self.waitingForLayer, self.pollingGeneration == generation else { return }
                    self.stopWaitingForLayer()
                    self.startPolling()
                }
            }
        }
    }

    private static func pollInner(node: MediaPlayerSurface, generation: Int, completion: @escaping (PollStatus) -> Void) {
        assert(Queue.mainQueue().isCurrent())

        guard node.pollingGeneration == generation, node.state?.requestFrames == true, node.videoInHierarchy,
              let (takeFrameQueue, takeFrame) = node.takeFrameAndQueue,
              let video = node.makeDisplay()?.video else {
            completion(.finished)
            return
        }
        if !video.isReadyForMoreMediaData {
            completion(.waitingForLayer)
            return
        }

        let frameRequestGeneration = node.frameRequestGeneration
        takeFrameQueue.async { [weak node] in
            guard frameRequestGeneration.with({ $0 == generation }) else { return }
            switch takeFrame() {
            case let .restoreState(frames, atTime, soft):
                let marks: [(PlatformSampleDisplay, Bool)] = frames.enumerated().map { index, frame in
                    guard !soft else { return (.normal, false) }
                    let position = frame.positionSeconds
                    let time = atTime
                    return (position < time ? .hidden : (position == time ? .immediate : .normal), index == 0)
                }
                Queue.mainQueue().async {
                    guard let strongSelf = node else {
                        return
                    }
                    if strongSelf.pollingGeneration == generation, let video = strongSelf.makeDisplay()?.video {
                        if !soft {
                            video.flush()
                        }
                        for (frame, mark) in zip(frames, marks) {
                            video.mark(frame.sampleBuffer, display: mark.0, resetsDecoder: mark.1)
                            video.enqueue(frame.sampleBuffer)
                        }
                        if !frames.isEmpty, !strongSelf.didNotifyVideoLayerReadyForDisplay {
                            strongSelf.didNotifyVideoLayerReadyForDisplay = true
                            strongSelf.hasSentFramesToDisplay?()
                        }
                    }
                    MediaPlayerSurface.pollInner(node: strongSelf, generation: generation, completion: completion)
                }
            case let .frame(frame):
                let frameTime = frame.positionSeconds
                Queue.mainQueue().async {
                    guard let node, node.pollingGeneration == generation, node.state != nil, let video = node.display?.video else {
                        return
                    }
                    if frame.resetDecoder {
                        video.flush()
                    }
                    defer {
                        MediaPlayerSurface.pollInner(node: node, generation: generation, completion: completion)
                    }
                    if frame.decoded {
                        let layerTime = video.clockSeconds
                        if frameTime < layerTime && !coversPlaybackTime(frame, layerTime) {
                            return
                        }
                    }
                    video.enqueue(frame.sampleBuffer)
                    if !node.didNotifyVideoLayerReadyForDisplay {
                        node.didNotifyVideoLayerReadyForDisplay = true
                        node.hasSentFramesToDisplay?()
                    }
                }
            case .skipFrame:
                Queue.mainQueue().async {
                    guard let node else {
                        return
                    }
                    MediaPlayerSurface.pollInner(node: node, generation: generation, completion: completion)
                }
            case .noFrames, .finished:
                DispatchQueue.main.async {
                    completion(.finished)
                }
            }
        }
    }

    private static func coversPlaybackTime(_ frame: MediaTrackFrame, _ time: Double) -> Bool {
        let end = frame.endSeconds
        return end.isFinite && end > time
    }

    public func updateLayout() {
        let bounds = self.bounds
        let previous = self.layer.frame
        if previous != bounds {
            self.layer.frame = bounds
            #if canImport(AppKit)
            if let corners, previous.size != bounds.size, self.layer.mask != nil {
                self.updateCornerMask(corners)
            }
            #endif
        }
        if let display {
            self.updateVideoLayout(display.layer)
        }
    }

    private func updateVideoLayout(_ videoLayer: LoomVideoLayer) {
        let size = self.bounds.size
        guard self.lastVideoLayoutSize != size else { return }
        self.lastVideoLayoutSize = size
        videoLayer.position = CGPoint(x: size.width / 2, y: size.height / 2)
        videoLayer.bounds = CGRect(origin: .zero, size: size)
    }

    private func invalidatePolling() {
        self.pollingGeneration = self.frameRequestGeneration.modify { $0 + 1 }
        self.polling = false
        self.stopWaitingForLayer()
    }

    private func clearVideo(detachClock: Bool) {
        self.display?.video.flushAndRemoveImage()
        self.didNotifyVideoLayerReadyForDisplay = false
        if detachClock {
            self.display?.video.clock = nil
            self.hasPlaybackClock = false
        }
    }

    public func reset(removeImage: Bool = false) {
        self.invalidatePolling()
        if removeImage {
            self.clearVideo(detachClock: self.state == nil)
        } else {
            self.display?.video.flush()
        }
        self.updateState()
    }
}

extension VideoGravity {
    var sampleGravity: PlatformSampleGravity {
        switch self {
        case .resize: return .resize
        case .resizeAspect: return .resizeAspect
        case .resizeAspectFill: return .resizeAspectFill
        }
    }
}

public final class MediaPlayerView: LoomHostView {

    public let surface = MediaPlayerSurface()

    public var videoLayer: LoomVideoLayer? {
        return self.surface.videoLayer
    }

    public var hasSentFramesToDisplay: (() -> Void)? {
        get { self.surface.hasSentFramesToDisplay }
        set { self.surface.hasSentFramesToDisplay = newValue }
    }

    #if os(macOS)
    public var preventsCapture: Bool { get { surface.preventsCapture } set { surface.preventsCapture = newValue } }
    #endif

    public func setVideoLayerGravity(_ gravity: VideoGravity) {
        self.surface.setVideoLayerGravity(gravity)
    }

    public func setVideoGravity(_ gravity: VideoGravity) {
        self.setVideoLayerGravity(gravity)
    }

    #if canImport(AppKit)
    public init(backgroundThread _: Bool = false) {
        super.init()
        self.surface.container = self.layer
        self.layer?.addSublayer(self.surface.layer)
        self.surface.bounds = self.bounds
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    public override var frame: CGRect {
        didSet {
            if !oldValue.size.equalTo(self.frame.size) {
                self.updateLayout()
            }
        }
    }

    public override func setFrameSize(_ newSize: NSSize) {
        let oldValue = self.frame
        super.setFrameSize(newSize)
        if !oldValue.size.equalTo(self.frame.size) {
            self.updateLayout()
        }
    }
    #else
    public convenience init(backgroundThread _: Bool = false) { self.init(frame: .zero) }

    required public init(frame: CGRect) {
        super.init(frame: frame)
        self.addSubview(LoomLayerView(self.surface.layer))
        self.surface.bounds = self.bounds
    }

    public override func frameSizeDidChange(from previous: CGSize) {
        super.frameSizeDidChange(from: previous)
        self.updateLayout()
    }
    #endif

    public func updateLayout() {
        if self.surface.bounds != self.bounds {
            self.surface.bounds = self.bounds
        } else {
            self.surface.updateLayout()
        }
    }

    public func reset(removeImage: Bool = false) {
        self.surface.reset(removeImage: removeImage)
    }
}
