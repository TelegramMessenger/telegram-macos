import Foundation

open class HeadlessWindow: PlatformWindow {
    public var frame: CGRect
    public let windowNumber: Int, backingScaleFactor: CGFloat, visibleScreenFrame: CGRect?
    public let isKeyWindow = true, canBecomeKey = true, isExposed = true
    public let contentHost: PlatformHost? = nil, pointerLocation = CGPoint()

    public init(_ frame: CGRect = CGRect(), number: Int = 1, scale: CGFloat = 1, screen: CGRect? = nil) {
        (self.frame, windowNumber, backingScaleFactor, visibleScreenFrame) = (frame, number, scale, screen)
    }

    public func hasFocus(in host: PlatformHost) -> Bool { false }
    public func orderFrontRegardless() {}
    open func setCaptureExclusion(_ rect: CGRect?) -> Bool { true }
    public func convertToScreen(_ rect: CGRect) -> CGRect { rect }
    public func convertFromScreen(_ rect: CGRect) -> CGRect { rect }
    open func host(at point: CGPoint) -> PlatformHost? { nil }
}
