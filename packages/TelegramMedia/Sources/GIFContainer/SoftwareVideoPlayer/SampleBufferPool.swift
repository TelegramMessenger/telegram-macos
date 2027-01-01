import Colors
import Foundation
import FoundationUtils
import GIFTiming
import MediaDecodeXPC
import MediaPlayerCore
import PlatformServices
import LoomApp
import LoomUI
import SwiftSignalKit

public final class SampleBufferLayer {
    private let lease: GIFLayerLease<LoomVideoLayer>
    var layer: LoomVideoLayer { lease.layer }
    let video: PlatformSampleVideoLayer?
    private let shown = Atomic<MediaDecodeSampleBuffer?>(value: nil)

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
        _ = shown.swap(sample)
    }

    func removeImage() {
        video?.flushAndRemoveImage()
        _ = shown.swap(nil)
    }

    func picture(filling size: CGSize) -> LoomPixelImage? {
        guard let sample = shown.with({ $0 }), let image = Platform.current.videoMedia?.image(fromSampleBuffer: sample)?.cgImage else { return nil }
        let whole = CGSize(width: image.width, height: image.height), part = size.aspectFitted(whole)
        guard part.width > 0, part.height > 0 else { return image }
        return image.cropping(to: CGRect(x: floor((whole.width - part.width) / 2), y: floor((whole.height - part.height) / 2), width: part.width, height: part.height)) ?? image
    }
}

func takeSampleBufferLayer() -> SampleBufferLayer {
    SampleBufferLayer(layer: LoomEffects.videoLayer())
}
