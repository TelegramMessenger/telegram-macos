import Foundation
import FoundationUtils
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit

protocol CallVideoSurface: AnyObject {
    var content: LoomHostLayer { get }
    var size: CGSize { get }
    var output: VideoSourceOutput? { get set }
    var fills: Bool { get set }
    var isVideoHidden: Bool { get set }
    var isBackdropHidden: Bool { get set }
    func resize(to size: CGSize, curve: LoomCurve?)
    func setPicture(_ picture: PlatformImage?) -> Bool
    func setRenderSizes(_ sizes: CallVideoRenderSizes?)
    func render()
}

public final class MetalCallVideo: CallVideo, LoomHostedMotionLayer, LoomLayerProvider {
    private let surface: CallVideoSurface
    private var layout: CallVideoRenderLayout?
    private let subscription = CallVideoSubscription()
    private var playback = CallVideoPlayback()
    private var isShown = false
    var isCovered = false {
        didSet { if oldValue != isCovered { visibilityChanged() } }
    }

    public var nativeContent: LoomHostLayer { surface.content }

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

    public convenience override init() { self.init(surface: MetalCallVideoSurface()) }

    init(surface: CallVideoSurface) {
        self.surface = surface
        super.init()
    }

    public func resize(to size: CGSize, curve: LoomCurve?) {
        surface.resize(to: size, curve: curve)
        if let videoMetrics, surface.output != nil, !surface.isVideoHidden {
            updateRenderSpecs(resolution: videoMetrics.displayResolution)
            renderIfVisible()
        }
        updateBlurVisibility()
    }

    public func setShown(_ shown: Bool) {
        isShown = shown
        visibilityChanged()
    }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        isCovered = element.style.value > 0
    }

    public func setFills(_ fills: Bool) {
        surface.fills = fills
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
        _ = surface.setPicture(nil)
        surface.isVideoHidden = true
        surface.isBackdropHidden = true
        layout = nil
        surface.setRenderSizes(nil)
        surface.output = nil
    }

    private func apply(_ output: VideoSourceOutput?) {
        if let output {
            if case let .software(image) = output.textureLayout {
                guard surface.setPicture(image) else { return }
                surface.isVideoHidden = true
            } else {
                if surface.isVideoHidden {
                    _ = surface.setPicture(nil)
                    surface.isVideoHidden = false
                }
                updateRenderSpecs(resolution: output.frame.metrics.displayResolution)
            }
            surface.output = output
            playback.received = true
            videoMetrics = output.frame.metrics
        } else {
            clearVideo()
            videoMetrics = nil
        }
        guard surface.output === output else { return }
        updateBlurVisibility()
        notifyFirstFrameIfReady()
        renderIfVisible()
        if !wantsFrames { subscription.stop() }
    }

    private func updateRenderSpecs(resolution: CGSize) {
        let bounds = surface.size
        let scale = System.backingScale
        if layout?.matches(resolution: resolution, bounds: bounds, scale: scale) == true { return }
        let next = CallVideoRenderLayout(resolution: resolution, bounds: bounds, scale: scale, fit: resolution.aspectFitted)
        layout = next
        surface.setRenderSizes(next.sizes)
    }

    private func renderIfVisible() {
        guard playback.shouldRender(shown: isShown, playing: isPlaying, hasOutput: surface.output != nil, optimized: CallVideoTuning.isOptimized) else { return }
        if !surface.isVideoHidden { surface.render() }
    }

    private func updateBlurVisibility() {
        guard !surface.isVideoHidden else {
            surface.isBackdropHidden = true
            return
        }
        var isCovered = CallVideoTuning.isOptimized && surface.fills
        let size = surface.size
        if CallVideoTuning.isOptimized, !isCovered, let output = video?.currentOutput, size.width > 0, size.height > 0 {
            let resolution = output.frame.metrics.displayResolution
            if let layout, layout.matches(resolution: resolution, bounds: size, scale: System.backingScale) {
                isCovered = layout.coversBounds
            } else {
                isCovered = CallVideoRenderLayout.covers(size, fitted: resolution.aspectFitted(size))
            }
        }
        if surface.isBackdropHidden != isCovered { surface.isBackdropHidden = isCovered }
    }
}
