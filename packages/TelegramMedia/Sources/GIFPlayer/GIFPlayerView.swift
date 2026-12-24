import LottiePlayer
import GIFTiming
import Strings
import Foundation
import PlatformServices; import FoundationUtils
import LoomUI
import LoomCore
import SwiftSignalKit
import ObjcUtils
import MediaDecodeXPC

let sampleBufferQueue = DispatchQueue(label: "sampleBufferQueue", qos: .default, attributes: [])

public struct AVGifData : ValueEquatable {
    public let path: String
    let animatedSticker: Bool
    let swapOnComplete: Bool

    public static func dataFrom(_ path: String?, animatedSticker: Bool = false, swapOnComplete: Bool = false) -> AVGifData? {
        guard let path, FileManager.default.fileExists(atPath: path) else { return nil }
        return AVGifData(path: path, animatedSticker: animatedSticker, swapOnComplete: swapOnComplete)
    }

    public func isValueEqual(to rhs: AVGifData) -> Bool {
        return path == rhs.path && animatedSticker == rhs.animatedSticker
    }
    
}

public final class GIFPlayerMirror: LoomLayerProvider {
    fileprivate let display = LoomEffects.videoLayer()
    public var nativeContent: LoomHostLayer { display }
    public init(protected: Bool) {
        if protected, #available(macOS 10.15, *) { display.preventsCapture = true }
        display.videoGravity = .resizeAspect
    }
    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {}
}

public final class GIFPlayerSurface {
    public var layer: LoomVideoLayer { sampleLayer }
    private let sampleLayer = LoomEffects.videoLayer()
    private var link: LoomFrameLink?
    private let ticks: [Int64]
    private let onIndex: ((Int) -> Void)?
    private var index = 0
    private let playback = GIFPlaybackState()
    private let _data: Atomic<AVGifData?> = Atomic(value: nil)
    private let _generation: Atomic<UInt64> = Atomic(value: 0)
    private let retryGate = GIFRetryGate()
    
    public init(mirror: GIFPlayerMirror? = nil, ticks: [Int64] = [], onIndex: ((Int) -> Void)? = nil) {
        self.ticks = ticks
        self.onIndex = onIndex
        playback.mirror = mirror?.display
        if ticks.last ?? 0 > 0 { playback.scale = Atomic(value: CMTimeScale(0)) }
        sampleLayer.actions = ["onOrderIn":NSNull(),"sublayers":NSNull(),"bounds":NSNull(),"frame":NSNull(),"position":NSNull(),"contents":NSNull(),"opacity":NSNull(), "transform": NSNull()
        ]
        sampleLayer.videoGravity = .resizeAspect
        sampleLayer.backgroundColor = PlatformColor.clear.cgColor
    }
    
    public var controlTimebase: CMTimebase? { sampleLayer.controlTimebase }
    public func allowImmediateRetry() { retryGate.allowImmediateRetry() }

    private func tick() {
        guard let timebase = controlTimebase, let scale = playback.scale?.with({ $0 }), scale > 0 else { return }
        let now = CMTimeConvertScale(CMTimebaseGetTime(timebase), timescale: scale, method: .roundTowardZero)
        guard now.isNumeric else { return }
        let old = index
        if index > 0, ticks[index - 1] > now.value { index = 0 }
        while index < ticks.count && ticks[index] <= now.value { index += 1 }
        if index != old { onIndex?(index) }
    }
    
    private static func nativeTimebase(_ timebase: AnyObject?) -> CMTimebase? {
        guard let timebase, CFGetTypeID(timebase) == CMTimebaseGetTypeID() else { return nil }
        return (timebase as! CMTimebase)
    }

