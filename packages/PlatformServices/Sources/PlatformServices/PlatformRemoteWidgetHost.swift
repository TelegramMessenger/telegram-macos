import Foundation

public struct PlatformRemoteWidgetInput: Equatable {
    public enum Kind: String, Equatable {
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

public struct PlatformRemoteWidgetHandlers {
    public var onGeometryChanged: (() -> Void)?
    public var onViewportChanged: (() -> Void)?
    public var onVisibilityChanged: (() -> Void)?
    public var onInput: ((PlatformRemoteWidgetInput) -> Void)?
    public var shouldScroll: ((CGPoint) -> Bool)?
    public var onContextMenuClick: ((_ point: CGPoint, _ passThrough: @escaping () -> Void) -> Void)?

    public init(
        onGeometryChanged: (() -> Void)? = nil,
        onViewportChanged: (() -> Void)? = nil,
        onVisibilityChanged: (() -> Void)? = nil,
        onInput: ((PlatformRemoteWidgetInput) -> Void)? = nil,
        shouldScroll: ((CGPoint) -> Bool)? = nil,
        onContextMenuClick: ((_ point: CGPoint, _ passThrough: @escaping () -> Void) -> Void)? = nil
    ) {
        self.onGeometryChanged = onGeometryChanged
        self.onViewportChanged = onViewportChanged
        self.onVisibilityChanged = onVisibilityChanged
        self.onInput = onInput
        self.shouldScroll = shouldScroll
        self.onContextMenuClick = onContextMenuClick
    }
}

public protocol PlatformRemoteWidgetHost: PlatformHost {
    var windowVisible: Bool { get }
    var viewport: (top: Double, height: Double)? { get }
    var surfacesContainer: PlatformSurface { get }
    var handlers: PlatformRemoteWidgetHandlers { get set }
    func show(surface: PlatformFrameSurface, top: CGFloat, size: CGSize, scale: CGFloat)
    func clearContent()
}
