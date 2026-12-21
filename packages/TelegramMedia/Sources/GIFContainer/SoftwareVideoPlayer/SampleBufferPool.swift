import Foundation
import AVFoundation
import LoomUI
import SwiftSignalKit

public final class SampleBufferLayer {
    let layer: AVSampleBufferDisplayLayer
    private let enqueue: (AVSampleBufferDisplayLayer) -> Void
    
    init(layer: AVSampleBufferDisplayLayer, enqueue: @escaping (AVSampleBufferDisplayLayer) -> Void) {
        self.layer = layer
        self.enqueue = enqueue
    }
    
    deinit {
        self.enqueue(self.layer)
    }
}

func takeSampleBufferLayer() -> SampleBufferLayer {
    SampleBufferLayer(layer: LoomEffects.videoLayer(), enqueue: { layer in
        Queue.mainQueue().async {
            layer.flushAndRemoveImage()
            layer.setAffineTransform(CGAffineTransform.identity)
        }
    })
}
