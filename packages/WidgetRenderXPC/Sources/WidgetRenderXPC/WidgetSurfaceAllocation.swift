import Foundation
import IOSurface
import CoreVideo
import CoreGraphics

public enum WidgetSurfaceLayout {
    public static let maximumAxis = 16384
    public static let maximumBytes = 256 << 20
    public static let maximumRetainedBytes = 512 << 20

    public static func pixelSize(width: Double, height: Double, scale: Double) -> (width: Int, height: Int)? {
        guard width.isFinite, height.isFinite, scale.isFinite, width > 0, height > 0, scale >= 1, scale <= 4,
              let pixelsWide = Int(exactly: (width * scale).rounded(.up)),
              let pixelsHigh = Int(exactly: (height * scale).rounded(.up)),
              acceptable(width: pixelsWide, height: pixelsHigh) else { return nil }
        return (pixelsWide, pixelsHigh)
    }

    public static func acceptable(width: Int, height: Int, stride: Int, allocation: Int) -> Bool {
        guard width > 0, height > 0, width <= maximumAxis, height <= maximumAxis,
              width <= WidgetRenderXPCInterface.maxPixels / height else { return false }
        let row = width * 4
        guard stride >= row, stride <= row + 4096, stride <= maximumBytes / height else { return false }
        let used = stride * height
        return allocation >= used && allocation <= maximumBytes && allocation - used <= 16384
    }

    public static func acceptable(width: Int, height: Int) -> Bool {
        guard width > 0, height > 0, width <= maximumAxis, height <= maximumAxis else { return false }
        return width <= WidgetRenderXPCInterface.maxPixels / height && width * 4 <= maximumBytes / height
    }
}

public final class WidgetSurfaceAllocation {
    private static let lock = NSLock()
    private static var retainedBytes = 0
    public let surface: IOSurface
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    private let bytes: Int

    private static func layout(_ surface: IOSurface) -> (width: Int, height: Int, stride: Int, bytes: Int)? {
        let width = surface.width
        let height = surface.height
        let stride = surface.bytesPerRow
        let bytes = surface.allocationSize
        guard surface.pixelFormat == kCVPixelFormatType_32BGRA, surface.bytesPerElement == 4, surface.planeCount == 0,
              WidgetSurfaceLayout.acceptable(width: width, height: height, stride: stride, allocation: bytes) else { return nil }
        return (width, height, stride, bytes)
    }

    public static func acceptable(_ surface: IOSurface) -> Bool {
        return layout(surface) != nil
    }

    public init?(_ surface: IOSurface) {
        guard let layout = Self.layout(surface) else { return nil }
        let bytes = layout.bytes
        Self.lock.lock()
        guard bytes <= WidgetSurfaceLayout.maximumRetainedBytes - Self.retainedBytes else { Self.lock.unlock(); return nil }
        Self.retainedBytes += bytes
        Self.lock.unlock()
        self.surface = surface
        self.width = layout.width
        self.height = layout.height
        self.bytesPerRow = layout.stride
        self.bytes = bytes
    }

    deinit {
        Self.lock.lock()
        Self.retainedBytes -= bytes
        Self.lock.unlock()
    }
}

public enum WidgetSurfaceColor {
    public static let sRGB: CFPropertyList? = CGColorSpace(name: CGColorSpace.sRGB)?.copyPropertyList()

    public static func adopt(_ surface: IOSurface) {
        surface.removeAllAttachments()
        if let sRGB { surface.setAttachment(sRGB, forKey: kIOSurfaceColorSpace as String) }
    }
}
