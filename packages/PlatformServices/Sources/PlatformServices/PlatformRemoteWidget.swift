import Foundation

public struct PlatformRemoteWidgetInput: Codable, Equatable {
    public enum Kind: UInt8, Codable, CaseIterable {
        case down = 1
        case drag = 2
        case up = 3
        case move = 4
        case exit = 5
        case scroll = 6
    }

    public var kind: Kind
    public var x: Double
    public var y: Double
    public var clickCount: Int
    public var modifiers: UInt
    public var deltaX: Double
    public var deltaY: Double
    public var precise: Bool
    public var phase: UInt
    public var momentumPhase: UInt

    public init(kind: Kind, x: Double, y: Double, clickCount: Int = 1, modifiers: UInt = 0, deltaX: Double = 0, deltaY: Double = 0, precise: Bool = false, phase: UInt = 0, momentumPhase: UInt = 0) {
        self.kind = kind
        self.x = x
        self.y = y
        self.clickCount = clickCount
        self.modifiers = modifiers
        self.deltaX = deltaX
        self.deltaY = deltaY
        self.precise = precise
        self.phase = phase
        self.momentumPhase = momentumPhase
    }

    public var isValid: Bool {
        return x.isFinite && y.isFinite && deltaX.isFinite && deltaY.isFinite && clickCount >= 0 && Int32(exactly: clickCount) != nil
    }
}

public protocol PlatformRemoteWidgetOwner: AnyObject {
    var windowThreshold: Double { get }
    func geometryChanged()
    func viewportChanged()
    func visibilityChanged()
    func input(_ input: PlatformRemoteWidgetInput)
    func scrolls(at point: CGPoint) -> Bool
    func menuClick(at point: CGPoint, pass: @escaping () -> Void)
}

public protocol PlatformRemoteWidgetHost: PlatformHost {
    var owner: PlatformRemoteWidgetOwner? { get set }
    var windowVisible: Bool { get }
    var viewport: (top: Double, height: Double)? { get }
    var surfaces: PlatformSurface { get }
    func show(_ surface: PlatformFrameSurface, frame: CGRect, scale: CGFloat)
    func clearContent()
}
