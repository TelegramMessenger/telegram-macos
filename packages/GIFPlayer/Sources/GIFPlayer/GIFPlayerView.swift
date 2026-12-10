import LottiePlayer
import IdentifiedEquatable
import Cocoa
import LoomNative
import AVFoundation
import SwiftSignalKit
import ObjcUtils
import MediaDecodeXPC

private class AlphaFrameFilter: CIFilter {
    static var kernel: CIColorKernel? = {
        return CIColorKernel(source: """
kernel vec4 alphaFrame(__sample s, __sample m) {
  return vec4( s.rgb, m.r );
}
""")
    }()
    
    var inputImage: CIImage?
    var maskImage: CIImage?
    
    override var outputImage: CIImage? {
        let kernel = AlphaFrameFilter.kernel!
        guard let inputImage = inputImage, let maskImage = maskImage else {
            return nil
        }
        let args = [inputImage as AnyObject, maskImage as AnyObject]
        return kernel.apply(extent: inputImage.extent, arguments: args)
    }
}

let sampleBufferQueue = DispatchQueue(label: "sampleBufferQueue", qos: .default, attributes: [])

private let veryLongTimeInterval = CFTimeInterval(8073216000)

public struct AVGifData : ValueEquatable {
    public let path: String
    let animatedSticker: Bool
    let swapOnComplete: Bool
    private init(path: String, animatedSticker: Bool, swapOnComplete: Bool) {
        self.path = path
        self.swapOnComplete = swapOnComplete
        self.animatedSticker = animatedSticker
    }
    
    public static func dataFrom(_ path: String?, animatedSticker: Bool = false, swapOnComplete: Bool = false) -> AVGifData? {
        if let path = path, FileManager.default.fileExists(atPath: path) {
            return AVGifData(path: path, animatedSticker: animatedSticker, swapOnComplete: swapOnComplete)
        }
        return nil
    }
    public func isValueEqual(to rhs: AVGifData) -> Bool {
        let lhs = self
        return lhs.path == rhs.path && lhs.animatedSticker == rhs.animatedSticker
    }
    
}

private final class TAVSampleBufferDisplayLayer : AVSampleBufferDisplayLayer {
    deinit {
       
    }
}



public final class GIFPlayerSurface {
    
    public var layer: AVSampleBufferDisplayLayer {
        return sampleLayer
    }
    
    private let sampleLayer: TAVSampleBufferDisplayLayer = TAVSampleBufferDisplayLayer()
    
    private let playback = GIFPlaybackState()
    private let _needReset: Atomic<Bool> = Atomic(value: false)
    private let _loopAction: Atomic<(() -> GIFPlayerView.LoopActionResult)?> = Atomic(value: nil)
    private let _swapNext: Atomic<Bool> = Atomic(value: true)
    private let _data: Atomic<AVGifData?> = Atomic(value: nil)
    private let _generation: Atomic<UInt64> = Atomic(value: 0)
    private let retryGate = GIFRetryGate()
    
    public init() {
        sampleLayer.actions = ["onOrderIn":NSNull(),"sublayers":NSNull(),"bounds":NSNull(),"frame":NSNull(),"position":NSNull(),"contents":NSNull(),"opacity":NSNull(), "transform": NSNull()
        ]
        sampleLayer.videoGravity = .resizeAspect
        sampleLayer.backgroundColor = NSColor.clear.cgColor
    }
    
    public func setVideoLayerGravity(_ gravity: AVLayerVideoGravity) {
        sampleLayer.videoGravity = gravity
    }
    
    public var controlTimebase: CMTimebase? {
        return sampleLayer.controlTimebase
    }
    
    public func allowImmediateRetry() {
        retryGate.allowImmediateRetry()
    }
    
    public func set(data: AVGifData?, timebase:CMTimebase? = nil) -> Void {
        assertOnMainThread()
      
        let changed = data != _data.swap(data)
        let retry = data.map { retryGate.hasFailed($0) } ?? false
        if changed || retry {
            let data = retry && !retryGate.beginRetry(data!) ? nil : data
            if !changed && data == nil {
                return
            }
            let generation = _generation.modify { $0 &+ 1 }
            let currentGeneration = _generation
            let retryGate = self.retryGate
            let requestedTimebase = data?.swapOnComplete == true ? self.controlTimebase : timebase
            let layer:AVSampleBufferDisplayLayer = self.sampleLayer
            let playback = self.playback
            let reset = self._needReset
            let swapNext = self._swapNext
            let loopAction = self._loopAction
            let isCurrent = {
                return currentGeneration.with({ $0 }) == generation
            }
            let finishFailure = {
                guard isCurrent() else {
                    return
                }
                if let data = data {
                    retryGate.failed(data)
                }
                stopPlayback(playback, layer: layer, reset: reset, swapNext: swapNext)
            }
            sampleBufferQueue.async {
                guard isCurrent() else {
                    return
                }
                stopPlayback(playback, layer: layer, reset: reset, swapNext: swapNext)
                playback.timebase = requestedTimebase
                guard let data = data else {
                    return
                }
                playback.stopped = false
                _ = swapNext.swap(true)
                IsolatedVideoSource.open(path: data.path, hardware: true, capacity: 4, isCancelled: { !isCurrent() }) { source in
                    sampleBufferQueue.async {
                        guard isCurrent(), !playback.stopped else {
                            return
                        }
                        guard let source = source else {
                            finishFailure()
                            return
                        }
                        playback.source = source
                        layer.requestMediaDataWhenReady(on: sampleBufferQueue, using: {
                            guard isCurrent() else {
                                return
                            }
                            feedPlayback(playback, layer: layer, reset: reset, swapNext: swapNext, loopAction: loopAction, failure: finishFailure)
                        })
                    }
                }
            }
        }
    }
    
