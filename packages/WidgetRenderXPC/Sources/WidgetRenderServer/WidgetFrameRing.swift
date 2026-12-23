import BoundedMemory
import Foundation
import IOSurface
import PlatformServices
import WidgetRenderCore
import WidgetRenderNative
import WidgetRenderXPC

final class WidgetFrameRing {
    struct Slot {
        let allocation: WidgetSurfaceAllocation
        var surface: IOSurface { allocation.surface }
        let target: PlatformLayerTarget
    }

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
    private var renderer: PlatformLayerRenderer?
    private lazy var placeholder = targets.makePlaceholder()
    private(set) var slots: [Slot] = []
    private(set) var pixelWidth = 0
    private(set) var pixelHeight = 0
    private var frames = WidgetFrameSlots()
    var skipped: Int { frames.skipped }
    var rendered: Int { frames.rendered }
    var pending: Bool { frames.pending }
    static var beginFrameCalls = 0
    static var renderEvaluations = 0

    init?() {
        guard let targets = Platform.current.compositor.layerTargets else { return nil }
        self.targets = targets
    }

    var colorMatrix: WidgetColorMatrix?

    var nextFrameTime: CFTimeInterval {
        return renderer?.nextFrameTime ?? .infinity
    }

    private static let colorSpace: CFPropertyList? = CGColorSpace(name: CGColorSpace.sRGB)?.copyPropertyList()

    private func makeSlot(width: Int, height: Int) -> Slot? {
        guard WidgetSurfaceLayout.acceptable(width: width, height: height), let surface = IOSurface(properties: [
            .width: width,
            .height: height,
            .bytesPerElement: 4,
            .pixelFormat: WidgetSurfaceLayout.bgraPixelFormat,
        ]), let allocation = WidgetSurfaceAllocation(surface) else {
            return nil
        }
        if let space = WidgetFrameRing.colorSpace {
            IOSurfaceSetValue(surface as IOSurfaceRef, kIOSurfaceColorSpace, space)
        }
        guard let target = targets.makeTarget(surface: surface) else { return nil }
        return Slot(allocation: allocation, target: target)
    }

    var isEmpty: Bool {
        return slots.isEmpty
    }

    func resize(pixelWidth: Int, pixelHeight: Int) -> [(Int, IOSurface)] {
        guard pixelWidth > 0, pixelHeight > 0 else { return [] }
        let width = pixelWidth
        let height = pixelHeight
        guard width != self.pixelWidth || height != self.pixelHeight || slots.isEmpty else {
            return []
        }
        guard WidgetSurfaceLayout.acceptable(width: width, height: height) else {
            return []
        }
        var made: [Slot] = []
        for _ in 0 ..< WidgetRenderXPCInterface.initialSlots {
            guard let slot = makeSlot(width: width, height: height) else {
                return []
            }
            made.append(slot)
        }
        slots = made
        self.pixelWidth = width
        self.pixelHeight = height
        frames.reset(count: made.count)
        if let renderer = renderer, let first = made.first {
            renderer.target(first.target)
        }
        return made.enumerated().map { ($0.offset, $0.element.surface) }
    }

    func grow() -> (Int, IOSurface)? {
        guard frames.canGrow, let slot = makeSlot(width: pixelWidth, height: pixelHeight), let index = frames.grow() else {
            return nil
        }
        slots.append(slot)
        return (index, slot.surface)
    }

    func trimToShown() -> (Int, IOSurface)? {
        guard let shown = frames.trimToShown() else {
            return nil
        }
        let kept = slots[shown]
        slots = [kept]
        if let placeholder = placeholder {
            renderer?.target(placeholder)
        }
        return (0, kept.surface)
    }

    func release() {
        if let placeholder = placeholder {
            renderer?.target(placeholder)
        } else {
            renderer = nil
        }
        slots.removeAll()
        pixelWidth = 0
        pixelHeight = 0
        frames.reset(count: 0)
    }

    func invalidate() { frames.invalidate() }

    func shownFrame(_ frame: Int) {
        frames.acknowledge(frame)
    }

    private func freeSlot() -> Int? {
        return frames.free { IOSurfaceIsInUse(slots[$0].surface) }
    }

    private func clear(_ slot: Slot) -> Bool {
        if slot.target.clear() { return true }
        let surface = slot.surface
        guard surface.lock(options: [], seed: nil) == KERN_SUCCESS else { return false }
        SurfaceBytes.zero(surface)
        surface.unlock(options: [], seed: nil)
        return true
    }

    func render(root: AnyObject, beforeRender: () -> (() -> Void) = { {} }, completion: @escaping (Rendered) -> Void) -> Outcome {
        guard !slots.isEmpty else {
            return .idle
        }
        let free = freeSlot()
        let renderer: PlatformLayerRenderer
        if let existing = self.renderer {
            renderer = existing
        } else {
            guard let free = free else {
                return .blocked
            }
            renderer = (placeholder ?? slots[free].target).makeRenderer(root: root)
            self.renderer = renderer
        }
        let bounds = CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight)
        if renderer.place(root, in: bounds) { frames.invalidate() }
        if let free { renderer.target(slots[free].target) }
        WidgetFrameRing.beginFrameCalls += 1
        let slot: Int
        switch frames.decide(changed: renderer.begin(), available: free) {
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
        guard clear(slots[slot]) else {
            renderer.end(drawing: nil)
            return .blocked
        }
        renderer.end(drawing: bounds)

        let rendered = Rendered(number: frames.send(slot), slot: slot)
        let matrix = colorMatrix
        let surface = slots[slot].surface
        let queued = slots[slot].target.enqueueCompletion(readback: matrix != nil) {
            matrix?.apply(to: surface)
            DispatchQueue.main.async { completion(rendered) }
        }
        if !queued {
            surface.lock(options: .readOnly, seed: nil)
            surface.unlock(options: .readOnly, seed: nil)
            matrix?.apply(to: surface)
            completion(rendered)
        }
        return .rendered
    }
}

extension WidgetColorMatrix {
    func apply(to surface: IOSurface) {
        guard WidgetSurfaceAllocation.acceptable(surface), surface.lock(options: [], seed: nil) == KERN_SUCCESS else { return }
        defer { surface.unlock(options: [], seed: nil) }
        _ = WRSurfaceApplyColorMatrix(surface as IOSurfaceRef, coefficients, coefficients.count, Self.divisor)
    }
}