    public func set(data: AVGifData?, timebase: AnyObject? = nil) -> Void {
        let timebase = Self.nativeTimebase(timebase)
        assert(Thread.isMainThread)
      
        let changed = data != _data.swap(data)
        let retry = data.map { retryGate.hasFailed($0) } ?? false
        if changed || retry {
            let data = retry && !retryGate.beginRetry(data!) ? nil : data
            guard changed || data != nil else { return }
            if playback.scale != nil {
                link?.invalidate()
                link = data == nil ? nil : LoomScreenFrames.shared.link { [weak self] _ in self?.tick() }
                if data == nil, index != 0 { index = 0; onIndex?(0) }
            }
            let generation = _generation.modify { $0 &+ 1 }
            let requestedTimebase = data?.swapOnComplete == true ? controlTimebase : timebase
            let layer = sampleLayer
            let isCurrent = { [current = _generation] in current.with { $0 } == generation }
            let finishFailure = { [weak self, retryGate, playback] in
                guard isCurrent() else { return }
                if let data { retryGate.failed(data) }
                if playback.scale != nil {
                    DispatchQueue.main.async { [weak self] in
                        guard isCurrent() else { return }
                        self?.link?.invalidate()
                    }
                }
                stopPlayback(playback, layer: layer)
            }
            sampleBufferQueue.async { [playback] in
                guard isCurrent() else { return }
                stopPlayback(playback, layer: layer)
                playback.timebase = requestedTimebase
                guard let data = data else { return }
                playback.stopped = false
                _ = playback.swapNext.swap(true)
                IsolatedVideoSource.open(path: data.path, hardware: true, capacity: 4, isCancelled: { !isCurrent() }) { source in
                    sampleBufferQueue.async {
                        guard isCurrent(), !playback.stopped else { return }
                        guard let source else { return finishFailure() }
                        startPlayback(playback, source: source, layer: layer, queue: sampleBufferQueue, isCurrent: isCurrent, failure: finishFailure)
                    }
                }
            }
        }
    }
    
    public func reset(with timebase: AnyObject? = nil, _ resetImage: Bool = true) {
        let timebase = Self.nativeTimebase(timebase)
        let generation = _generation.with { $0 }
        sampleBufferQueue.async { [current = _generation, layer = sampleLayer, playback] in
            guard current.with({ $0 }) == generation else { return }
            resetPlayback(playback, layer: layer, timebase: timebase, resetImage: resetImage)
        }
    }
    
    deinit {
        link?.invalidate()
        _ = _generation.modify { $0 &+ 1 }
        _ = _data.swap(nil)
        sampleBufferQueue.async { [layer = sampleLayer, playback] in
            stopPlayback(playback, layer: layer)
        }
    }
}

public final class GIFPlayer: LoomLayerProvider {
    
    public let surface: GIFPlayerSurface
    public let thumbnailLayer = LoomImageLoad()
    
    public var sampleBufferLayer: LoomVideoLayer {
        return surface.layer
    }
    
    public let nativeContent: LoomHostLayer = SimpleLayer()
    public lazy var slot: LoomLayerSlot = {
        let slot = LoomLayerSlot()
        thumbnailLayer.didDisplay = { [weak host = slot.view] image in if let host { LoomScopedImageCache.noteDisplayed(image, in: host) } }
        slot.view.layer?.addSublayer(layer)
        slot.onResize = { [weak self] size in self?.resize(size) }
        slot.onMove = { [weak self, weak slot] changed in
            guard changed else { return }
            self?.thumbnailLayer.noteDisplay()
            if slot?.view.window != nil { self?.surface.allowImmediateRetry() }
        }
        return slot
    }()