    public func reset(with timebase:CMTimebase? = nil, _ resetImage: Bool = true) {
        let generation = _generation.with { $0 }
        let currentGeneration = _generation
        let layer = sampleLayer
        let swapNext = _swapNext
        let playback = self.playback
        sampleBufferQueue.async {
            guard currentGeneration.with({ $0 }) == generation else {
                return
            }
            if resetImage {
                layer.flushAndRemoveImage()
            } else {
                layer.flush()
            }
            _ = swapNext.swap(true)
            playback.timebase = timebase
        }
    }
    
    deinit {
        _ = _generation.modify { $0 &+ 1 }
        _ = _data.swap(nil)
        let layer = sampleLayer
        let playback = self.playback
        let reset = _needReset
        let swapNext = _swapNext
        sampleBufferQueue.async {
            stopPlayback(playback, layer: layer, reset: reset, swapNext: swapNext)
        }
    }
}

open class GIFPlayerView: TransformImageView {
    
    public enum LoopActionResult {
        case pause
    }
    
    public let surface = GIFPlayerSurface()
    
    public var sampleBufferLayer: AVSampleBufferDisplayLayer {
        return surface.layer
    }
    
    private let maskLayer = SimpleShapeLayer()
    
    public var positionFlags: LayoutPositionFlags? {
        didSet {
            if let positionFlags = positionFlags {
                maskLayer.path = CGPath.bubbleCorners(size: frame.size, flags: positionFlags)
                layer?.mask = maskLayer
            } else {
                layer?.mask = nil
            }
        }
    }
    public override init() {
        super.init()
        layer?.addSublayer(surface.layer)
    }
    
    public func setVideoLayerGravity(_ gravity: AVLayerVideoGravity) {
        surface.setVideoLayerGravity(gravity)
    }

    public var controlTimebase: CMTimebase? {
        return surface.controlTimebase
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override func layout() {
        super.layout()
        surface.layer.frame = bounds
    }
    
    open override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            surface.allowImmediateRetry()
        }
    }
    
    public func set(data: AVGifData?, timebase:CMTimebase? = nil) -> Void {
        surface.set(data: data, timebase: timebase)
    }
    
    public func reset(with timebase:CMTimebase? = nil, _ resetImage: Bool = true) {
        surface.reset(with: timebase, resetImage)
    }
    
    public required convenience init(frame frameRect: NSRect) {
        self.init()
        self.frame = frameRect
    }
    
}

final class GIFRetryGate {
    private struct State {
        var data: AVGifData
        var failedAt: CFAbsoluteTime?
        var backoff = MediaDecodeBackoff(initial: 1, maximum: 30)
        var delay: TimeInterval = 0
    }
    
    private let state = Atomic<State?>(value: nil)
    private let now: () -> CFAbsoluteTime
    
    init(now: @escaping () -> CFAbsoluteTime = { CFAbsoluteTimeGetCurrent() }) {
        self.now = now
    }
    
    func failed(_ data: AVGifData) {
        let now = self.now()
        _ = state.modify { current in
            var value = current.flatMap { $0.data == data ? $0 : nil } ?? State(data: data)
            value.failedAt = now
            value.delay = value.backoff.next()
            return value
        }
    }
    
    func hasFailed(_ data: AVGifData) -> Bool {
        return state.with { $0?.data == data && $0?.failedAt != nil }
    }
    
    func beginRetry(_ data: AVGifData) -> Bool {
        let now = self.now()
        var allowed = true
        _ = state.modify { current in
            guard var value = current, value.data == data, let failedAt = value.failedAt else {
                return current
            }
            if now - failedAt >= value.delay {
                value.failedAt = nil
            } else {
                allowed = false
            }
            return value
        }
        return allowed
    }
    
    func allowImmediateRetry() {
        _ = state.modify { current in
            guard var value = current else {
                return nil
            }
            value.backoff.reset()
            value.delay = 0
            return value
        }
    }
}

