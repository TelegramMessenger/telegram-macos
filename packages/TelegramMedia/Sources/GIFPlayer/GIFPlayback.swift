import Foundation
import GIFTiming
import LoomCore
import LoomUI
import MediaDecodeXPC
import PlatformServices
import SwiftSignalKit

final class GIFDisplay {
    let layer: LoomVideoLayer
    let video: PlatformSampleVideoLayer?

    init(layer: LoomVideoLayer, video: PlatformSampleVideoLayer?) {
        (self.layer, self.video) = (layer, video)
        video?.gravity = .resizeAspect
    }
}

enum GIFFrameOutput {
    case value(AnyObject?)
    case waiting
    case end
    case failed
}

protocol GIFPlaybackSource: AnyObject {
    var duration: MediaTime { get }
    var displayTransform: CGAffineTransform { get }
    func takeNextFrame() -> GIFFrameOutput
    func seek(toTimestamp time: MediaDecodeTimestamp?)
    func setOnAvailable(_ callback: (() -> Void)?)
}

final class GIFPlaybackState {
    var mirror: GIFDisplay?
    var scale: Atomic<Int32>?
    var source: (any GIFPlaybackSource)?
    var clock: PlatformMediaClock?
    var timer: DispatchSourceTimer?
    var loop = GIFLoopClock(duration: 0)
    let swapNext = Atomic<Bool>(value: true)
    let waitingForData = Atomic<Bool>(value: false)
    var stopped = true
    var ended: Bool { loop.ended }
    var needsRewind = false
    var feed: (() -> Void)?
}

func removeLoopTimer(_ playback: GIFPlaybackState) {
    playback.loop.stop()
    playback.timer?.cancel()
    playback.timer = nil
}

func resetPlayback(_ playback: GIFPlaybackState, display: GIFDisplay, clock: PlatformMediaClock?, resetImage: Bool) {
    if resetImage { display.video?.flushAndRemoveImage(); playback.mirror?.video?.flushAndRemoveImage() }
    else { display.video?.flush(); playback.mirror?.video?.flush() }
    _ = playback.swapNext.swap(true)
    playback.clock = clock
    playback.feed?()
}

func stopPlayback(_ playback: GIFPlaybackState, display: GIFDisplay) {
    playback.stopped = true
    playback.feed = nil
    _ = playback.waitingForData.swap(false)
    display.video?.stopRequestingMediaData()
    removeLoopTimer(playback)
    display.video?.clock = nil
    display.video?.flushAndRemoveImage()
    playback.mirror?.video?.flushAndRemoveImage()
    playback.mirror?.video?.clock = nil
    playback.source?.setOnAvailable(nil)
    playback.source = nil
    playback.clock = nil
    playback.needsRewind = false
    _ = playback.swapNext.swap(false)
}

func startPlayback(_ playback: GIFPlaybackState, source: any GIFPlaybackSource, display: GIFDisplay, queue: DispatchQueue, isCurrent: @escaping () -> Bool, failure: @escaping () -> Void) {
    playback.source = source
    playback.feed = { [weak playback, weak display] in
        guard let playback, let display else { return }
        feedPlayback(playback, display: display, queue: queue, isCurrent: isCurrent, failure: failure)
    }
    source.setOnAvailable { [weak playback, weak display] in
        guard let playback, let display, playback.waitingForData.swap(false) else { return }
        queue.async {
            feedPlayback(playback, display: display, queue: queue, isCurrent: isCurrent, failure: failure)
        }
    }
    display.video?.requestMediaDataWhenReady(on: queue, using: { [weak playback, weak display] in
        guard let playback, let display else { return }
        feedPlayback(playback, display: display, queue: queue, isCurrent: isCurrent, failure: failure)
    })
}

func feedPlayback(_ playback: GIFPlaybackState, display: GIFDisplay, queue: DispatchQueue, isCurrent: @escaping () -> Bool, failure: @escaping () -> Void) {
    guard isCurrent(), !playback.stopped, let source = playback.source else { return }
    guard let video = display.video else { return }
    if playback.swapNext.swap(false) {
        restartPlayback(playback, source: source, display: display, queue: queue)
        video.flush()
    }
    var restarted = false
    while true {
        while !playback.ended, video.isReadyForMoreMediaData {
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
                    video.enqueue(sampleBuffer)
                    if let mirror = playback.mirror?.video, mirror.isReadyForMoreMediaData { mirror.enqueue(sampleBuffer) }
                }
            case .waiting: return
            case .end:
                _ = playback.waitingForData.swap(false)
                playback.needsRewind = true
                playback.loop.finishDecoding()
            case .failed:
                _ = playback.waitingForData.swap(false)
                failure()
                return
            }
        }
        if !restarted, playback.loop.readyToLoop {
            restartPlayback(playback, source: source, display: display, queue: queue)
            restarted = true
            video.flush()
            continue
        }
        return
    }
}

func startGIFClock(_ requested: PlatformMediaClock?, needsRewind: inout Bool, seek: (MediaDecodeTimestamp?) -> Void) -> PlatformMediaClock {
    let clock = requested ?? Platform.current.audio.makeHostClock()
    if requested == nil { clock.setRate(1.0) }
    let resume = requested?.time.flatMap { $0.ticks > 0 ? MediaDecodeTimestamp(value: $0.ticks, timescale: $0.timescale) : nil }
    if resume != nil || needsRewind {
        seek(resume ?? .zero)
    }
    needsRewind = resume != nil
    return clock
}

func restartPlayback(_ playback: GIFPlaybackState, source: any GIFPlaybackSource, display: GIFDisplay, queue: DispatchQueue) {
    removeLoopTimer(playback)
    let clock = startGIFClock(playback.clock, needsRewind: &playback.needsRewind, seek: source.seek)
    playback.clock = nil
    let duration = source.duration
    let loop = GIFLoopClock(duration: duration.seconds)
    playback.loop = loop
    if loop.needsTimer {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        playback.timer = timer
        timer.setEventHandler { [weak playback, weak loop] in
            guard let playback, let loop, playback.loop === loop else { return }
            if loop.needsTimer {
                if let delay = loop.nextCheck(position: clock.seconds, rate: clock.rate) {
                    playback.timer?.schedule(deadline: .now() + delay)
                    return
                }
            } else {
                loop.timerFired()
            }
            playback.feed?()
        }
        if let time = PlatformVideoTime(ticks: duration.value, timescale: duration.timescale), let attached = clock.attach(timer, firingAt: time) {
            _ = loop.install(attach: { true }, arm: { true }, remove: attached.cancel)
        }
        if loop.needsTimer { timer.schedule(deadline: .now()) }
        timer.resume()
    }
    let transform = source.displayTransform.inverted()
    display.layer.setAffineTransform(transform)
    playback.mirror?.video?.flush()
    playback.mirror?.layer.setAffineTransform(transform)
    playback.mirror?.video?.clock = clock.nativeClock
    display.video?.clock = clock.nativeClock
}
