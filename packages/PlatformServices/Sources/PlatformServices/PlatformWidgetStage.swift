import Foundation

public struct PlatformStagePointer {
    public var kind: PlatformEventKind
    public var location: CGPoint
    public var modifiers: PlatformModifierFlags
    public var clickCount: Int

    public init(_ kind: PlatformEventKind, at location: CGPoint, modifiers: PlatformModifierFlags, clickCount: Int) {
        (self.kind, self.location, self.modifiers, self.clickCount) = (kind, location, modifiers, clickCount)
    }

    public var pressure: Float { kind == .mouseUp || kind == .mouseMoved ? 0 : 1 }
}

public struct PlatformStageScroll {
    public var location: CGPoint
    public var deltaX: Double
    public var deltaY: Double
    public var isPrecise: Bool
    public var phase: UInt8
    public var momentumPhase: UInt8

    public init(at location: CGPoint, deltaX: Double, deltaY: Double, isPrecise: Bool, phase: UInt8, momentumPhase: UInt8) {
        (self.location, self.deltaX, self.deltaY) = (location, deltaX, deltaY)
        (self.isPrecise, self.phase, self.momentumPhase) = (isPrecise, phase, momentumPhase)
    }

    public var wholeDeltaX: Int32 { Self.whole(deltaX) }
    public var wholeDeltaY: Int32 { Self.whole(deltaY) }

    private static func whole(_ delta: Double) -> Int32 {
        guard delta.isFinite else { return 0 }
        return Int32(min(Double(Int32.max), max(Double(Int32.min), delta.rounded())))
    }
}

public protocol PlatformWidgetStage: AnyObject {
    var window: PlatformWindow { get }
    var rootLayer: AnyObject? { get }
    var content: PlatformHost { get }
    var contentFrame: CGRect { get }
    func applyCanvas(size: CGSize, scale: CGFloat)
    func setContentFrame(_ frame: CGRect)
    func windowPoint(_ point: CGPoint) -> CGPoint
    func hit(_ point: CGPoint) -> PlatformHost?
    func event(_ pointer: PlatformStagePointer) -> PlatformInputEvent?
    func event(_ scroll: PlatformStageScroll) -> PlatformInputEvent?
    func close()
}
