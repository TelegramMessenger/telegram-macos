import Foundation
import PlatformServices

public typealias WidgetSurfaceStorage = PlatformWidgetFrameSurface

private enum SurfaceBudget {
    static let lock = NSLock()
    static var retainedBytes = 0
}

public final class RetainedWidgetSurface {
    public let surface: WidgetSurfaceStorage
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let bytes: Int

    private static func layout(_ surface: WidgetSurfaceStorage) -> (width: Int, height: Int, stride: Int, bytes: Int)? {
        let width = surface.width
        let height = surface.height
        let stride = surface.bytesPerRow
        let bytes = surface.allocationSize
        guard surface.pixelFormat == WidgetSurfaceLayout.bgraPixelFormat, surface.bytesPerElement == 4, surface.planeCount == 0,
              WidgetSurfaceLayout.acceptable(width: width, height: height, stride: stride, allocation: bytes) else { return nil }
        return (width, height, stride, bytes)
    }

    public static func acceptable(_ surface: WidgetSurfaceStorage) -> Bool {
        return layout(surface) != nil
    }

    public init?(_ surface: WidgetSurfaceStorage, received: Bool = false) {
        guard let layout = Self.layout(surface) else { return nil }
        let bytes = layout.bytes
        SurfaceBudget.lock.lock()
        guard bytes <= WidgetSurfaceLayout.maximumRetainedBytes - SurfaceBudget.retainedBytes else { SurfaceBudget.lock.unlock(); return nil }
        SurfaceBudget.retainedBytes += bytes
        SurfaceBudget.lock.unlock()
        if received { surface.removeAllAttachments() }
        surface.setWidgetSRGB()
        self.surface = surface
        self.width = layout.width
        self.height = layout.height
        self.bytesPerRow = layout.stride
        self.bytes = bytes
    }

    deinit {
        SurfaceBudget.lock.lock()
        SurfaceBudget.retainedBytes -= bytes
        SurfaceBudget.lock.unlock()
    }
}
