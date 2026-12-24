import LottiePlayer
import Strings
import Foundation
import PlatformServices; import FoundationUtils
import LoomUI
import LoomCore
import SwiftSignalKit
import MediaDecodeXPC
import MediaPlayerCore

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

private extension GIFDisplay {
    convenience init() {
        let layer = LoomEffects.videoLayer()
        self.init(layer: layer, video: sampleVideoDisplay(on: layer))
    }
}

public final class GIFPlayerMirror: LoomLayerProvider {
    fileprivate let display = GIFDisplay()
    public var nativeContent: LoomHostLayer { display.layer }
    public init(protected: Bool) {
        if protected { display.video?.preventsCapture = true }
    }
    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {}
}

public final class GIFPlayerSurface {
    public var layer: LoomVideoLayer { display.layer }
    fileprivate let display = GIFDisplay()
    private let queue: DispatchQueue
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
        queue = display.video?.isMainThreadOnly == true ? .main : sampleBufferQueue
        playback.mirror = mirror?.display
        if ticks.last ?? 0 > 0 { playback.scale = Atomic(value: Int32(0)) }
        layer.backgroundColor = PlatformColor.clear.cgColor
    }
    
    private var clock: PlatformMediaClock? { display.video?.clock.flatMap(Platform.current.audio.clock(following:)) }
    public func allowImmediateRetry() { retryGate.allowImmediateRetry() }

    private func tick() {
        guard let clock, let scale = playback.scale?.with({ $0 }), scale > 0, let now = clock.ticks(in: scale) else { return }
        let old = index
        if index > 0, ticks[index - 1] > now { index = 0 }
        while index < ticks.count && ticks[index] <= now { index += 1 }
        if index != old { onIndex?(index) }
    }
    
    public func set(data: AVGifData?, timebase: AnyObject? = nil) -> Void {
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
            let requested = data?.swapOnComplete == true ? clock : timebase.flatMap(Platform.current.audio.clock(following:))
            let isCurrent = { [current = _generation] in current.with { $0 } == generation }
            let finishFailure = { [weak self, retryGate, playback, display] in
                guard isCurrent() else { return }
                if let data { retryGate.failed(data) }
                if playback.scale != nil {
                    DispatchQueue.main.async { [weak self] in
                        guard isCurrent() else { return }
                        self?.link?.invalidate()
                    }
                }
                stopPlayback(playback, display: display)
            }
            queue.async { [playback, display, queue] in
                guard isCurrent() else { return }
                stopPlayback(playback, display: display)
                playback.clock = requested
                guard let data = data else { return }
                playback.stopped = false
                _ = playback.swapNext.swap(true)
                IsolatedVideoSource.open(path: data.path, hardware: true, capacity: 4, isCancelled: { !isCurrent() }) { source in
                    queue.async {
                        guard isCurrent(), !playback.stopped else { return }
                        guard let source else { return finishFailure() }
                        startPlayback(playback, source: source, display: display, queue: queue, isCurrent: isCurrent, failure: finishFailure)
                    }
                }
            }
        }
    }
    
    public func reset(with timebase: AnyObject? = nil, _ resetImage: Bool = true) {
        let clock = timebase.flatMap(Platform.current.audio.clock(following:))
        let generation = _generation.with { $0 }
        queue.async { [current = _generation, display, playback] in
            guard current.with({ $0 }) == generation else { return }
            resetPlayback(playback, display: display, clock: clock, resetImage: resetImage)
        }
    }
    
    deinit {
        link?.invalidate()
        _ = _generation.modify { $0 &+ 1 }
        _ = _data.swap(nil)
        queue.async { [display, playback] in
            stopPlayback(playback, display: display)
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
        if protected {
            if #available(macOS 10.15, *) { thumbnailLayer.preventsCapture = true }
            surface.display.video?.preventsCapture = true
        }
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

extension IsolatedVideoSource: GIFPlaybackSource {
    var duration: MediaTime { info.duration }
    var displayTransform: CGAffineTransform {
        guard let matrix = info.displayMatrix else { return CGAffineTransform(rotationAngle: info.rotationRadians) }
        return CGAffineTransform(a: matrix.a, b: matrix.b, c: matrix.c, d: matrix.d, tx: matrix.tx, ty: matrix.ty)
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
