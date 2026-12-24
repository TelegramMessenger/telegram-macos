import Foundation
import PlatformServices
@_spi(WidgetRenderServer) import WidgetRenderCore
@_spi(WidgetRenderServer) import WidgetRenderXPC

final class WidgetFrameRing {
    enum Outcome {
        case idle
        case unchanged
        case rendered
        case blocked
    }

    struct Rendered {
        let number: Int
        let slot: Int
    }

    private let targets: PlatformLayerTargets
    private let buffers: WidgetFrameBuffers<WidgetSurfaceAllocation>
    private var renderer: PlatformLayerRenderer?
    private lazy var placeholder = targets.makePlaceholder()

    var count: Int { buffers.count }
    var isEmpty: Bool { count == 0 }
    var skipped: Int { buffers.skipped }
    var rendered: Int { buffers.rendered }
    var pending: Bool { buffers.pending }
    static var beginFrameCalls = 0
    static var renderEvaluations = 0

    init?(targets: PlatformLayerTargets? = Platform.current.compositor.layerTargets) {
        guard let targets else { return nil }
        self.targets = targets
        buffers = WidgetFrameBuffers(targets: targets, makeSurface: WidgetSurfaceAllocation.makeFrame)
    }

    var colorMatrix: WidgetColorMatrix?

    var nextFrameTime: CFTimeInterval {
        return renderer?.nextFrameTime ?? .infinity
    }

    func resize(pixelWidth: Int, pixelHeight: Int) -> [(Int, WidgetSurfaceAllocation)] {
        let made = buffers.resize(pixelWidth: pixelWidth, pixelHeight: pixelHeight)
        if !made.isEmpty { renderer?.target(buffers.target(0)) }
        return made
    }

    func grow() -> (Int, WidgetSurfaceAllocation)? { buffers.grow() }

    func trimToShown() -> (Int, WidgetSurfaceAllocation)? {
        guard let kept = buffers.trimToShown() else { return nil }
        detachRenderer()
        return kept
    }

    func release() {
        detachRenderer()
        buffers.release()
    }

    private func detachRenderer() {
        if let placeholder {
            renderer?.target(placeholder)
        } else {
            renderer = nil
        }
    }

    func invalidate() { buffers.invalidate() }
    func shownFrame(_ frame: Int) { buffers.shownFrame(frame) }

    func render(root: AnyObject, beforeRender: () -> (() -> Void) = { {} }, completion: @escaping (Rendered) -> Void) -> Outcome {
        guard !isEmpty else {
            return .idle
        }
        let free = buffers.free { $0.frameInUse }
        let renderer: PlatformLayerRenderer
        if let existing = self.renderer {
            renderer = existing
        } else {
            guard let free = free else {
                return .blocked
            }
            renderer = (placeholder ?? buffers.target(free)).makeRenderer(root: root)
            self.renderer = renderer
        }
        let bounds = CGRect(x: 0, y: 0, width: buffers.pixelWidth, height: buffers.pixelHeight)
        if renderer.place(root, in: bounds) { buffers.invalidate() }
        if let free { renderer.target(buffers.target(free)) }
        WidgetFrameRing.beginFrameCalls += 1
        let slot: Int
        switch buffers.decide(changed: renderer.begin(), available: free) {
        case .unchanged:
            renderer.end(drawing: nil)
            return .unchanged
        case .blocked:
            renderer.end(drawing: nil)
            return .blocked
        case let .draw(index):
            slot = index
        }
        let finish = beforeRender()
        defer { finish() }
        guard buffers.clear(slot, fallback: { $0.clearFrame() }) else {
            renderer.end(drawing: nil)
            return .blocked
        }
        renderer.end(drawing: bounds)

        let matrix = colorMatrix
        let submitted = buffers.submit(slot, readback: matrix != nil, synchronize: { $0.synchronizeFrame() }, process: {
            matrix?.apply(to: $0)
        }, completion: { number in
            completion(Rendered(number: number, slot: slot))
        })
        return submitted ? .rendered : .blocked
    }
}