    public init(surface: GIFPlayerSurface = GIFPlayerSurface(), protected: Bool = false) {
        self.surface = surface
        if protected, #available(macOS 10.15, *) {
            thumbnailLayer.preventsCapture = true
            surface.layer.preventsCapture = true
        }
        layer.disableActions()
        layer.addSublayer(thumbnailLayer.layer)
        layer.addSublayer(surface.layer)
    }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        if surface.layer.frame.size != size { resize(size) }
    }

    public func resize(_ size: CGSize) {
        layer.frame = CGRect(origin: .zero, size: size)
        thumbnailLayer.layer.frame = layer.bounds
        surface.layer.frame = layer.bounds
    }

    public func clear() {
        thumbnailLayer.clear()
    }
    
    public func set(data: AVGifData?, timebase: AnyObject? = nil) -> Void {
        surface.set(data: data, timebase: timebase)
    }
    
    public func reset(with timebase: AnyObject? = nil, _ resetImage: Bool = true) {
        surface.reset(with: timebase, resetImage)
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

enum GIFFrameOutput {
    case value(AnyObject?)
    case waiting
    case end
    case failed
}

protocol GIFPlaybackSource: AnyObject {
    var duration: CMTime { get }
    var displayTransform: CGAffineTransform { get }
    func takeNextFrame() -> GIFFrameOutput
    func seek(to time: CMTime)
    func setOnAvailable(_ callback: (() -> Void)?)
}

extension IsolatedVideoSource: GIFPlaybackSource {
    var duration: CMTime { info.duration.isNumeric ? CMTime(value: info.duration.value, timescale: info.duration.timescale) : .invalid }
    var displayTransform: CGAffineTransform { info.displayTransform }

    func seek(to time: CMTime) {
        seek(toTimestamp: time.isNumeric ? MediaDecodeTimestamp(value: time.value, timescale: time.timescale, epoch: time.epoch) : nil)
    }

    func takeNextFrame() -> GIFFrameOutput {
        switch takeFrame(loop: false) {
        case let .value(frame):
            return .value(isolatedMediaTrackFrame(frame, filterFrames: filterFrames)?.sampleBuffer)
        case .waiting: return .waiting
        case .end: return .end
        case .failed: return .failed
        }
    }
}

protocol GIFDisplayTarget: AnyObject {
    var isReadyForMoreMediaData: Bool { get }
    var controlTimebase: CMTimebase? { get set }
    func enqueue(_ sampleBuffer: AnyObject)
    func flush()
    func flushAndRemoveImage()
    func stopRequestingMediaData()
    func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping @Sendable () -> Void)
    func setAffineTransform(_ m: CGAffineTransform)
}

extension LoomVideoLayer: GIFDisplayTarget {
    func enqueue(_ sampleBuffer: AnyObject) {
        Platform.current.sampleBuffers?.enqueueSample(sampleBuffer, on: self)
    }
}

final class GIFPlaybackState {
    var mirror: (any GIFDisplayTarget)?
    var scale: Atomic<CMTimeScale>?
    var source: (any GIFPlaybackSource)?
    var timebase: CMTimebase?
    var timer: DispatchSourceTimer?
    var clock = GIFLoopClock(duration: 0)
    let swapNext = Atomic<Bool>(value: true)
    let waitingForData = Atomic<Bool>(value: false)
    var stopped = true
    var ended: Bool { clock.ended }
    var needsRewind = false
    var feed: (() -> Void)?
}

func removeLoopTimer(_ playback: GIFPlaybackState) {
    playback.clock.stop()
    playback.timer?.cancel()
    playback.timer = nil
}

func resetPlayback(_ playback: GIFPlaybackState, layer: any GIFDisplayTarget, timebase: CMTimebase?, resetImage: Bool) {
    if resetImage { layer.flushAndRemoveImage(); playback.mirror?.flushAndRemoveImage() }
    else { layer.flush(); playback.mirror?.flush() }
    _ = playback.swapNext.swap(true)
    playback.timebase = timebase
    playback.feed?()
}

func stopPlayback(_ playback: GIFPlaybackState, layer: any GIFDisplayTarget) {
    playback.stopped = true
    playback.feed = nil
    _ = playback.waitingForData.swap(false)
    layer.stopRequestingMediaData()
    removeLoopTimer(playback)
    layer.controlTimebase = nil
    layer.flushAndRemoveImage()
    playback.mirror?.flushAndRemoveImage()
    playback.mirror?.controlTimebase = nil
    playback.source?.setOnAvailable(nil)
    playback.source = nil
    playback.timebase = nil
    playback.needsRewind = false
    _ = playback.swapNext.swap(false)
}

func startPlayback(_ playback: GIFPlaybackState, source: any GIFPlaybackSource, layer: any GIFDisplayTarget, queue: DispatchQueue, isCurrent: @escaping () -> Bool, failure: @escaping () -> Void) {
    playback.source = source
    playback.feed = { [weak playback, weak layer] in
        guard let playback, let layer else { return }
        feedPlayback(playback, layer: layer, queue: queue, isCurrent: isCurrent, failure: failure)
    }
    source.setOnAvailable { [weak playback, weak layer] in
        guard let playback, let layer, playback.waitingForData.swap(false) else { return }
        queue.async {
            feedPlayback(playback, layer: layer, queue: queue, isCurrent: isCurrent, failure: failure)
        }
    }
    layer.requestMediaDataWhenReady(on: queue, using: { [weak playback, weak layer] in
        guard let playback, let layer else { return }
        feedPlayback(playback, layer: layer, queue: queue, isCurrent: isCurrent, failure: failure)
    })
}

