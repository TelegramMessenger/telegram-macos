import Foundation

public enum ChatWalletTransferFlightMotion {
    public static let duration: Double = 0.62
    public static let cardTimeout: Double = 0.5
    public static let handOverTimeout: Double = 1.5

    public static func progress(now: TimeInterval, start: TimeInterval) -> CGFloat {
        return CGFloat(min(1.0, max(0.0, now - start) / duration))
    }

    public static func center(origin: CGPoint, target: CGPoint, t: CGFloat) -> CGPoint {
        let deltaY = target.y - origin.y
        let rise = 56.0 + max(0.0, -deltaY)
        let b = -2.0 * rise - 2.0 * sqrt(max(0.0, rise * rise + rise * deltaY))
        return CGPoint(x: origin.x + (target.x - origin.x) * t, y: origin.y + b * t + (deltaY - b) * t * t)
    }

    public static func width(sourceWidth: CGFloat, targetWidth: CGFloat, t: CGFloat) -> CGFloat {
        return (sourceWidth + (targetWidth - sourceWidth) * t) * (1.0 + 0.28 * sin(.pi * min(1.0, t / 0.75)))
    }

    public static func rotationSpeed(t: CGFloat) -> Float {
        return Float(2.0 * .pi / 26.0 + (5.0 - 2.0 * .pi / 26.0) * min(1.0, t / 0.6))
    }

    public static func usesCardAppearance(t: CGFloat) -> Bool {
        return t > 0.5
    }
}

public enum ChatWalletTransferArrivalMotion {
    public static let spacing: Double = 0.9
    public static let afterLanding: Double = 1.8
    public static let glintDelay: Double = 0.6

    public static func card(time t: Double, finish: Double, rise: Bool, height: CGFloat) -> (scale: CGFloat, offset: CGFloat, opacity: CGFloat) {
        let bounce = finish > 0 && finish < 1.2 ? -sin(2 * .pi * 2 * finish) * exp(-finish / 0.25) : 0
        if rise {
            let spring = t < 0.8 ? 1 - exp(-9 * t) * (cos(13 * t) + 9.0 / 13.0 * sin(13 * t)) : 1
            let scale = CGFloat(0.86 + 0.14 * spring) * CGFloat(1 + 0.045 * bounce)
            return (scale, CGFloat(70 * (1 - spring)) + (1 - scale) * height * 0.5, CGFloat(min(1, t / 0.12)))
        } else {
            let pop = t < 1.2 ? 0.05 * sin(2 * .pi * 1.8 * t) * exp(-t / 0.22) : 0
            return (CGFloat((1 + pop) * (1 + 0.045 * bounce)), 0, 1)
        }
    }
}
