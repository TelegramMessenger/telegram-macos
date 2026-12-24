import Foundation

public protocol PlatformWidgetFrameSurface: AnyObject {
    var width: Int { get }
    var height: Int { get }
    var bytesPerRow: Int { get }
    var allocationSize: Int { get }
    var pixelFormat: UInt32 { get }
    var bytesPerElement: Int { get }
    var planeCount: Int { get }
    var isInUse: Bool { get }
    func removeAllAttachments()
    func setWidgetSRGB()
    func synchronize() -> Bool
    func copyBytes(count: Int) -> Data?
    func zeroBytes() -> Bool
    func applyColorMatrix(coefficients: [Int16], divisor: Int32) -> Bool
}

public extension PlatformWidgetFrameSurface {
    var isInUse: Bool { false }
    func synchronize() -> Bool { false }
    func copyBytes(count: Int) -> Data? { nil }
    func zeroBytes() -> Bool { false }
    func applyColorMatrix(coefficients: [Int16], divisor: Int32) -> Bool { false }
}

public struct PlatformRemoteWidgetInput: Equatable {
    public enum Kind: String, CaseIterable {
        case down
        case drag
        case up
        case move
        case exit
        case scroll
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
}

public protocol PlatformRemoteWidgetView: AnyObject {
    var host: PlatformHost { get }
    var windowVisible: Bool { get }
    var viewportThreshold: Double { get set }
    var viewport: (top: Double, height: Double)? { get }
    var onGeometryChanged: (() -> Void)? { get set }
    var onViewportChanged: (() -> Void)? { get set }
    var onVisibilityChanged: (() -> Void)? { get set }
    var onInput: ((PlatformRemoteWidgetInput) -> Void)? { get set }
    var onMenuClick: ((_ x: Double, _ y: Double, _ passThrough: @escaping () -> Void) -> Void)? { get set }
    var shouldScroll: ((CGPoint) -> Bool)? { get set }
    func show(surface: AnyObject, scale: CGFloat, frame: CGRect)
    func clearContent()
    func attachHostedSurface(_ token: String) -> PlatformSurface?
    func positionHostedSurface(_ surface: PlatformSurface, frame: CGRect, scale: CGFloat)
    func detachHostedSurface(_ surface: PlatformSurface)
}
