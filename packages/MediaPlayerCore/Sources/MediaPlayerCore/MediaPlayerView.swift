import Cocoa
import Foundation
import LoomNative
import SwiftSignalKit
import AVFoundation
import TelegramMediaPlayer

private final class MediaPlayerViewLayer: AVSampleBufferDisplayLayer {
    override func action(forKey event: String) -> CAAction? {
        return NSNull()
    }
}

private enum PollStatus: CustomStringConvertible {
    case delay(Double)
    case finished

    var description: String {
        switch self {
        case let .delay(value):
            return "delay(\(value))"
        case .finished:
            return "finished"
        }
    }
}

public final class MediaPlayerSurface {

    private struct PollState {
        let generation: Int
        var numFrames: Int
        var maxTakenTime: Double
    }

    public let layer: CALayer
    weak var container: CALayer?

    var videoInHierarchy: Bool = true
    var updateVideoInHierarchy: ((Bool) -> Void)?

    public var isActive: Bool {
        get { self.videoInHierarchy }
        set {
            guard self.videoInHierarchy != newValue else { return }
            self.videoInHierarchy = newValue
            if newValue {
                self.updateState()
            }
            self.updateVideoInHierarchy?(newValue)
        }
    }

    public private(set) var videoLayer: AVSampleBufferDisplayLayer?
    private var didNotifyVideoLayerReadyForDisplay: Bool = false
    public var hasSentFramesToDisplay: (() -> Void)?

