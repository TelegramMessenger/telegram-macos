import Foundation; import LoomUI

public protocol LoomBarHost: AnyObject {
    subscript(bar slot: NavigationHeaderSlot) -> AnyObject? { get set }
    func showBar(_ slot: NavigationHeaderSlot, _ screen: LoomEmbeddedScreen, height: CGFloat, realHeight: CGFloat?)
    func hideBar(_ slot: NavigationHeaderSlot, animated: Bool)
    func hasBar(_ slot: NavigationHeaderSlot) -> Bool
}
extension LoomNavigationHost: LoomBarHost {
    public subscript(bar slot: NavigationHeaderSlot) -> AnyObject? { get { headerOwners[slot] } set { headerOwners[slot] = newValue } }
    public func showBar(_ slot: NavigationHeaderSlot, _ screen: LoomEmbeddedScreen, height: CGFloat, realHeight: CGFloat?) { showHeader(slot, view: screen.platformView, height: height, realHeight: realHeight) }
    public func hideBar(_ slot: NavigationHeaderSlot, animated: Bool) { hideHeader(slot, animated: animated) }
    public func hasBar(_ slot: NavigationHeaderSlot) -> Bool { hasHeader(slot) }
}
