import Foundation
import LoomCore

public enum LoomColorHex {
    public static func clampedSRGB(_ color: SIMD4<Double>, prefixed: Bool = true, omittingOpaqueAlpha: Bool = false) -> String {
        func byte(_ channel: Double) -> UInt32 {
            UInt32(max(0, min(255, (channel * 255).rounded())))
        }
        let rgba = byte(color.x) << 24 | byte(color.y) << 16 | byte(color.z) << 8 | byte(color.w)
        if omittingOpaqueAlpha, rgba & 0xff == 0xff {
            return (prefixed ? "#" : "") + String(format: "%06x", rgba >> 8)
        }
        return prefixed ? ColorRef.rgba(rgba).string : String(format: "%08x", rgba)
    }
}
