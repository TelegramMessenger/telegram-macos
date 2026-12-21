import Cocoa
import CoreGraphics

enum ChatDictationAura {
    static let padding: CGFloat = 30

    static let rates: (CGFloat, CGFloat, CGFloat) = (1.8, 1.1, 0.7)

    static func colors(accent color: NSColor, isDark dark: Bool) -> [NSColor] {
        let accent = color.usingColorSpace(.deviceRGB) ?? NSColor(calibratedRed: 0.2, green: 0.5, blue: 1, alpha: 1)
        let highlight = accent.blended(withFraction: dark ? 0.42 : 0.18, of: .white) ?? accent
        let shadow = accent.blended(withFraction: dark ? 0.04 : 0.2, of: .black) ?? accent
        let hue = accent.hueComponent
        let saturation = accent.saturationComponent
        let brightness = max(dark ? 0.5 : 0.25, accent.brightnessComponent)
        let cool = NSColor(calibratedHue: (hue - 0.035 + 1).truncatingRemainder(dividingBy: 1), saturation: saturation * 0.9, brightness: brightness, alpha: 1)
        let warm = NSColor(calibratedHue: (hue + 0.035).truncatingRemainder(dividingBy: 1), saturation: saturation * 0.9, brightness: brightness, alpha: 1)
        return [shadow, cool, accent, highlight, warm, shadow]
    }

    static func path(around rect: CGRect, level: CGFloat, time: Double, band: CGFloat, motion: Bool, expansion: CGFloat = 0, rates: (CGFloat, CGFloat, CGFloat) = ChatDictationAura.rates, points: Int? = nil) -> CGPath {
        guard rect.width > 0, rect.height > 0 else { return CGMutablePath() }
        let level = max(0, min(1, level.isFinite ? level : 0))
        let time = CGFloat(time.isFinite ? time : 0)
        let radius = min(20, min(rect.width, rect.height) / 2)
        let horizontal = rect.width - radius * 2
        let vertical = rect.height - radius * 2
        let corner = .pi * radius / 2
        let lengths = [horizontal, corner, vertical, corner, horizontal, corner, vertical, corner]
        let perimeter = lengths.reduce(0, +)
        let count = points ?? max(128, min(400, Int(perimeter / 5)))
        var points: [CGPoint] = []
        points.reserveCapacity(count)
        for index in 0 ..< count {
            let position = CGFloat(index) / CGFloat(count)
            var distance = position * perimeter
            var segment = 0
            while segment < lengths.count - 1, distance > lengths[segment] {
                distance -= lengths[segment]
                segment += 1
            }
            let point, normal: CGPoint
            switch segment {
            case 0:
                point = CGPoint(x: radius + distance, y: 0)
                normal = CGPoint(x: 0, y: -1)
            case 2:
                point = CGPoint(x: rect.width, y: radius + distance)
                normal = CGPoint(x: 1, y: 0)
            case 4:
                point = CGPoint(x: rect.width - radius - distance, y: rect.height)
                normal = CGPoint(x: 0, y: 1)
            case 6:
                point = CGPoint(x: 0, y: rect.height - radius - distance)
                normal = CGPoint(x: -1, y: 0)
            default:
                let angle = CGFloat(segment - 1) * .pi / 4 - .pi / 2 + distance / radius
                let center = CGPoint(x: segment == 1 || segment == 3 ? rect.width - radius : radius,
                                     y: segment == 1 || segment == 7 ? radius : rect.height - radius)
                normal = CGPoint(x: cos(angle), y: sin(angle))
                point = CGPoint(x: center.x + normal.x * radius, y: center.y + normal.y * radius)
            }
            let phase = position * .pi * 2
            let ripple = sin(phase * 3 - time * rates.0 + band * 1.7) * 0.55
                + sin(phase * 7 + time * rates.1 + band) * 0.25
                + sin(phase + time * rates.2) * 0.2
            let spread = expansion + (motion ? 1.7 + level * 2 + (0.5 + ripple * 0.5) * (1 + level * 4.5) + band * 0.8 : 2)
            points.append(CGPoint(x: rect.minX + point.x + normal.x * spread, y: rect.minY + point.y + normal.y * spread))
        }
        return ChatDictationBubble.smoothPath(points)
    }
}
