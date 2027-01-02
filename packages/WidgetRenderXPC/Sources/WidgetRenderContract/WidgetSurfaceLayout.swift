import Foundation
import TelegramRust

public enum WidgetSurfaceLayout {
    public static let maximumAxis = 16384
    public static let maximumBytes = 256 << 20
    public static let maximumRetainedBytes = 512 << 20
    public static let bgraPixelFormat: UInt32 = 0x42475241

    public static func pixelSize(width: Double, height: Double, scale: Double) -> (width: Int, height: Int)? {
        guard let out = WidgetRustRule.call(.pixelSize, WidgetRustRule.words([width.bitPattern, height.bitPattern, scale.bitPattern]), 16) else { return nil }
        var r = TelegramRustReader(out)
        guard let w = r.i64(), let h = r.i64(), r.offset == out.count else { return nil }
        return (w, h)
    }

    public static func acceptable(width: Int, height: Int, stride: Int, allocation: Int) -> Bool {
        WidgetRustRule.ok(.acceptableSurface, [WidgetRustRule.u(width), WidgetRustRule.u(height), WidgetRustRule.u(stride), WidgetRustRule.u(allocation)])
    }

    public static func acceptable(width: Int, height: Int) -> Bool {
        WidgetRustRule.ok(.acceptableDimensions, [WidgetRustRule.u(width), WidgetRustRule.u(height)])
    }
}
