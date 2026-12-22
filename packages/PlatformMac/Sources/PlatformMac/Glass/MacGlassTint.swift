import AppKit
import PlatformServices

extension MacGlassFactory: PlatformGlassTint {
    func blendedRGBA(from: UInt32, to: UInt32, fraction: CGFloat, alpha: CGFloat) -> UInt32 {
        func color(_ rgb: UInt32) -> NSColor {
            NSColor(deviceRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
        let start = color(from)
        let tint = (start.blended(withFraction: fraction, of: color(to)) ?? start).withAlphaComponent(alpha)
        let rgb = tint.usingColorSpace(.sRGB) ?? tint
        func byte(_ value: CGFloat) -> UInt32 {
            UInt32(max(0, min(255, (value * 255).rounded())))
        }
        return byte(rgb.redComponent) << 24 | byte(rgb.greenComponent) << 16 | byte(rgb.blueComponent) << 8 | byte(rgb.alphaComponent)
    }
}
