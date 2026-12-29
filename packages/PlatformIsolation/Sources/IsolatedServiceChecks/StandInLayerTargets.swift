import Foundation
import PlatformServices

public final class StandInLayerTargets: PlatformLayerTargets, PlatformLayerTarget, PlatformLayerRenderer {
    public var failAt: Int?, draw: (() -> Void)?, deferFrame = false, cleared = true, placeholder = true
    public private(set) var made = 0, attached = 0, renderers = 0, readback = false
    private var queued: (() -> Void)?
    public let nextFrameTime = TimeInterval.infinity

    private let canDraw: Bool
    public init(canDraw: Bool = true) { self.canDraw = canDraw; placeholder = canDraw }

    public func makeTarget(surface: AnyObject) -> PlatformLayerTarget? {
        made += 1
        return made == failAt ? nil : self
    }

    public func makePlaceholder() -> PlatformLayerTarget? { placeholder ? self : nil }
    public func makeRenderer(root: AnyObject) -> PlatformLayerRenderer { renderers += 1; return self }

    public func target(_ target: PlatformLayerTarget) { attached += 1 }
    public func place(_ root: AnyObject, in bounds: CGRect) -> Bool { false }
    public func begin() -> Bool { canDraw }
    public func end(drawing bounds: CGRect?) { if bounds != nil { draw?() } }
    public func clear() -> Bool { cleared }
    public func enqueueCompletion(readback: Bool, _ completion: @escaping () -> Void) -> Bool {
        self.readback = readback
        if deferFrame { queued = completion }
        return deferFrame
    }

    public func finish() {
        let callback = queued
        queued = nil
        callback?()
    }
}