func feedPlayback(_ playback: GIFPlaybackState, layer: any GIFDisplayTarget, queue: DispatchQueue, isCurrent: @escaping () -> Bool, failure: @escaping () -> Void) {
    guard isCurrent(), !playback.stopped, let source = playback.source else { return }
    if playback.swapNext.swap(false) {
        guard restartPlayback(playback, source: source, layer: layer, queue: queue) else {
            failure()
            return
        }
        layer.flush()
    }
    var restarted = false
    while true {
        while !playback.ended, layer.isReadyForMoreMediaData {
            var next = source.takeNextFrame()
            if case .waiting = next {
                _ = playback.waitingForData.swap(true)
                next = source.takeNextFrame()
            }
            switch next {
            case let .value(sampleBuffer):
                _ = playback.waitingForData.swap(false)
                playback.needsRewind = true
                if let sampleBuffer {
                    if let scale = Platform.current.sampleBuffers?.sampleTimescale(sampleBuffer) {
                        _ = playback.scale?.swap(scale)
                    }
                    layer.enqueue(sampleBuffer)
                    if let mirror = playback.mirror, mirror.isReadyForMoreMediaData { mirror.enqueue(sampleBuffer) }
                }
            case .waiting: return
            case .end:
                _ = playback.waitingForData.swap(false)
                playback.needsRewind = true
                playback.clock.finishDecoding()
            case .failed:
                _ = playback.waitingForData.swap(false)
                failure()
                return
            }
        }
        if !restarted, playback.clock.readyToLoop {
            guard restartPlayback(playback, source: source, layer: layer, queue: queue) else {
                failure()
                return
            }
            restarted = true
            layer.flush()
            continue
        }
        return
    }
}

func startGIFTimebase(_ requested: CMTimebase?, needsRewind: inout Bool, seek: (CMTime) -> Void) -> CMTimebase? {
    let timebase: CMTimebase
    let start: CMTime
    if let requested {
        timebase = requested
        start = CMTimebaseGetTime(requested)
    } else {
        guard let createdTimebase = createTimebase()?.takeRetainedValue() else {
            return nil
        }
        CMTimebaseSetRate(createdTimebase, rate: 1.0)
        timebase = createdTimebase
        start = .zero
    }
    let resume = start.isValid && CMTimeCompare(start, .zero) > 0
    if resume || needsRewind {
        seek(resume ? start : .zero)
    }
    needsRewind = resume
    return timebase
}

func restartPlayback(_ playback: GIFPlaybackState, source: any GIFPlaybackSource, layer: any GIFDisplayTarget, queue: DispatchQueue) -> Bool {
    removeLoopTimer(playback)
    guard let timebase = startGIFTimebase(playback.timebase, needsRewind: &playback.needsRewind, seek: source.seek) else {
        return false
    }
    playback.timebase = nil
    let duration = source.duration
    let clock = GIFLoopClock(duration: duration.seconds)
    playback.clock = clock
    if clock.needsTimer {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        playback.timer = timer
        timer.setEventHandler { [weak playback, weak clock] in
            guard let playback, let clock, playback.clock === clock else { return }
            if clock.needsTimer {
                if let delay = clock.nextCheck(position: CMTimebaseGetTime(timebase).seconds, rate: CMTimebaseGetEffectiveRate(timebase)) {
                    playback.timer?.schedule(deadline: .now() + delay)
                    return
                }
            } else {
                clock.timerFired()
            }
            playback.feed?()
        }
        if let dispatchSource = timer as? DispatchSource {
            _ = clock.install(attach: { CMTimebaseAddTimerDispatchSource(timebase, timerSource: dispatchSource) == 0 }, arm: {
                CMTimebaseSetTimerDispatchSourceNextFireTime(timebase, timerSource: dispatchSource, fireTime: duration, flags: 0) == 0
            }, remove: { CMTimebaseRemoveTimerDispatchSource(timebase, timerSource: dispatchSource) })
        }
        if clock.needsTimer { timer.schedule(deadline: .now()) }
        timer.resume()
    }
    layer.setAffineTransform(source.displayTransform.inverted())
    playback.mirror?.flush()
    playback.mirror?.setAffineTransform(source.displayTransform.inverted())
    playback.mirror?.controlTimebase = timebase
    layer.controlTimebase = timebase
    return true
}
