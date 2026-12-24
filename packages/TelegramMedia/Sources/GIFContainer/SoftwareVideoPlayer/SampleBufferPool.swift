import GIFTiming
import LoomUI
import MediaPlayerCore
import PlatformServices
import SwiftSignalKit

public final class SampleBufferLayer {
    private let lease: GIFLayerLease<LoomVideoLayer>
    private let video: PlatformSampleVideoLayer?
    var layer: LoomVideoLayer { lease.layer }

    init(layer: LoomVideoLayer) {
        let video = sampleVideoDisplay(on: layer)
        video?.gravity = .resizeAspectFill
        self.video = video
        lease = GIFLayerLease(
            layer: layer,
            schedule: { Queue.mainQueue().async($0) },
            flush: { _ in video?.flushAndRemoveImage() },
            resetTransform: { $0.setAffineTransform(.identity) }
        )
    }

    func show(_ sample: AnyObject) {
        perform { video in
            if video.hasFailed { video.flush() }
            video.show(sample)
        }
    }

    func clear() { perform { $0.flushAndRemoveImage() } }

    private func perform(_ work: @escaping (PlatformSampleVideoLayer) -> Void) {
        guard let video else { return }
        if video.isMainThreadOnly { Queue.mainQueue().async { work(video) } } else { work(video) }
    }
}

func takeSampleBufferLayer() -> SampleBufferLayer {
    SampleBufferLayer(layer: LoomEffects.videoLayer())
}
