import Foundation
import LoomAppKit; import PlatformServices; import FoundationUtils; import Colors
import SwiftSignalKit
import AVFoundation
import TelegramMediaPlayer

struct MediaPlayerControlTimebase {
    let timebase: CMTimebase
    let isAudio: Bool

    init(audioTimebase: CMTimebase) {
        self.timebase = audioTimebase
        self.isAudio = true
    }

    init(videoTimebase: CMTimebase, at timestamp: CMTime) {
        CMTimebaseSetRate(videoTimebase, rate: 0)
        CMTimebaseSetTime(videoTimebase, time: timestamp)
        self.timebase = videoTimebase
        self.isAudio = false
    }

    var seconds: Double { CMTimebaseGetTime(timebase).seconds }

    var rate: Double {
        get { CMTimebaseGetRate(timebase) }
        nonmutating set { if rate != newValue { CMTimebaseSetRate(timebase, rate: newValue) } }
    }
}

extension DecodedMediaPlaybackBuffers {
    var duration: Double { [videoBuffer, audioBuffer].reduce(0) { max($0, $1?.duration.seconds ?? 0) } }
}

public extension MediaPlayer {
    var timebase: Signal<CMTimebase?, NoError> { controlTimebase.get() |> map { $0?.timebase } }
}

public final class MediaPlayerSurface: VideoPlayerSurface {
    private enum PollStatus {
        case waitingForLayer
        case finished
    }

    public let layer: CALayer
    weak var container: CALayer?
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

