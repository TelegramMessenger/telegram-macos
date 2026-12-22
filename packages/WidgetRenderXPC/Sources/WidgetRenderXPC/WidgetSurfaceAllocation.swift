import Foundation
import IOSurface
import CoreVideo
import CoreGraphics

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

enum WidgetSurfaceColor {
    static let sRGB: CFPropertyList? = CGColorSpace(name: CGColorSpace.sRGB)?.copyPropertyList()

    static func adopt(_ surface: IOSurface) {
        surface.removeAllAttachments()
        if let sRGB { surface.setAttachment(sRGB, forKey: kIOSurfaceColorSpace as String) }
    }
}
