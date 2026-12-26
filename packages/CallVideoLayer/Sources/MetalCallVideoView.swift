import CallParts
import CallVideoCore
import Foundation
import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit

public final class MetalCallVideo: CallVideo, LoomHostedMotionLayer, LoomLayerProvider {
    let layers = CallVideoLayers()
    private let subscription = CallVideoSubscription()
    private var playback = CallVideoPlayback()
    private var isShown = false
    var isCovered = false {
        didSet { if oldValue != isCovered { updateSubscription(redraw: true) } }
    }

    public var nativeContent: LoomHostLayer { layers.root }

    public var video: VideoSource? {
        didSet {
            if oldValue !== video {
                subscription.stop()
                playback = CallVideoPlayback()
                layers.clear()
                videoMetrics = nil
            }
            updateSubscription(redraw: false)
        }
    }

    public override var isPaused: Bool {
        didSet { if oldValue != isPaused { updateSubscription(redraw: true) } }
    }

    public func resize(to size: CGSize, curve: LoomCurve?) {
        layers.resize(to: size, curve: curve)
        renderIfVisible()
        layers.placeBackdrop()
    }

    public func setShown(_ shown: Bool) {
        isShown = shown
        updateSubscription(redraw: true)
    }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        isCovered = element.style.value > 0
    }

    public func setGravity(fills: Bool) {
        layers.setGravity(fills: fills)
        layers.placeBackdrop()
    }

    private var isPlaying: Bool { !isPaused && !isCovered }
    private var wantsFrames: Bool { playback.wantsFrames(shown: isShown, playing: isPlaying, optimized: CallVideoTuning.isOptimized) }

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

    private func apply(_ output: VideoSourceOutput?) {
        if let output {
            guard layers.show(output) else { return }
            playback.received = true
        } else {
            layers.clear()
        }
        videoMetrics = output?.frame.metrics
        guard layers.output === output else { return }
        layers.placeBackdrop()
        renderIfVisible()
        if !wantsFrames { subscription.stop() }
    }

    private func renderIfVisible() {
        guard playback.shouldRender(shown: isShown, playing: isPlaying, hasOutput: layers.output != nil, optimized: CallVideoTuning.isOptimized) else { return }
        layers.render()
    }
}
