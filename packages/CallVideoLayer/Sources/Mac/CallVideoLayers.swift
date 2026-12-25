import CallParts
import FoundationUtils
import LoomCore
import LoomUI
import MetalEngine
import PlatformMac

final class CallVideoLayers {
    let root = SimpleLayer()
    private let videoLayer = PrivateCallVideoLayer()
    private var layout: CallVideoRenderLayout?

    var output: VideoSourceOutput? { videoLayer.video }

    init() {
        videoLayer.blurredLayer.opacity = 0.2
        videoLayer.isDoubleSided = false
        videoLayer.contentsGravity = .resizeAspect
        root.contentsGravity = .resizeAspect
        videoLayer.blurredLayer.contentsGravity = .resizeAspectFill
        root.masksToBounds = true
        root.addSublayer(videoLayer.blurredLayer)
        root.addSublayer(videoLayer)
    }

    func resize(to size: CGSize, curve: LoomCurve?) {
        let frame = CGRect(origin: .zero, size: size)
        for layer in [root, videoLayer.blurredLayer, videoLayer] { LoomCurve.place(layer, in: frame, curve: curve) }
        if let output, !videoLayer.isHidden { updateRenderSpecs(resolution: output.frame.metrics.displayResolution) }
    }

    func setGravity(fills: Bool) {
        videoLayer.contentsGravity = fills ? .resizeAspectFill : .resizeAspect
        root.contentsGravity = videoLayer.contentsGravity
    }

    func clear() {
        root.contents = nil
        videoLayer.isHidden = true
        videoLayer.blurredLayer.isHidden = true
        layout = nil
        videoLayer.renderSpec = nil
        videoLayer.blurredRenderSpec = nil
        videoLayer.video = nil
    }

    func show(_ output: VideoSourceOutput) -> Bool {
        if case let .software(image) = output.textureLayout {
            guard let contents = image.cgImage else { return false }
            videoLayer.isHidden = true
            root.contents = contents
        } else {
            if videoLayer.isHidden {
                root.contents = nil
                videoLayer.isHidden = false
            }
            updateRenderSpecs(resolution: output.frame.metrics.displayResolution)
        }
        videoLayer.video = output
        return true
    }

    func render() {
        if !videoLayer.isHidden { videoLayer.setNeedsUpdate() }
    }

    private func updateRenderSpecs(resolution: CGSize) {
        let bounds = root.bounds.size
        let scale = System.backingScale
        if layout?.matches(resolution: resolution, bounds: bounds, scale: scale) == true { return }
        let next = CallVideoRenderLayout(resolution: resolution, bounds: bounds, scale: scale, fit: resolution.aspectFitted)
        layout = next
        func spec(_ size: CGSize) -> RenderLayerSpec {
            RenderLayerSpec(size: RenderSize(width: max(1, Int(size.width)), height: max(1, Int(size.height))), edgeInset: 1)
        }
        videoLayer.renderSpec = spec(next.video)
        videoLayer.blurredRenderSpec = spec(next.blur)
    }

    func placeBackdrop() {
        let covers = CallVideoTuning.isOptimized && (videoLayer.contentsGravity == .resizeAspectFill || layout?.coversBounds == true)
        let isHidden = videoLayer.isHidden || covers
        if videoLayer.blurredLayer.isHidden != isHidden { videoLayer.blurredLayer.isHidden = isHidden }
    }
}
