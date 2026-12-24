import Foundation
import PlatformServices
import WidgetRenderContract

@_spi(WidgetRenderServer)
public final class WidgetFrameBuffers<Allocation> {
    private final class Buffer {
        let allocation: Allocation
        var inFlightFrame: Int?

        init(_ allocation: Allocation) { self.allocation = allocation }
    }

    private struct Slot {
        let buffer: Buffer
        let target: PlatformLayerTarget
        var allocation: Allocation { buffer.allocation }
    }

    private let makeSlot: (Int, Int) -> Slot?
    private var slots: [Slot] = []
    private var frames = WidgetFrameSlots()
    public var count: Int { slots.count }
    public var skipped: Int { frames.skipped }
    public var rendered: Int { frames.rendered }
    public var pending: Bool { frames.pending }
    public private(set) var pixelWidth = 0
    public private(set) var pixelHeight = 0

    public init<Surface>(targets: PlatformLayerTargets, makeSurface: @escaping (Int, Int) -> Surface?)
    where Allocation == RetainedWidgetSurface<Surface> {
        makeSlot = { width, height in
            guard let surface = makeSurface(width, height), let allocation = RetainedWidgetSurface(surface),
                  allocation.width == width, allocation.height == height, let target = targets.makeTarget(surface: surface) else { return nil }
            return Slot(buffer: Buffer(allocation), target: target)
        }
    }

    public func resize(pixelWidth width: Int, pixelHeight height: Int) -> [(Int, Allocation)] {
        guard width != pixelWidth || height != pixelHeight,
              WidgetSurfaceLayout.acceptable(width: width, height: height) else { return [] }
        var made: [Slot] = []
        for _ in 0 ..< WidgetRenderLimits.initialSlots {
            guard let slot = makeSlot(width, height) else { return [] }
            made.append(slot)
        }
        slots = made
        pixelWidth = width
        pixelHeight = height
        frames.reset(count: made.count)
        return made.enumerated().map { ($0.offset, $0.element.allocation) }
    }

    public func grow() -> (Int, Allocation)? {
        guard frames.canGrow, let slot = makeSlot(pixelWidth, pixelHeight), let index = frames.grow() else { return nil }
        slots.append(slot)
        return (index, slot.allocation)
    }

    public func trimToShown() -> (Int, Allocation)? {
        guard let shown = frames.trimToShown() else { return nil }
        let kept = slots[shown]
        slots = [kept]
        return (0, kept.allocation)
    }

    public func release() {
        slots.removeAll()
        pixelWidth = 0
        pixelHeight = 0
        frames.reset(count: 0)
    }

    public func invalidate() { frames.invalidate() }
    public func shownFrame(_ number: Int) { frames.acknowledge(number) }
    public func target(_ index: Int) -> PlatformLayerTarget { slots[index].target }

    public func free(isInUse: (Allocation) -> Bool) -> Int? {
        frames.free { slots[$0].buffer.inFlightFrame != nil || isInUse(slots[$0].allocation) }
    }

    public func decide(changed: Bool, available: Int?) -> WidgetFrameSlots.Decision {
        frames.decide(changed: changed, available: available)
    }

    public func clear(_ index: Int, fallback: (Allocation) -> Bool) -> Bool {
        let slot = slots[index]
        return slot.target.clear() || fallback(slot.allocation)
    }

    public func submit(_ index: Int, readback: Bool, synchronize: (Allocation) -> Bool,
                       process: @escaping (Allocation) -> Void, completion: @escaping (Int) -> Void) -> Bool {
        let buffer = slots[index].buffer
        let queued = slots[index].target.enqueueCompletion(readback: readback) {
            process(buffer.allocation)
            DispatchQueue.main.async {
                guard let number = buffer.inFlightFrame else { return }
                buffer.inFlightFrame = nil
                withExtendedLifetime(buffer) { completion(number) }
            }
        }
        if queued {
            buffer.inFlightFrame = frames.send(index)
        } else {
            guard synchronize(buffer.allocation) else { return false }
            process(buffer.allocation)
            completion(frames.send(index))
        }
        return true
    }
}
