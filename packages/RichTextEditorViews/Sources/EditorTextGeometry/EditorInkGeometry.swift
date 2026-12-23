import Foundation

public enum EditorInkGeometry {
    private static let hexDigits = Array("0123456789ABCDEF")

    public static func hexColor(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) -> String {
        var result = "#"
        result.reserveCapacity(9)
        for component in [red, green, blue, alpha] {
            let value = Int((min(1, max(0, component)) * 255).rounded())
            result.append(hexDigits[value >> 4])
            result.append(hexDigits[value & 0x0F])
        }
        return result
    }

    public static func tableCanvasSize(width: CGFloat, height: CGFloat) -> CGSize {
        CGSize(width: width.rounded(.up) + 1, height: height.rounded(.up) + 1)
    }
}
