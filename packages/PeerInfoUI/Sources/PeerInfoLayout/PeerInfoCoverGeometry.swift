import Foundation

public enum PeerInfoCoverGeometry {
    public static func patternFraction(scrollOffset: CGFloat, headerHeight: CGFloat) -> CGFloat {
        guard headerHeight > 0 else { return scrollOffset > 0 ? 1 : 0.341 }
        return min(1, 0.341 + max(0, scrollOffset) / headerHeight)
    }
}

public enum ProfileGiftOrbitGeometry {
    public static let lightStride = 7

    public static func liquidPull(_ pull: CGSize, radius: CGFloat, orbitRadius: CGFloat) -> CGSize {
        let distance = hypot(pull.width, pull.height)
        guard distance > 0.01 else { return CGSize(width: 0, height: 0) }
        let factor = radius * 0.55 * tanh(distance / max(1, orbitRadius * 0.55)) / distance
        return CGSize(width: pull.width * factor, height: pull.height * factor)
    }

    public static func lensAmount(radius: CGFloat, current: CGFloat) -> CGFloat {
        let needed = radius * 1.49 * 1.1
        return current < needed || current > needed * 1.3 ? (needed * 1.15 / 2).rounded(.up) * 2 : current
    }

    public static func lensFrame(center: CGPoint, radius: CGFloat, amount: CGFloat) -> CGRect {
        let steps: CGFloat = ((radius + amount + 2) / 16).rounded(.up)
        let side: CGFloat = max(32, steps * 32)
        let origin = CGPoint(x: (center.x - side / 2).rounded(), y: (center.y - side / 2).rounded())
        return CGRect(origin: origin, size: CGSize(width: side, height: side))
    }

    public static func snapped(_ point: CGPoint, scale: CGFloat) -> CGPoint {
        CGPoint(x: (point.x * scale).rounded() / scale, y: (point.y * scale).rounded() / scale)
    }

    public static func moved(_ lights: [Float], x: CGFloat, y: CGFloat) -> [Float] {
        var result = lights
        for index in stride(from: 0, to: lights.count - lightStride + 1, by: lightStride) {
            result[index] += Float(x)
            result[index + 1] += Float(y)
        }
        return result
    }
}
