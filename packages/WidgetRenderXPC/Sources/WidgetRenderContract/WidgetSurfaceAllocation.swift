import Foundation

public protocol WidgetSurfaceStorage: AnyObject {
    var width: Int { get }
    var height: Int { get }
    var bytesPerRow: Int { get }
    var allocationSize: Int { get }
    var pixelFormat: UInt32 { get }
    var bytesPerElement: Int { get }
    var planeCount: Int { get }
    func removeAllAttachments()
    func setWidgetSRGB()
}

private enum SurfaceBudget {
    static let lock = NSLock()
    static var retainedBytes = 0
}

public final class RetainedWidgetSurface<Surface: WidgetSurfaceStorage> {
    public let surface: Surface
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let bytes: Int

    private static func layout(_ surface: Surface) -> (width: Int, height: Int, stride: Int, bytes: Int)? {
        let width = surface.width
        let height = surface.height
        let stride = surface.bytesPerRow
        let bytes = surface.allocationSize
        guard surface.pixelFormat == WidgetSurfaceLayout.bgraPixelFormat, surface.bytesPerElement == 4, surface.planeCount == 0,
              WidgetSurfaceLayout.acceptable(width: width, height: height, stride: stride, allocation: bytes) else { return nil }
        return (width, height, stride, bytes)
    }

    public static func acceptable(_ surface: Surface) -> Bool {
        return layout(surface) != nil
    }

    public init?(_ surface: Surface, received: Bool = false) {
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
