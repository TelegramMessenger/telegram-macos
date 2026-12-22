import Foundation
import PlatformServices

public func chatLayerPointerIsExposed(_ view: PlatformHost, at point: CGPoint) -> Bool {
    guard !view.isConcealed, let window = view.hostWindow, let hit = window.host(at: view.point(point, toHost: nil)) else { return false }
    return hit.isWithin(view)
}
