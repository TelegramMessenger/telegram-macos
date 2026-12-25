#if !canImport(Darwin)
import CallVideoCore
import Foundation
import FoundationUtils
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit

public final class MetalCallVideo: CallVideo, LoomHostedMotionLayer, LoomLayerProvider {
    private let root = SimpleLayer()
    let backdrop = SimpleLayer()
    let content = SimpleLayer()
    private let subscription = CallVideoSubscription()
    private var playback = CallVideoPlayback()
    private var shownMetrics: VideoMetrics?
    private var isShown = false
    var isCovered = false {
        didSet { if oldValue != isCovered { updateSubscription() } }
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
            updateSubscription()
        }
    }

    public override var isPaused: Bool {
        didSet { if oldValue != isPaused { updateSubscription() } }
    }

    public override init() {
        super.init()
        backdrop.opacity = CallVideoBackdrop.opacity
        backdrop.contentsGravity = .resize
        content.contentsGravity = .resizeAspect
        root.masksToBounds = true
        root.addSublayer(backdrop)
        root.addSublayer(content)
        clearVideo()
    }

    public func resize(to size: CGSize, curve: LoomCurve?) {
        for layer in [root, content] { layer.frame = CGRect(origin: .zero, size: size) }
        placeBackdrop()
    }

    public func setShown(_ shown: Bool) {
        isShown = shown
        updateSubscription()
    }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        isCovered = element.style.value > 0
    }

    public func setGravity(fills: Bool) {
        content.contentsGravity = fills ? .resizeAspectFill : .resizeAspect
        placeBackdrop()
    }

    private var isPlaying: Bool { !isPaused && !isCovered }
    private var wantsFrames: Bool { playback.wantsFrames(shown: isShown, playing: isPlaying, optimized: CallVideoTuning.isOptimized) }

    private func updateSubscription() {
        guard let video, wantsFrames else { return subscription.stop() }
        let needsInitial = subscription.start({ (update: @escaping (VideoSourceOutput?) -> Void) in
            let listener = video.addOnUpdated { [weak video] in update(video?.currentOutput) }
            return { listener.dispose() }
        }, receive: { [weak self] output in self?.apply(output) })
        if needsInitial, let output = video.currentOutput { apply(output) }
    }

    private func clearVideo() {
        shownMetrics = nil
        content.contents = nil
        backdrop.contents = nil
        backdrop.isHidden = true
    }

    private func apply(_ output: VideoSourceOutput?) {
        guard let output else {
            clearVideo()
            videoMetrics = nil
            return
        }
        guard let buffer = output.dataBuffer as? VideoSourceOutput.PictureBuffer else { return }
        content.contents = buffer.picture
        backdrop.contents = buffer.backdrop
        playback.received = true
        shownMetrics = output.frame.metrics
        videoMetrics = shownMetrics
        placeBackdrop()
        if !wantsFrames { subscription.stop() }
    }

    private func placeBackdrop() {
        let size = root.bounds.size
        guard let resolution = shownMetrics?.displayResolution, resolution.width > 0, resolution.height > 0, size.width > 0, size.height > 0 else {
            backdrop.isHidden = true
            return
        }
        let fill = max(size.width / resolution.width, size.height / resolution.height)
        let filled = CGSize(width: resolution.width * fill, height: resolution.height * fill)
        backdrop.frame = CGRect(x: (size.width - filled.width) / 2, y: (size.height - filled.height) / 2, width: filled.width, height: filled.height)
        let covers = content.contentsGravity == .resizeAspectFill || CallVideoRenderLayout.covers(size, fitted: resolution.aspectFitted(size))
        backdrop.isHidden = CallVideoTuning.isOptimized && covers
    }
}

private let callVideoDocument: Document = {
    guard let document = try? LoomScreenSource.bundled(id: "call.video", bundle: .module).bundledDocument() else {
        preconditionFailure("Missing call video document")
    }
    return document
}()

public func MetalVideoMakeView(_ video: LoomHostedLayer) -> LoomView {
    let view = LoomView(document: callVideoDocument, frame: CGRect(x: 0, y: 0, width: 300, height: 300), layers: { _ in video }, trust: .app, rendersInitially: false)
    view.passesThroughNonInteractive = true
    return view
}

public func MetalVideoMakeVideo(videoSource: VideoSource) -> MetalCallVideo {
    let video = MetalCallVideo()
    video.video = videoSource
    return video
}
#endif
