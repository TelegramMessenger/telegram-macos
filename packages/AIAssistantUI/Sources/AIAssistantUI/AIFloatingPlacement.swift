#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import PlatformServices

enum AIFloatingPlacement {
    static let margin: CGFloat = 16

    static func space(on screen: PlatformScreen) -> CGRect {
        CGRect(x: screen.frame.minX, y: screen.frame.minY, width: screen.frame.width, height: screen.visibleFrame.maxY - screen.frame.minY)
    }

    static func screen(in screens: PlatformScreens, saved: UInt32? = nil, near frame: CGRect?) -> PlatformScreen? {
        screens.screen(displayID: saved) ?? frame.flatMap { screens.screen(for: $0) } ?? screens.main ?? screens.primary
    }

    static func restored(_ saved: [Double]?, in space: CGRect, size: CGSize, flipped: Bool) -> CGPoint {
        let defaultInset = CGPoint(x: margin + size.width / 2 + 8, y: margin + size.height / 2 + 64)
        let inset: CGPoint
        if let saved, saved.count == 2, saved[0].isFinite, saved[1].isFinite {
            inset = CGPoint(x: saved[0], y: saved[1])
        } else {
            inset = defaultInset
        }
        return AIFloatingPhysics.clamp(CGPoint(x: space.maxX - inset.x, y: flipped ? space.maxY - inset.y : space.minY + inset.y), in: space, size: size, margin: margin)
    }

    static func saved(_ point: CGPoint, in space: CGRect, flipped: Bool) -> [Double] {
        [Double(space.maxX - point.x), Double(flipped ? space.maxY - point.y : point.y - space.minY)]
    }

    static func toScreen(_ point: CGPoint, window: CGRect, bounds: CGRect, flipped: Bool) -> CGPoint {
        CGPoint(x: window.minX + (point.x - bounds.minX), y: flipped ? window.maxY - (point.y - bounds.minY) : window.minY + (point.y - bounds.minY))
    }

    static func fromScreen(_ point: CGPoint, window: CGRect, bounds: CGRect, flipped: Bool) -> CGPoint {
        CGPoint(x: point.x - window.minX + bounds.minX, y: (flipped ? window.maxY - point.y : point.y - window.minY) + bounds.minY)
    }

    static func panel(_ size: CGSize, at center: CGPoint, half: CGFloat, in space: CGRect) -> CGRect {
        contained(CGRect(x: center.x > space.midX ? center.x + half - size.width : center.x - half, y: center.y > space.midY ? center.y + half - size.height : center.y - half, width: size.width, height: size.height), in: space)
    }

    static func contained(_ frame: CGRect, in space: CGRect) -> CGRect {
        CGRect(x: min(max(frame.minX, space.minX + margin), space.maxX - margin - frame.width), y: min(max(frame.minY, space.minY + margin), space.maxY - margin - frame.height), width: frame.width, height: frame.height)
    }
}
