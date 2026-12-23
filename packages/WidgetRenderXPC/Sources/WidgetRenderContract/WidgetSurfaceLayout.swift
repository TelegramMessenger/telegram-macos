import Foundation

public enum WidgetSurfaceLayout {
    public static let maximumAxis = 16384
    public static let maximumBytes = 256 << 20
    public static let maximumRetainedBytes = 512 << 20
    public static let bgraPixelFormat: UInt32 = 0x42475241

    public static func pixelSize(width: Double, height: Double, scale: Double) -> (width: Int, height: Int)? {
        guard width.isFinite, height.isFinite, scale.isFinite, width > 0, height > 0, scale >= 1, scale <= 4,
              let pixelsWide = Int(exactly: (width * scale).rounded(.up)),
              let pixelsHigh = Int(exactly: (height * scale).rounded(.up)),
              acceptable(width: pixelsWide, height: pixelsHigh) else { return nil }
        return (pixelsWide, pixelsHigh)
    }

    public static func acceptable(width: Int, height: Int, stride: Int, allocation: Int) -> Bool {
        guard width > 0, height > 0, width <= maximumAxis, height <= maximumAxis,
              width <= WidgetRenderLimits.maxPixels / height else { return false }
        let row = width * 4
        guard stride >= row, stride <= row + 4096, stride <= maximumBytes / height else { return false }
        let used = stride * height
        return allocation >= used && allocation <= maximumBytes && allocation - used <= 16384
    }

    public static func acceptable(width: Int, height: Int) -> Bool {
        guard width > 0, height > 0, width <= maximumAxis, height <= maximumAxis else { return false }
        return width <= WidgetRenderLimits.maxPixels / height && width * 4 <= maximumBytes / height
    }
}
