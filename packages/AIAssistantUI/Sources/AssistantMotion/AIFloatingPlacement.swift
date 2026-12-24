import Foundation
import PlatformServices

package enum AIFloatingPlacement {
    package static let margin: CGFloat = 16

    package static func space(on screen: PlatformScreen) -> CGRect {
        NSMakeRect(NSMinX(screen.frame), NSMinY(screen.frame), NSWidth(screen.frame), NSMaxY(screen.visibleFrame) - NSMinY(screen.frame))
    }

    package static func screen(in screens: PlatformScreens, saved: UInt32? = nil, near frame: CGRect?) -> PlatformScreen? {
        screens.screen(displayID: saved) ?? frame.flatMap { screens.screen(for: $0) } ?? screens.main ?? screens.primary
    }

    package static func restored(_ saved: [Double]?, in space: CGRect, size: CGSize, flipped: Bool) -> CGPoint {
        let defaultInset = CGPoint(x: margin + size.width / 2 + 8, y: margin + size.height / 2 + 64)
        let inset: CGPoint
        if let saved, saved.count == 2, saved[0].isFinite, saved[1].isFinite {
            inset = CGPoint(x: CGFloat(saved[0]), y: CGFloat(saved[1]))
        } else {
            inset = defaultInset
        }
        return AIFloatingPhysics.clamp(CGPoint(x: NSMaxX(space) - inset.x, y: flipped ? NSMaxY(space) - inset.y : NSMinY(space) + inset.y), in: space, size: size, margin: margin)
    }

    package static func saved(_ point: CGPoint, in space: CGRect, flipped: Bool) -> [Double] {
        [Double(NSMaxX(space) - point.x), Double(flipped ? NSMaxY(space) - point.y : point.y - NSMinY(space))]
    }

    package static func toScreen(_ point: CGPoint, window: CGRect, bounds: CGRect, flipped: Bool) -> CGPoint {
        CGPoint(x: NSMinX(window) + (point.x - NSMinX(bounds)), y: flipped ? NSMaxY(window) - (point.y - NSMinY(bounds)) : NSMinY(window) + (point.y - NSMinY(bounds)))
    }

    package static func fromScreen(_ point: CGPoint, window: CGRect, bounds: CGRect, flipped: Bool) -> CGPoint {
        CGPoint(x: point.x - NSMinX(window) + NSMinX(bounds), y: (flipped ? NSMaxY(window) - point.y : point.y - NSMinY(window)) + NSMinY(bounds))
    }

    package static func panel(_ size: CGSize, at center: CGPoint, half: CGFloat, in space: CGRect) -> CGRect {
        contained(NSMakeRect(center.x > NSMidX(space) ? center.x + half - size.width : center.x - half, center.y > NSMidY(space) ? center.y + half - size.height : center.y - half, size.width, size.height), in: space)
    }

    package static func contained(_ frame: CGRect, in space: CGRect) -> CGRect {
        NSMakeRect(min(max(NSMinX(frame), NSMinX(space) + margin), NSMaxX(space) - margin - NSWidth(frame)), min(max(NSMinY(frame), NSMinY(space) + margin), NSMaxY(space) - margin - NSHeight(frame)), NSWidth(frame), NSHeight(frame))
    }
}
