import BoundedMemory
import IOSurface
import Metal
import QuartzCore
import WidgetRenderCore
import WidgetRenderNative
import WidgetRenderXPC

final class WidgetFrameRing {
    struct Slot {
        let allocation: WidgetSurfaceAllocation
        var surface: IOSurface { allocation.surface }
        let texture: MTLTexture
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

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private var renderer: CARenderer?
    private(set) var slots: [Slot] = []
    private(set) var pixelWidth = 0
    private(set) var pixelHeight = 0
    private var frames = WidgetFrameSlots()
    private var needsFull = true
    private(set) var skipped = 0
    private(set) var rendered = 0
    static var beginFrameCalls = 0
    static var renderEvaluations = 0

    private static let shared: (device: MTLDevice, queue: MTLCommandQueue)? = {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            return nil
        }
        return (device, queue)
    }()

    init?() {
        guard let shared = WidgetFrameRing.shared else {
            return nil
        }
        self.device = shared.device
        self.queue = shared.queue
    }

    var colorMatrix: WidgetColorMatrix?

    var nextFrameTime: CFTimeInterval {
        return renderer?.nextFrameTime() ?? .infinity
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
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .managed
        guard let texture = device.makeTexture(descriptor: descriptor, iosurface: surface as IOSurfaceRef, plane: 0) else {
            return nil
        }
        return Slot(allocation: allocation, texture: texture)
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
        needsFull = true
        if let renderer = renderer, let first = made.first {
            renderer.setDestination(first.texture)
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
            renderer?.setDestination(placeholder)
        }
        return (0, kept.surface)
    }

    func release() {
        if let placeholder = placeholder {
            renderer?.setDestination(placeholder)
        } else {
            renderer = nil
        }
        slots.removeAll()
        pixelWidth = 0
        pixelHeight = 0
        frames.reset(count: 0)
        needsFull = true
    }

    func invalidate() {
        needsFull = true
    }

    func shownFrame(_ frame: Int) {
        frames.acknowledge(frame)
    }

    private func freeSlot() -> Int? {
        return frames.free { IOSurfaceIsInUse(slots[$0].surface) }
    }

    private lazy var placeholder: MTLTexture? = {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        descriptor.usage = [.renderTarget]
        descriptor.storageMode = .private
        return device.makeTexture(descriptor: descriptor)
    }()

    private func makeRenderer(_ texture: MTLTexture, root: CALayer) -> CARenderer {
        var options: [AnyHashable: Any] = [kCARendererColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any]
        if #available(macOS 10.14, *) {
            options[kCARendererMetalCommandQueue] = queue
        }
        let renderer = CARenderer(mtlTexture: texture, options: options)
        renderer.layer = root
        return renderer
    }

    private func clear(_ slot: Slot) {
        if #available(macOS 10.14, *) {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = slot.texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            if let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) {
                encoder.endEncoding()
                buffer.commit()
                return
            }
        }
        let surface = slot.surface
        surface.lock(options: [], seed: nil)
        SurfaceBytes.zero(surface)
        surface.unlock(options: [], seed: nil)
    }

    var pending: Bool {
        return needsFull
    }

    func render(root: AnyObject?, beforeRender: () -> (() -> Void) = { {} }, completion: @escaping (Rendered) -> Void) -> Outcome {
        guard let root = root as? CALayer else {
            return .idle
        }
        guard !slots.isEmpty else {
            return .idle
        }
        let free = freeSlot()
        let renderer: CARenderer
        if let existing = self.renderer {
            renderer = existing
        } else {
            guard let free = free else {
                return .blocked
            }
            renderer = makeRenderer(placeholder ?? slots[free].texture, root: root)
            self.renderer = renderer
        }
        if renderer.layer !== root {
            renderer.layer = root
            needsFull = true
        }
        let bounds = CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight)
        if renderer.bounds != bounds {
            renderer.bounds = bounds
            needsFull = true
        }
        if let free = free {
            renderer.setDestination(slots[free].texture)
        }
        WidgetFrameRing.beginFrameCalls += 1
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        let changed = !renderer.updateBounds().isEmpty || needsFull
        guard changed else {
            renderer.endFrame()
            return .unchanged
        }
        guard let slot = free else {
            renderer.endFrame()
            needsFull = true
            skipped += 1
            return .blocked
        }
        let finish = beforeRender()
        defer { finish() }
        clear(slots[slot])
        renderer.addUpdate(bounds)
        renderer.render()
        renderer.endFrame()

        needsFull = false
        rendered += 1
        let rendered = Rendered(number: frames.send(slot), slot: slot)
        let matrix = colorMatrix
        let texture = slots[slot].texture
        let surface = slots[slot].surface
        if #available(macOS 10.14, *), let fence = queue.makeCommandBuffer() {
            if matrix != nil, texture.storageMode == .managed, let blit = fence.makeBlitCommandEncoder() {
                blit.synchronize(resource: texture)
                blit.endEncoding()
            }
            fence.addCompletedHandler { _ in
                matrix?.apply(to: surface)
                DispatchQueue.main.async {
                    completion(rendered)
                }
            }
            fence.commit()
        } else {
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