    private var displayLayer: AVSampleBufferDisplayLayer?
    private var lastVideoLayoutSize: CGSize?
    private var videoGravity: AVLayerVideoGravity = .resize
    public var videoLayer: AVSampleBufferDisplayLayer? {
        if let displayLayer { return displayLayer }
        let videoLayer = LoomEffects.videoLayer()
        if #available(macOS 10.15, *) {
            videoLayer.preventsCapture = self.preventsCapture
        }
        videoLayer.videoGravity = self.videoGravity
        self.updateVideoLayout(videoLayer)
        self.displayLayer = videoLayer
        self.layer.insertSublayer(videoLayer, at: 0)
        return videoLayer
    }
    private var didNotifyVideoLayerReadyForDisplay: Bool = false
    public var hasSentFramesToDisplay: (() -> Void)?

    public var preventsCapture: Bool = false {
        didSet {
            if let displayLayer {
                if #available(macOS 10.15, *) {
                    displayLayer.preventsCapture = preventsCapture
                }
            } else if preventsCapture {
                _ = self.videoLayer
            }
        }
    }

    public func setVideoLayerGravity(_ gravity: AVLayerVideoGravity) {
        self.videoGravity = gravity
        self.displayLayer?.videoGravity = gravity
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

    public var state: (timebase: CMTimebase, requestFrames: Bool, rotationAngle: Double, aspect: Double)? {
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

    private lazy var cornersMask = LoomEffects.shapeLayer(scale: System.backingScale)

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

    public init() {
        self.layer = SimpleLayer()
    }

    deinit {
        assert(Queue.mainQueue().isCurrent())
        self.invalidatePolling()
        self.displayLayer?.removeFromSuperlayer()
        self.displayLayer?.flushAndRemoveImage()
    }

    private func updateCorners() {
        let container = self.container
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

    private func updateState() {
        if let (timebase, requestFrames, rotationAngle, aspect) = self.state {
            if let videoLayer = self.videoLayer {
                let timebaseChanged = videoLayer.controlTimebase !== timebase
                if timebaseChanged || videoLayer.status == .failed {
                    self.stopWaitingForLayer()
                    videoLayer.flush()
                    videoLayer.controlTimebase = timebase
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
        self.videoLayer?.stopRequestingMediaData()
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
            if case .waitingForLayer = status, let layer = self.videoLayer {
                self.waitingForLayer = true
                layer.requestMediaDataWhenReady(on: .main) { [weak self] in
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
              let videoLayer = node.videoLayer else {
            completion(.finished)
            return
        }
        if !videoLayer.isReadyForMoreMediaData {
            completion(.waitingForLayer)
            return
        }

        let frameRequestGeneration = node.frameRequestGeneration
        takeFrameQueue.async { [weak node] in
            guard frameRequestGeneration.with({ $0 == generation }) else { return }
            switch takeFrame() {
            case let .restoreState(frames, atTime, soft):
                for i in 0 ..< frames.count {
                    let frame = frames[i]
                    let attachments = CMSampleBufferGetSampleAttachmentsArray(frame.sampleBuffer, createIfNecessary: true)! as NSArray
                    let dict = attachments[0] as! NSMutableDictionary
                    if i == 0 && !soft {
                        CMSetAttachment(frame.sampleBuffer, key: kCMSampleBufferAttachmentKey_ResetDecoderBeforeDecoding as NSString, value: kCFBooleanTrue as AnyObject, attachmentMode: kCMAttachmentMode_ShouldPropagate)
                        CMSetAttachment(frame.sampleBuffer, key: kCMSampleBufferAttachmentKey_EndsPreviousSampleDuration as NSString, value: kCFBooleanTrue as AnyObject, attachmentMode: kCMAttachmentMode_ShouldPropagate)
                    }
                    if !soft {
                        if CMTimeCompare(frame.position, atTime) < 0 {
                            dict.setValue(kCFBooleanTrue as AnyObject, forKey: kCMSampleAttachmentKey_DoNotDisplay as NSString as String)
                        } else if CMTimeCompare(frame.position, atTime) == 0 {
                            dict.setValue(kCFBooleanTrue as AnyObject, forKey: kCMSampleAttachmentKey_DisplayImmediately as NSString as String)
                            dict.setValue(kCFBooleanTrue as AnyObject, forKey: kCMSampleBufferAttachmentKey_EndsPreviousSampleDuration as NSString as String)
                        }
                    }
                }
                Queue.mainQueue().async {
                    guard let strongSelf = node else {
                        return
                    }
                    if strongSelf.pollingGeneration == generation, let videoLayer = strongSelf.videoLayer {
                        if !soft {
                            videoLayer.flush()
                        }
                        for frame in frames {
                            videoLayer.enqueue(frame.sampleBuffer)
                        }
                        if !frames.isEmpty, !strongSelf.didNotifyVideoLayerReadyForDisplay {
                            strongSelf.didNotifyVideoLayerReadyForDisplay = true
                            strongSelf.hasSentFramesToDisplay?()
                        }
                    }
                    MediaPlayerSurface.pollInner(node: strongSelf, generation: generation, completion: completion)
                }
            case let .frame(frame):
                let frameTime = CMTimeGetSeconds(frame.position)
                Queue.mainQueue().async {
                    guard let node, node.pollingGeneration == generation, let state = node.state, let videoLayer = node.displayLayer else {
                        return
                    }
                    if frame.resetDecoder {
                        videoLayer.flush()
                    }
                    defer {
                        MediaPlayerSurface.pollInner(node: node, generation: generation, completion: completion)
                    }
                    if frame.decoded {
                        let layerTime = CMTimebaseGetTime(state.timebase).seconds
                        if frameTime < layerTime && !coversPlaybackTime(frame, layerTime) {
                            return
                        }
                    }
                    videoLayer.enqueue(frame.sampleBuffer)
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
        let end = CMTimeAdd(frame.position, frame.duration).seconds
        return end.isFinite && end > time
    }

    public func updateLayout() {
        let bounds = self.bounds
        let previous = self.layer.frame
        if previous != bounds {
            self.layer.frame = bounds
            if let corners, previous.size != bounds.size, self.layer.mask != nil {
                self.updateCornerMask(corners)
            }
        }
        if let displayLayer {
            self.updateVideoLayout(displayLayer)
        }
    }

    private func updateVideoLayout(_ videoLayer: AVSampleBufferDisplayLayer) {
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
        self.displayLayer?.flushAndRemoveImage()
        self.didNotifyVideoLayerReadyForDisplay = false
        if detachClock {
            self.displayLayer?.controlTimebase = nil
            self.hasPlaybackClock = false
        }
    }

    public func reset(removeImage: Bool = false) {
        self.invalidatePolling()
        if removeImage {
            self.clearVideo(detachClock: self.state == nil)
        } else {
            self.displayLayer?.flush()
        }
        self.updateState()
    }
}

extension VideoGravity {
    var layerGravity: AVLayerVideoGravity {
        switch self {
        case .resize: return .resize
        case .resizeAspect: return .resizeAspect
        case .resizeAspectFill: return .resizeAspectFill
        }
    }
}

public final class MediaPlayerView: View {

    public let surface = MediaPlayerSurface()

    public var videoLayer: AVSampleBufferDisplayLayer? {
        return self.surface.videoLayer
    }

    public var hasSentFramesToDisplay: (() -> Void)? {
        get { self.surface.hasSentFramesToDisplay }
        set { self.surface.hasSentFramesToDisplay = newValue }
    }

    public var preventsCapture: Bool {
        get { self.surface.preventsCapture }
        set { self.surface.preventsCapture = newValue }
    }

    public func setVideoLayerGravity(_ gravity: AVLayerVideoGravity) {
        self.surface.setVideoLayerGravity(gravity)
    }

    public func setVideoGravity(_ gravity: VideoGravity) {
        self.setVideoLayerGravity(gravity.layerGravity)
    }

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
