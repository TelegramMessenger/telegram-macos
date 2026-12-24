import Colors; import Foundation
import LoomCore; import PlatformServices

public enum LoomColorHex {
    public static func clampedSRGB(_ color: PlatformColor, prefixed: Bool = true, omittingOpaqueAlpha: Bool = false) -> String {
        let rgb = color.sRGB
        func byte(_ channel: CGFloat) -> UInt32 {
            UInt32(max(0, min(255, (channel * 255).rounded())))
        }
        let rgba = byte(rgb.redComponent) << 24 | byte(rgb.greenComponent) << 16 | byte(rgb.blueComponent) << 8 | byte(rgb.alphaComponent)
        if omittingOpaqueAlpha, rgba & 0xff == 0xff {
            return (prefixed ? "#" : "") + String(format: "%06x", rgba >> 8)
        }
        return prefixed ? ColorRef.rgba(rgba).string : String(format: "%08x", rgba)
    }

    #if os(macOS)
    public static func clampedSRGB(_ color: LoomColor) -> String? {
        guard let space = LoomColorSpace(name: LoomColorSpace.sRGB),
              let components = color.converted(to: space, intent: .defaultIntent, options: nil)?.components, components.count == 4 else { return nil }
        let rgba = components.reduce(UInt32(0)) { $0 << 8 | UInt32(max(0, min(255, ($1 * 255).rounded()))) }
        return ColorRef.rgba(rgba).string
    }
    #else
    public static func clampedSRGB(_ color: LoomColor) -> String? { clampedSRGB(PlatformColor(color), prefixed: true) }
    #endif
}
