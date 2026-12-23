import PlatformMac
import LoomCore
import FoundationUtils
import LoomUI
import MetalEngine
import SwiftSignalKit

public final class MetalCallVideo: CallVideo, LoomHostedMotionLayer, LoomLayerProvider {
    private let root = SimpleLayer()
    private let videoLayer = PrivateCallVideoLayer()
    private var layout: CallVideoRenderLayout?
    private let subscription = CallVideoSubscription()
    private var playback = CallVideoPlayback()
    private var gravity: CallVideoViewport.Gravity = .aspectFit
    private var isShown = false
    var isCovered = false {
        didSet { if oldValue != isCovered { visibilityChanged() } }
    }

    public var nativeContent: LoomHostLayer { root }

    public var video: VideoSource? {
        didSet {
            if oldValue !== video {
                subscription.stop()
                playback = CallVideoPlayback()
                clearVideo()
                videoMetrics = nil
            }
            updateSubscription(redraw: false)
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
        root.contentsGravity = .resizeAspect
        videoLayer.blurredLayer.contentsGravity = .resizeAspectFill
        root.masksToBounds = true
        root.addSublayer(videoLayer.blurredLayer)
        root.addSublayer(videoLayer)
    }

    public func resize(to size: CGSize, curve: LoomCurve?) {
        let frame = CGRect(origin: .zero, size: size)
        for layer in [root, videoLayer.blurredLayer, videoLayer] { LoomCurve.place(layer, in: frame, curve: curve) }
        if let videoMetrics, videoLayer.video != nil, !videoLayer.isHidden {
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

    public func setGravity(_ gravity: CallVideoViewport.Gravity) {
        self.gravity = gravity
        videoLayer.contentsGravity = gravity == .aspectFill ? .resizeAspectFill : .resizeAspect
        root.contentsGravity = videoLayer.contentsGravity
        updateBlurVisibility()
    }

    private var isPlaying: Bool { !isPaused && !isCovered }
    private var wantsFrames: Bool { playback.wantsFrames(shown: isShown, playing: isPlaying, optimized: CallVideoTuning.isOptimized) }

    private func visibilityChanged() {
        updateSubscription(redraw: true)
    }

    private func updateSubscription(redraw: Bool) {
        if let video, wantsFrames {
            let needsInitial = subscription.start({ (update: @escaping (VideoSourceOutput?) -> Void) in
                let listener = video.addOnUpdated { [weak video] in update(video?.currentOutput) }
                return { listener.dispose() }
            }, receive: { [weak self] output in self?.apply(output) })
            if needsInitial, let output = video.currentOutput {
                apply(output)
                return
            }
        } else {
            subscription.stop()
        }
        if redraw { renderIfVisible() }
    }

    private func clearVideo() {
        root.contents = nil
        videoLayer.isHidden = true
        videoLayer.blurredLayer.isHidden = true
        layout = nil
        videoLayer.renderSpec = nil
        videoLayer.blurredRenderSpec = nil
        videoLayer.video = nil
    }

    private func apply(_ output: VideoSourceOutput?) {
        if let output {
            if case let .software(image) = output.textureLayout {
                guard let contents = image.cgImage else { return }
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
            playback.received = true
            videoMetrics = output.frame.metrics
        } else {
            clearVideo()
            videoMetrics = nil
        }
        guard videoLayer.video === output else { return }
        updateBlurVisibility()
        notifyFirstFrameIfReady()
        renderIfVisible()
        if !wantsFrames { subscription.stop() }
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
        guard playback.shouldRender(shown: isShown, playing: isPlaying, hasOutput: videoLayer.video != nil, optimized: CallVideoTuning.isOptimized) else { return }
        if !videoLayer.isHidden { videoLayer.setNeedsUpdate() }
    }

    private func updateBlurVisibility() {
        guard !videoLayer.isHidden else {
            videoLayer.blurredLayer.isHidden = true
            return
        }
        var isCovered = CallVideoTuning.isOptimized && gravity == .aspectFill
        let size = root.bounds.size
        if CallVideoTuning.isOptimized, !isCovered, let output = video?.currentOutput, size.width > 0, size.height > 0 {
            let resolution = output.frame.metrics.displayResolution
            if let layout, layout.matches(resolution: resolution, bounds: size, scale: System.backingScale) {
                isCovered = layout.coversBounds
            } else {
                isCovered = CallVideoRenderLayout.covers(size, fitted: resolution.aspectFitted(size))
            }
        }
        if videoLayer.blurredLayer.isHidden != isCovered { videoLayer.blurredLayer.isHidden = isCovered }
    }
}
