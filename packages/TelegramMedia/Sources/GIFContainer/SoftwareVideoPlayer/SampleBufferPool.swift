import GIFTiming
import LoomUI
import SwiftSignalKit

public final class SampleBufferLayer {
    private let lease: GIFLayerLease<LoomVideoLayer>
    var layer: LoomVideoLayer { lease.layer }

    init(layer: LoomVideoLayer) {
        lease = GIFLayerLease(
            layer: layer,
            schedule: { Queue.mainQueue().async($0) },
            flush: { $0.flushAndRemoveImage() },
            resetTransform: { $0.setAffineTransform(.identity) }
        )
    }
}

func takeSampleBufferLayer() -> SampleBufferLayer {
    SampleBufferLayer(layer: LoomEffects.videoLayer())
}
