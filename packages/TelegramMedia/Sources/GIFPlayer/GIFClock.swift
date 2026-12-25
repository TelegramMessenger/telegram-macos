import Foundation
import GIFTiming
import LoomCore
import LoomUI
import MediaDecodeXPC
import MediaPlayerCore
import PlatformServices
import SwiftSignalKit

enum GIFClock {
    private static let timescale: Int32 = 7_056_000

    static func make() -> MediaPlayerClock {
        let clock = Platform.current.audio.makeHostClock()
        clock.setRate(1)
        return clock
    }

    static func time(_ clock: MediaPlayerClock) -> MediaTime {
        clock.ticks(timescale: timescale).map { MediaTime(value: $0, timescale: timescale) } ?? .invalid
    }

    static func timescale(of sample: MediaDecodeSampleBuffer) -> Int32? { MediaDecodeVideoSampleTiming(sample).position?.timescale }

    static func attach(_ timer: DispatchSourceTimer, to clock: MediaPlayerClock, firingAt time: MediaTime, _ loop: GIFLoopClock) {
        var remove: (() -> Void)?
        _ = loop.install(attach: {
            remove = clock.schedule(timer, atSeconds: time.seconds)
            return remove != nil
        }, arm: { true }, remove: { remove?() })
    }
}

private final class GIFDisplay: GIFDisplayTarget {
    private let layer: LoomVideoLayer
    private let video: PlatformSampleVideoLayer?
    private let clock = Atomic<MediaPlayerClock?>(value: nil)

    init(_ layer: LoomVideoLayer) {
        self.layer = layer
        video = makeSampleVideoLayer(layer)
        video?.gravity = .resizeAspect
    }

    var isReadyForMoreMediaData: Bool { video?.isReadyForMoreMediaData ?? false }
    var controlTimebase: MediaPlayerClock? {
        get { clock.with { $0 } }
        set {
            _ = clock.swap(newValue)
            video?.clock = newValue?.nativeClock
        }
    }
    func enqueue(_ sampleBuffer: MediaDecodeSampleBuffer) { video?.enqueue(sampleBuffer) }
    func flush() { video?.flush() }
    func flushAndRemoveImage() { video?.flushAndRemoveImage() }
    func stopRequestingMediaData() { video?.stopRequestingMediaData() }
    func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping @Sendable () -> Void) { video?.requestMediaDataWhenReady(on: queue, using: block) }
    func setAffineTransform(_ transform: CGAffineTransform) {
        #if os(macOS) && !LOOM_PORTABLE
        layer.setAffineTransform(transform)
        #else
        DispatchQueue.main.async { [layer] in layer.setAffineTransform(transform) }
        #endif
    }
    func protect() { video?.preventsCapture = true }
}

func makeGIFDisplay(_ layer: LoomVideoLayer) -> any GIFDisplayTarget { GIFDisplay(layer) }

#if !os(macOS) || LOOM_PORTABLE
extension SimpleLayer {
    func disableActions() {}
}
#endif
