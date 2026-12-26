import Foundation
import PlatformServices

open class StandInHost: PlatformHost {
    open var frame: CGRect
    open var exposedBounds: CGRect { frame }
    open var isConcealed: Bool { false }
    open var hostWindow: PlatformWindow?
    public var parentHost: PlatformHost?, isHidden = false, alphaValue: CGFloat = 1
    public let isFlipped: Bool
    open var subhosts: [PlatformHost] { [] }
    public private(set) var layoutChanged: (() -> Void)?

    public init(frame: CGRect = CGRect(), isFlipped: Bool = true, parent: PlatformHost? = nil, window: PlatformWindow? = nil) {
        (self.frame, self.isFlipped, parentHost, hostWindow) = (frame, isFlipped, parent, window)
    }

    public var bounds: CGRect { frame }
    public func isWithin(_ ancestor: PlatformHost) -> Bool { self === ancestor || parentHost?.isWithin(ancestor) == true }
    open func point(_ point: CGPoint, toHost target: PlatformHost?) -> CGPoint { point }
    public func point(_ point: CGPoint, fromHost source: PlatformHost?) -> CGPoint { point }
    open func rect(_ rect: CGRect, toHost target: PlatformHost?) -> CGRect { rect }
    public func rect(_ rect: CGRect, fromHost source: PlatformHost?) -> CGRect { rect }
    public func attachSlot(_ slot: PlatformHost, below sibling: PlatformHost?) {}
    public func removeFromSuperview() {}
    open func deliver(_ event: PlatformInputEvent) {}
    public func observeLayout(_ changed: @escaping () -> Void) -> PlatformObservation {
        layoutChanged = changed
        return PlatformBlockObservation { [weak self] in self?.layoutChanged = nil }
    }
}

public final class StandInScreen: PlatformVideoSurface {
    public private(set) var frame: PlatformVideoFrame?, shown: [PlatformVideoFrame] = [], clears = 0, fills: Bool?
    public var willShow: (PlatformVideoFrame) -> Void = { _ in }, didShow: (PlatformVideoFrame) -> Void = { _ in }

    public init() {}

    public func show(_ frame: PlatformVideoFrame) {
        willShow(frame)
        self.frame = frame
        shown.append(frame)
        didShow(frame)
    }

    public func clear() { (frame, clears) = (nil, clears + 1) }
    public func setAspectFill(_ fill: Bool) { fills = fill }
}