    public var preventsCapture: Bool = false {
        didSet {
            if #available(macOS 10.15, *) {
                videoLayer?.preventsCapture = preventsCapture
            }
        }
    }

    public func setVideoLayerGravity(_ gravity: AVLayerVideoGravity) {
        videoLayer?.videoGravity = gravity
    }

    public func setVideoGeometry(rotationAngle: Double, aspect: Double) {
        guard rotationAngle.isFinite, aspect.isFinite, aspect > 0.0 else {
            return
        }
        self.currentRotationAngle = rotationAngle
        self.currentAspect = aspect
        self.updateVideoTransform()
    }

    private func updateVideoTransform() {
        guard let videoLayer else { return }
        let angle = videoLayer.contentsAreFlipped() ? currentRotationAngle : -currentRotationAngle
        var transform = CGAffineTransform(rotationAngle: CGFloat(angle))
        if abs(sin(angle)) > 0.1 {
            transform = transform.scaledBy(x: CGFloat(currentAspect), y: CGFloat(1.0 / currentAspect))
        }
        if videoLayer.affineTransform() != transform {
            videoLayer.setAffineTransform(transform)
        }
    }

    var takeFrameAndQueue: (Queue, () -> MediaTrackFrameResult)?
    var timer: SwiftSignalKit.Timer?
    var polling = false
    private var pollingGeneration = 0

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

    private let clipLayer: SimpleLayer

    public var cornerRadius: CGFloat = .cornerRadius

    public var positionFlags: LayoutPositionFlags? {
        didSet {
            self.updateCorners()
        }
    }

    private let cornersMask = SimpleShapeLayer()

    public var corners: ImageCorners? {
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

    public var transformArguments: TransformImageArguments? {
        didSet {
            self.updateLayout()
        }
    }

    public init() {
        let clipLayer = SimpleLayer()
        self.clipLayer = clipLayer
        self.layer = clipLayer

        let videoLayer = MediaPlayerViewLayer()
        if #available(macOS 10.15, *) {
            videoLayer.preventsCapture = self.preventsCapture
        }
        videoLayer.videoGravity = .resize
        self.videoLayer = videoLayer
        clipLayer.didEnterHierarchy = { [weak self] in
            self?.updateVideoTransform()
        }
        clipLayer.addSublayer(videoLayer)
        self.updateLayout()
        self.updateState()
    }

    deinit {
        assert(Queue.mainQueue().isCurrent())
        self.timer?.invalidate()
        self.videoLayer?.removeFromSuperlayer()
        self.videoLayer?.flushAndRemoveImage()
    }

    private func updateCorners() {
        let container = self.container
        if let corners = self.corners {
            container?.mask = nil
            container?.cornerRadius = 0.0
            container?.masksToBounds = false
            let radius = corners.topLeft.corner
            if corners == ImageCorners(radius: radius) {
                self.clipLayer.mask = nil
                self.clipLayer.cornerRadius = radius
                self.clipLayer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner, .layerMinXMaxYCorner]
                self.clipLayer.masksToBounds = radius > 0
            } else {
                self.clipLayer.cornerRadius = 0.0
                self.clipLayer.masksToBounds = false
                self.cornersMask.frame = self.clipLayer.bounds
                self.cornersMask.path = CGPath.bubbleCorners(size: self.clipLayer.bounds.size, corners: corners)
                self.clipLayer.mask = self.cornersMask
            }
            return
        }
        guard let container else {
            return
        }
        self.clipLayer.mask = nil
        guard let positionFlags = self.positionFlags else {
            container.masksToBounds = false
            container.cornerRadius = 0.0
            self.clipLayer.masksToBounds = false
            self.clipLayer.cornerRadius = 0.0
            return
        }
        var largeCorners: CACornerMask = []
        if positionFlags.contains(.top) && positionFlags.contains(.left) {
            largeCorners.insert(.layerMinXMinYCorner)
        }
        if positionFlags.contains(.top) && positionFlags.contains(.right) {
            largeCorners.insert(.layerMaxXMinYCorner)
        }
        if positionFlags.contains(.bottom) && positionFlags.contains(.right) {
            largeCorners.insert(.layerMaxXMaxYCorner)
        }
        if positionFlags.contains(.bottom) && positionFlags.contains(.left) {
            largeCorners.insert(.layerMinXMaxYCorner)
        }
        let smallCorners = CACornerMask([.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner, .layerMinXMaxYCorner]).subtracting(largeCorners)

        container.mask = nil
        container.cornerRadius = .cornerRadius * 3 + 2
        container.maskedCorners = largeCorners
        container.masksToBounds = !largeCorners.isEmpty

        self.clipLayer.cornerRadius = self.cornerRadius
        self.clipLayer.maskedCorners = smallCorners
        self.clipLayer.masksToBounds = !smallCorners.isEmpty
    }

    private func updateState() {
        if let (timebase, requestFrames, rotationAngle, aspect) = self.state {
            if let videoLayer = self.videoLayer {
                let timebaseChanged = videoLayer.controlTimebase !== timebase
                if timebaseChanged {
                    self.timer?.invalidate()
                    self.timer = nil
                }
                if timebaseChanged || videoLayer.status == .failed {
                    videoLayer.flush()
                    videoLayer.controlTimebase = timebase
                }

                self.setVideoGeometry(rotationAngle: rotationAngle, aspect: aspect)

                if self.videoInHierarchy {
                    if requestFrames {
                        self.startPolling()
                    }
                }
            }
        }
    }

    private func startPolling() {
        if !self.polling, let (pollingTimebase, _, _, _) = self.state {
            self.polling = true
            let pollingGeneration = self.pollingGeneration
            MediaPlayerSurface.poll(node: self, completion: { [weak self] status in
                self?.polling = false

                if let strongSelf = self, let (currentTimebase, requestFrames, _, _) = strongSelf.state, requestFrames {
                    strongSelf.timer?.invalidate()
                    strongSelf.timer = nil
                    if strongSelf.pollingGeneration != pollingGeneration || currentTimebase !== pollingTimebase {
                        if strongSelf.videoInHierarchy {
                            strongSelf.startPolling()
                        }
                        return
                    }
                    switch status {
                    case let .delay(delay):
                        strongSelf.timer = SwiftSignalKit.Timer(timeout: delay, repeat: true, completion: {
                            if let strongSelf = self, let videoLayer = strongSelf.videoLayer, let (currentTimebase, requestFrames, _, _) = strongSelf.state, currentTimebase === pollingTimebase, requestFrames, strongSelf.videoInHierarchy {
                                if videoLayer.isReadyForMoreMediaData {
                                    strongSelf.timer?.invalidate()
                                    strongSelf.timer = nil
                                    strongSelf.startPolling()
                                }
                            }
                        }, queue: Queue.mainQueue())
                        strongSelf.timer?.start()
                    case .finished:
                        break
                    }
                }
            })
        }
    }

    private static func pollInner(node: MediaPlayerSurface, layerTime: Double, state: PollState, completion: @escaping (PollStatus) -> Void) {
        assert(Queue.mainQueue().isCurrent())

        guard node.pollingGeneration == state.generation, node.state != nil, node.videoInHierarchy,
              let (takeFrameQueue, takeFrame) = node.takeFrameAndQueue,
              let videoLayer = node.videoLayer else {
            completion(.finished)
            return
        }
        if !videoLayer.isReadyForMoreMediaData {
            completion(.delay(max(1.0 / 30.0, state.maxTakenTime - layerTime)))
            return
        }

        var state = state

        takeFrameQueue.async { [weak node] in
            switch takeFrame() {
            case let .restoreState(frames, atTime, soft):
                if !soft {
                    Queue.mainQueue().async {
                        guard let strongSelf = node, strongSelf.pollingGeneration == state.generation, let videoLayer = strongSelf.videoLayer else {
                            return
                        }
                        videoLayer.flush()
                    }
                }
                for i in 0 ..< frames.count {
                    let frame = frames[i]
                    let frameTime = CMTimeGetSeconds(frame.position)
                    state.maxTakenTime = frameTime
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
                    Queue.mainQueue().async {
                        guard let strongSelf = node, strongSelf.pollingGeneration == state.generation, let videoLayer = strongSelf.videoLayer else {
                            return
                        }
                        videoLayer.enqueue(frame.sampleBuffer)
                        if #available(macOS 14.4, *) {
                        } else {
                            if !strongSelf.didNotifyVideoLayerReadyForDisplay {
                                strongSelf.didNotifyVideoLayerReadyForDisplay = true
                                strongSelf.hasSentFramesToDisplay?()
                            }
                        }
                    }
                }
                Queue.mainQueue().async {
                    guard let node else {
                        return
                    }
                    MediaPlayerSurface.pollInner(node: node, layerTime: layerTime, state: state, completion: completion)
                }
            case let .frame(frame):
                state.numFrames += 1
                let frameTime = CMTimeGetSeconds(frame.position)
                if frame.resetDecoder {
                    Queue.mainQueue().async {
                        guard let strongSelf = node, strongSelf.pollingGeneration == state.generation, let videoLayer = strongSelf.videoLayer else {
                            return
                        }
                        videoLayer.flush()
                    }
                }

                if frame.decoded && frameTime < layerTime {
                    Queue.mainQueue().async {
                        guard let node else {
                            return
                        }
                        MediaPlayerSurface.pollInner(node: node, layerTime: layerTime, state: state, completion: completion)
                    }
                } else {
                    state.maxTakenTime = frameTime
                    Queue.mainQueue().async {
                        guard let strongSelf = node, strongSelf.pollingGeneration == state.generation, let videoLayer = strongSelf.videoLayer else {
                            return
                        }
                        videoLayer.enqueue(frame.sampleBuffer)
                        if !strongSelf.didNotifyVideoLayerReadyForDisplay {
                            strongSelf.didNotifyVideoLayerReadyForDisplay = true
                            strongSelf.hasSentFramesToDisplay?()
                        }
                    }

                    Queue.mainQueue().async {
                        guard let node else {
                            return
                        }
                        MediaPlayerSurface.pollInner(node: node, layerTime: layerTime, state: state, completion: completion)
                    }
                }
            case .skipFrame:
                Queue.mainQueue().async {
                    guard let node else {
                        return
                    }
                    MediaPlayerSurface.pollInner(node: node, layerTime: layerTime, state: state, completion: completion)
                }
            case .noFrames:
                DispatchQueue.main.async {
                    completion(.finished)
                }
            case .finished:
                DispatchQueue.main.async {
                    completion(.finished)
                }
            }
        }
    }

    private static func poll(node: MediaPlayerSurface, completion: @escaping (PollStatus) -> Void) {
        if let _ = node.videoLayer, let (timebase, _, _, _) = node.state {
            let layerTime = CMTimeGetSeconds(CMTimebaseGetTime(timebase))

            let loopImpl: (PollState) -> Void = { [weak node] state in
                guard let node else {
                    return
                }
                MediaPlayerSurface.pollInner(node: node, layerTime: layerTime, state: state, completion: completion)
            }
            loopImpl(PollState(generation: node.pollingGeneration, numFrames: 0, maxTakenTime: layerTime + 0.1))
        }
    }

    public func updateLayout() {
        let bounds = self.bounds
        if self.clipLayer.frame != bounds {
            self.clipLayer.frame = bounds
        }
        if self.corners != nil {
            self.updateCorners()
        }

        let size = bounds.size
        let fittedRect: CGRect
        if let arguments = self.transformArguments {
            var fittedSize = arguments.imageSize
            if abs(fittedSize.width - size.width).isLessThanOrEqualTo(CGFloat(1.0)) {
                fittedSize.width = size.width
            }
            if abs(fittedSize.height - size.height).isLessThanOrEqualTo(CGFloat(1.0)) {
                fittedSize.height = size.height
            }
            fittedRect = CGRect(origin: CGPoint(x: (size.width - fittedSize.width) / 2.0, y: (size.height - fittedSize.height) / 2.0), size: fittedSize)
        } else {
            fittedRect = CGRect(origin: .zero, size: size)
        }

        if let videoLayer = self.videoLayer {
            videoLayer.position = CGPoint(x: fittedRect.midX, y: fittedRect.midY)
            videoLayer.bounds = CGRect(origin: CGPoint(), size: fittedRect.size)
            self.updateVideoTransform()
        }
    }

    private func invalidatePolling() {
        self.pollingGeneration += 1
        self.timer?.invalidate()
        self.timer = nil
    }

    public func reset(removeImage: Bool = false) {
        self.invalidatePolling()
        if removeImage {
            self.videoLayer?.flushAndRemoveImage()
        } else {
            self.videoLayer?.flush()
        }
        self.updateState()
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

    public var state: (timebase: CMTimebase, requestFrames: Bool, rotationAngle: Double, aspect: Double)? {
        get { self.surface.state }
        set { self.surface.state = newValue }
    }

    public var cornerRadius: CGFloat {
        get { self.surface.cornerRadius }
        set { self.surface.cornerRadius = newValue }
    }

    public var positionFlags: LayoutPositionFlags? {
        get { self.surface.positionFlags }
        set { self.surface.positionFlags = newValue }
    }

    public var corners: ImageCorners? {
        get { self.surface.corners }
        set { self.surface.corners = newValue }
    }

    public var transformArguments: TransformImageArguments? {
        get { self.surface.transformArguments }
        set { self.surface.transformArguments = newValue }
    }

    public init(backgroundThread: Bool = false) {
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
