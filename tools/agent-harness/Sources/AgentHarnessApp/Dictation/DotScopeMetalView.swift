import AppKit
import os
import HarnessCore
import Metal
import QuartzCore

struct DotScopeDraw {
    var frame: DotFrame
    var layout: HUDLayout
    var dark: Bool
}

final class DotScopeRendererBox: @unchecked Sendable {
    let renderer: DotScopeRenderer?

    init(_ renderer: DotScopeRenderer?) {
        self.renderer = renderer
    }

    static func compile() -> DotScopeRendererBox {
        DotScopeRendererBox(MTLCreateSystemDefaultDevice().flatMap { try? DotScopeRenderer(device: $0) })
    }
}

final class DotScopeMetalView: NSView, CAMetalDisplayLinkDelegate {
    var step: ((_ now: Double, _ dt: Double) -> DotScopeDraw?)?
    var idle: (() -> Void)?
    private(set) var renderer: DotScopeRenderer?
    private var link: CAMetalDisplayLink?
    private var wantsFrames = false
    private var clock = DotScopeFrameClock()
    static let frameLatency: Float = 2
    private let inFlight = OSAllocatedUnfairLock(initialState: 0)
    private let counters = OSAllocatedUnfairLock(initialState: (drawn: 0, skipped: 0))

    var frameStats: (drawn: Int, skipped: Int, inFlight: Int) {
        let counts = counters.withLock { $0 }
        return (counts.drawn, counts.skipped, inFlight.withLock { $0 })
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
    }

    required init?(coder: NSCoder) {
        nil
    }

    private var metalLayer: CAMetalLayer? {
        layer as? CAMetalLayer
    }

    var running: Bool {
        link.map { !$0.isPaused } ?? false
    }

    override func makeBackingLayer() -> CALayer {
        let layer = CAMetalLayer()
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.isOpaque = false
        layer.framebufferOnly = true
        layer.maximumDrawableCount = 3
        return layer
    }

    override var isOpaque: Bool {
        false
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func install(_ renderer: DotScopeRenderer?) {
        self.renderer = renderer
        metalLayer?.device = renderer?.device
        updateDrawableSize()
        if wantsFrames {
            start()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            link?.invalidate()
            link = nil
        }
        updateDrawableSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateDrawableSize()
    }

    override func viewDidHide() {
        super.viewDidHide()
        pause()
    }

    func updateDrawableSize() {
        guard let metalLayer else { return }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
    }

    func start() {
        wantsFrames = true
        guard window != nil, renderer != nil, let link = link ?? makeLink() else { return }
        if link.isPaused {
            clock.reset()
            link.isPaused = false
        }
    }

    func pause() {
        wantsFrames = false
        link?.isPaused = true
    }

    private func makeLink() -> CAMetalDisplayLink? {
        guard let metalLayer else { return nil }
        let link = CAMetalDisplayLink(metalLayer: metalLayer)
        link.delegate = self
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.preferredFrameLatency = Self.frameLatency
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        self.link = link
        return link
    }

    nonisolated func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        MainActor.assumeIsolated {
            frame(update)
        }
    }

    private func frame(_ update: CAMetalDisplayLink.Update) {
        let target = update.targetPresentationTimestamp
        let dt = clock.tick(timestamp: CACurrentMediaTime(), targetTimestamp: target)
        guard let draw = step?(target, dt) else {
            clear(update.drawable)
            pause()
            idle?()
            return
        }
        guard onScreen else {
            counters.withLock { $0.skipped += 1 }
            return
        }
        render(draw, into: update.drawable)
    }

    private var onScreen: Bool {
        guard let window, window.isVisible, window.occlusionState.contains(.visible) else {
            return false
        }
        return true
    }

    private func present(_ drawable: CAMetalDrawable, _ commandBuffer: MTLCommandBuffer) {
        inFlight.withLock { $0 += 1 }
        drawable.addPresentedHandler { [weak self] _ in
            self?.inFlight.withLock { $0 = max(0, $0 - 1) }
        }
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private func render(_ draw: DotScopeDraw, into drawable: CAMetalDrawable) {
        guard let renderer, let metalLayer, let commandBuffer = renderer.queue.makeCommandBuffer() else {
            counters.withLock { $0.skipped += 1 }
            return
        }
        let size = metalLayer.drawableSize
        let uniforms = DotScopeUniforms(
            frame: draw.frame,
            layout: draw.layout,
            resolution: SIMD2<Float>(Float(size.width), Float(size.height)),
            backingScale: Float(metalLayer.contentsScale),
            dark: draw.dark
        )
        renderer.encode(uniforms, dots: draw.frame.dots, into: drawable.texture, commandBuffer: commandBuffer)
        present(drawable, commandBuffer)
        counters.withLock { $0.drawn += 1 }
    }

    private func clear(_ drawable: CAMetalDrawable) {
        guard let renderer, let commandBuffer = renderer.queue.makeCommandBuffer() else { return }
        renderer.encodeClear(into: drawable.texture, commandBuffer: commandBuffer)
        present(drawable, commandBuffer)
    }
}
