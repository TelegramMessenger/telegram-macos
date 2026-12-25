import GIFTiming
import MediaDecodeXPC
import MediaPlayerCore
import PlatformServices
import LoomUI
import SwiftSignalKit

public final class SampleBufferLayer {
    private let lease: GIFLayerLease<LoomVideoLayer>
    var layer: LoomVideoLayer { lease.layer }
    let video: PlatformSampleVideoLayer?

    init(layer: LoomVideoLayer) {
        let video = makeSampleVideoLayer(layer)
        self.video = video
        lease = GIFLayerLease(
            layer: layer,
            schedule: { Queue.mainQueue().async($0) },
            flush: { _ in video?.flushAndRemoveImage() },
            resetTransform: { $0.setAffineTransform(.identity) }
        )
    }

    func show(_ sample: MediaDecodeSampleBuffer) {
        #if !canImport(AVFoundation) || LOOM_PORTABLE
        video?.mark(sample, display: .immediate, resetsDecoder: false)
        #endif
        video?.enqueue(sample)
    }
}

func takeSampleBufferLayer() -> SampleBufferLayer {
    SampleBufferLayer(layer: LoomEffects.videoLayer())
}