private final class GIFPlaybackState {
    var source: IsolatedVideoSource?
    var timebase: CMTimebase?
    var timer: CFRunLoopTimer?
    var stopped = true
    var ended = false
    var consumed = false
}

private func removeLoopTimer(_ playback: GIFPlaybackState, layer: AVSampleBufferDisplayLayer) {
    if let timer = playback.timer {
        playback.timer = nil
        if let controlTimebase = layer.controlTimebase {
            CMTimebaseRemoveTimer(controlTimebase, timer: timer)
        }
        CFRunLoopTimerInvalidate(timer)
    }
}

private func stopPlayback(_ playback: GIFPlaybackState, layer: AVSampleBufferDisplayLayer, reset: Atomic<Bool>, swapNext: Atomic<Bool>) {
    playback.stopped = true
    layer.stopRequestingMediaData()
    removeLoopTimer(playback, layer: layer)
    layer.controlTimebase = nil
    layer.flushAndRemoveImage()
    playback.source = nil
    playback.timebase = nil
    playback.ended = false
    playback.consumed = false
    _ = reset.swap(false)
    _ = swapNext.swap(false)
}

private func feedPlayback(_ playback: GIFPlaybackState, layer: AVSampleBufferDisplayLayer, reset: Atomic<Bool>, swapNext: Atomic<Bool>, loopAction: Atomic<(() -> GIFPlayerView.LoopActionResult)?>, failure: () -> Void) {
    guard !playback.stopped, let source = playback.source else {
        return
    }
    if swapNext.swap(false) {
        guard restartPlayback(playback, source: source, layer: layer, reset: reset) else {
            failure()
            return
        }
        layer.flush()
    }
    while !playback.ended, layer.isReadyForMoreMediaData {
        switch source.takeFrame(loop: false) {
        case let .value(frame):
            playback.consumed = true
            if let sampleBuffer = isolatedMediaTrackFrame(frame, filterFrames: source.filterFrames)?.sampleBuffer {
                layer.enqueue(sampleBuffer)
            }
        case .waiting:
            return
        case .end:
            playback.ended = true
            if playback.timer == nil {
                _ = reset.swap(true)
            }
        case .failed:
            failure()
            return
        }
    }
    if playback.ended, reset.swap(false) {
        if let loopActionResult = loopAction.with({ $0?() }) {
            switch loopActionResult {
            case .pause:
                return
            }
        }
        guard restartPlayback(playback, source: source, layer: layer, reset: reset) else {
            failure()
            return
        }
        layer.flush()
    }
}

private func restartPlayback(_ playback: GIFPlaybackState, source: IsolatedVideoSource, layer: AVSampleBufferDisplayLayer, reset: Atomic<Bool>) -> Bool {
    removeLoopTimer(playback, layer: layer)
    var timebase: CMTimebase? = playback.timebase
    playback.timebase = nil
    if timebase == nil {
        guard let createdTimebase = createTimebase()?.takeRetainedValue() else {
            return false
        }
        CMTimebaseSetRate(createdTimebase, rate: 1.0)
        timebase = createdTimebase
    }
    guard let timebase = timebase else {
        return false
    }
    let start = CMTimebaseGetTime(timebase)
    if start.isValid, CMTimeCompare(start, .zero) > 0 {
        source.seek(to: start)
        playback.consumed = false
    } else if playback.consumed || playback.ended {
        source.seek(to: .zero)
        playback.consumed = false
    }
    playback.ended = false
    _ = reset.swap(false)
    
    let duration = source.info.duration
    if duration.isValid, duration.seconds > 0, let runLoop = CFRunLoopGetMain() {
        var context = CFRunLoopTimerContext()
        context.info = UnsafeMutableRawPointer(Unmanaged.passRetained(reset).toOpaque())
        context.release = { info in
            if let info = info {
                Unmanaged<Atomic<Bool>>.fromOpaque(info).release()
            }
        }
        let timer = CFRunLoopTimerCreate(kCFAllocatorDefault, CFAbsoluteTimeGetCurrent(), veryLongTimeInterval, 0, 0, { (_, info) -> Void in
            if let info = info {
                let value = Unmanaged<Atomic<Bool>>.fromOpaque(info).takeUnretainedValue()
                _ = value.swap(true)
            }
        }, &context)
        if let timer = timer {
            playback.timer = timer
            CMTimebaseAddTimer(timebase, timer: timer, runloop: runLoop)
            CFRunLoopAddTimer(runLoop, timer, CFRunLoopMode.defaultMode)
            CMTimebaseSetTimerNextFireTime(timebase, timer: timer, fireTime: duration, flags: 0)
        }
    }
    layer.setAffineTransform(source.info.displayTransform.inverted())
    layer.controlTimebase = timebase
    return true
}
