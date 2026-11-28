import AppKit
import CoreVideo
import IOSurface
import Metal
import QuartzCore
import WidgetRenderXPC

final class WidgetFrameRing {
    struct Slot {
        let allocation: WidgetSurfaceAllocation
        var surface: IOSurface { allocation.surface }
        let texture: MTLTexture
        var frame: Int
    }

    enum Outcome {
        case idle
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
    private var number = 0
    private var shown: Int?
    private var sent: Set<Int> = []
    private var needsFull = true
    private(set) var skipped = 0
    private(set) var rendered = 0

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

    var colorMatrix: [Double]?

    var nextFrameTime: CFTimeInterval {
        return renderer?.nextFrameTime() ?? .infinity
    }

    private static let colorSpace: CFPropertyList? = CGColorSpace(name: CGColorSpace.sRGB)?.copyPropertyList()

    private func makeSlot(width: Int, height: Int) -> Slot? {
        guard WidgetSurfaceLayout.acceptable(width: width, height: height), let surface = IOSurface(properties: [
            .width: width,
            .height: height,
            .bytesPerElement: 4,
            .pixelFormat: kCVPixelFormatType_32BGRA,
        ]), let allocation = WidgetSurfaceAllocation(surface) else {
            return nil
        }
        if let space = WidgetFrameRing.colorSpace {
            IOSurfaceSetValue(unsafeBitCast(surface, to: IOSurfaceRef.self), kIOSurfaceColorSpace, space)
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .managed
        guard let texture = device.makeTexture(descriptor: descriptor, iosurface: unsafeBitCast(surface, to: IOSurfaceRef.self), plane: 0) else {
            return nil
        }
        return Slot(allocation: allocation, texture: texture, frame: -1)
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
        shown = nil
        sent.removeAll()
        needsFull = true
        if let renderer = renderer, let first = made.first {
            renderer.setDestination(first.texture)
        }
        return made.enumerated().map { ($0.offset, $0.element.surface) }
    }

    func grow() -> (Int, IOSurface)? {
        guard !slots.isEmpty, slots.count < WidgetRenderXPCInterface.slots, let slot = makeSlot(width: pixelWidth, height: pixelHeight) else {
            return nil
        }
        slots.append(slot)
        return (slots.count - 1, slot.surface)
    }

    func trimToShown() -> (Int, IOSurface)? {
        guard let shown = shown, slots.count > 1, sent.isEmpty else {
            return nil
        }
        let kept = slots[shown]
        slots = [kept]
        self.shown = 0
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
        shown = nil
        sent.removeAll()
        needsFull = true
    }

    func invalidate() {
        needsFull = true
    }

    func shownFrame(_ frame: Int) {
        guard let index = slots.firstIndex(where: { $0.frame == frame }) else {
            return
        }
        shown = index
        sent = sent.filter { slots[$0].frame > frame }
    }

    private func freeSlot() -> Int? {
        return slots.indices.first { index in
            index != shown && !sent.contains(index) && !IOSurfaceIsInUse(slots[index].surface)
        }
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
        memset(surface.baseAddress, 0, surface.allocationSize)
        surface.unlock(options: [], seed: nil)
    }

    var pending: Bool {
        return needsFull
    }

    func needsRender(root: CALayer) -> Bool {
        guard !slots.isEmpty else {
            return false
        }
        guard !needsFull, let renderer = renderer, renderer.layer === root, renderer.bounds == CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight) else {
            return true
        }
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        let changed = !renderer.updateBounds().isEmpty
        renderer.endFrame()
        if changed {
            needsFull = true
        }
        return changed
    }

    func render(root: CALayer, completion: @escaping (Rendered) -> Void) -> Outcome {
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
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        let changed = !renderer.updateBounds().isEmpty || needsFull
        guard changed, let slot = free else {
            renderer.endFrame()
            if changed {
                needsFull = true
                skipped += 1
                return .blocked
            }
            return .idle
        }
        clear(slots[slot])
        renderer.addUpdate(bounds)
        renderer.render()
        renderer.endFrame()

        needsFull = false
        rendered += 1
        number += 1
        slots[slot].frame = number
        sent.insert(slot)
        let rendered = Rendered(number: number, slot: slot)
        let matrix = colorMatrix
        let surface = slots[slot].surface
        if #available(macOS 10.14, *), let fence = queue.makeCommandBuffer() {
            fence.addCompletedHandler { _ in
                if let matrix {
                    WidgetColorMatrix.apply(matrix, to: surface)
                }
                DispatchQueue.main.async {
                    completion(rendered)
                }
            }
            fence.commit()
        } else {
            surface.lock(options: .readOnly, seed: nil)
            surface.unlock(options: .readOnly, seed: nil)
            if let matrix {
                WidgetColorMatrix.apply(matrix, to: surface)
            }
            completion(rendered)
        }
        return .rendered
    }
}
