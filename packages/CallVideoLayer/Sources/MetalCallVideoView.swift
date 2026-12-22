import QuartzCore
import LoomCore
import FoundationUtils
import LoomUI
import MetalEngine
import SwiftSignalKit

open class CallVideo {
    public struct VideoMetrics: Equatable {
        public var resolution: CGSize
        public var rotationAngle: Float
        public var followsDeviceOrientation: Bool
        public var sourceId: Int

        public init(resolution: CGSize, rotationAngle: Float, followsDeviceOrientation: Bool, sourceId: Int) {
            self.resolution = resolution
            self.rotationAngle = rotationAngle
            self.followsDeviceOrientation = followsDeviceOrientation
            self.sourceId = sourceId
        }

        public var displayResolution: CGSize {
            if self.rotationAngle == Float.pi * 0.5 || self.rotationAngle == Float.pi * 3.0 / 2.0 {
                return CGSize(width: self.resolution.height, height: self.resolution.width)
            }
            return self.resolution
        }
    }

    public var videoMetricsDidUpdate: ((VideoMetrics?) -> Void)?
    public var firstFrameRendered: (() -> Void)?
    open var isPaused = false

    public internal(set) var videoMetrics: VideoMetrics? {
        didSet { if oldValue != videoMetrics { videoMetricsDidUpdate?(videoMetrics) } }
    }

    public init() {}
}

extension CallVideoFrame {
    var metrics: CallVideo.VideoMetrics {
        CallVideo.VideoMetrics(resolution: resolution, rotationAngle: rotationAngle, followsDeviceOrientation: followsDeviceOrientation, sourceId: sourceId)
    }
}

public final class MetalCallVideo: CallVideo, LoomHostedMotionLayer {
    private let root = SimpleLayer()
    private let videoLayer = PrivateCallVideoLayer()
    private var layout: CallVideoRenderLayout?
    private var listener: Disposable?
    private var hasReceivedFrame = false
    private var hasRenderedFrame = false
    private var isShown = false
    var isCovered = false {
        didSet { if oldValue != isCovered { visibilityChanged() } }
    }

    public var layer: CALayer { root }

    public var video: VideoSource? {
        didSet {
            if oldValue !== video {
                listener?.dispose()
                listener = nil
                hasReceivedFrame = false
                hasRenderedFrame = false
            }
            if video == nil { clearVideo() }
            updateSubscription()
        }
    }

    public override var isPaused: Bool {
        didSet { if oldValue != isPaused { visibilityChanged() } }
    }

    public override init() {
        super.init()
        videoLayer.blurredLayer.opacity = 0.2
        videoLayer.isDoubleSided = false
        videoLayer.contentsGravity = .resizeAspect
        videoLayer.blurredLayer.contentsGravity = .resizeAspectFill
        root.masksToBounds = true
        root.addSublayer(videoLayer.blurredLayer)
        root.addSublayer(videoLayer)
    }

    deinit { listener?.dispose() }

    public func resize(to size: CGSize, curve: LoomCurve?) {
        let frame = CGRect(origin: .zero, size: size)
        for layer in [root, videoLayer.blurredLayer, videoLayer] { LoomCurve.place(layer, in: frame, curve: curve) }
        if let videoMetrics, videoLayer.video != nil {
            updateRenderSpecs(resolution: videoMetrics.displayResolution)
            renderIfVisible()
        }
        updateBlurVisibility()
    }

    public func setShown(_ shown: Bool) {
        isShown = shown
        visibilityChanged()
    }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        isCovered = element.style.value > 0
    }

    public func setGravity(_ gravity: CALayerContentsGravity) {
        videoLayer.contentsGravity = gravity
        updateBlurVisibility()
    }

    private var isPlaying: Bool { !isPaused && !isCovered }
    private var awaitsFirstFrame: Bool { !hasReceivedFrame }
    private var wantsFrames: Bool { !CallVideoTuning.isOptimized || awaitsFirstFrame || (isShown && isPlaying) }

    private func visibilityChanged() {
        updateSubscription()
        renderIfVisible()
    }

    private func updateSubscription() {
        guard let video, wantsFrames else {
            listener?.dispose()
            listener = nil
            return
        }
        guard listener == nil else { return }
        listener = video.addOnUpdated { [weak self] in self?.applyCurrentOutput() }
        if video.currentOutput != nil { applyCurrentOutput() }
    }

    private func clearVideo() {
        layout = nil
        videoLayer.renderSpec = nil
        videoLayer.blurredRenderSpec = nil
        videoLayer.video = nil
    }

    private func applyCurrentOutput() {
        if let output = video?.currentOutput {
            updateRenderSpecs(resolution: output.frame.metrics.displayResolution)
            videoLayer.video = output
            videoMetrics = output.frame.metrics
            hasReceivedFrame = true
        } else {
            clearVideo()
            videoMetrics = nil
        }
        updateBlurVisibility()
        firstFrameRendered?()
        firstFrameRendered = nil
        renderIfVisible()
        if !wantsFrames {
            listener?.dispose()
            listener = nil
        }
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

    private func renderIfVisible() {
        guard !CallVideoTuning.isOptimized || (isShown && (isPlaying || (!hasRenderedFrame && videoLayer.video != nil))) else { return }
        if videoLayer.video != nil { hasRenderedFrame = true }
        videoLayer.setNeedsUpdate()
    }

    private func updateBlurVisibility() {
        var isCovered = CallVideoTuning.isOptimized && videoLayer.contentsGravity == .resizeAspectFill
        let size = root.bounds.size
        if CallVideoTuning.isOptimized, !isCovered, let output = video?.currentOutput, size.width > 0, size.height > 0 {
            let resolution = output.frame.metrics.displayResolution
            if let layout, layout.matches(resolution: resolution, bounds: size, scale: System.backingScale) {
                isCovered = layout.coversBounds
            } else {
                let fitted = resolution.aspectFitted(size)
                isCovered = size.width - fitted.width < 1 && size.height - fitted.height < 1
            }
        }
        if videoLayer.blurredLayer.isHidden != isCovered { videoLayer.blurredLayer.isHidden = isCovered }
    }
}
