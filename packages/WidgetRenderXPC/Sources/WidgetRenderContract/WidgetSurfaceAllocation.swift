import Foundation
import PlatformServices

public final class WidgetSurfaceAllocation {
    public let surface: PlatformFrameSurface
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let bytes: Int

    private static func descriptor(_ surface: PlatformFrameSurface) -> (width: Int, height: Int, stride: Int, bytes: Int, words: [UInt64]) {
        let width = surface.width
        let height = surface.height
        let stride = surface.bytesPerRow
        let bytes = surface.allocationSize
        let words = [
            UInt64(surface.pixelFormat), WidgetRustRule.u(surface.bytesPerElement), WidgetRustRule.u(surface.planeCount),
            WidgetRustRule.u(width), WidgetRustRule.u(height), WidgetRustRule.u(stride), WidgetRustRule.u(bytes),
        ]
        return (width, height, stride, bytes, words)
    }

    public static func acceptable(_ surface: PlatformFrameSurface) -> Bool {
        WidgetRustRule.ok(.acceptableSurfaceDescriptor, descriptor(surface).words)
    }

    public init?(_ surface: PlatformFrameSurface, received: Bool = false) {
        let info = Self.descriptor(surface)
        guard WidgetRustRule.ok(.surfaceBudgetTake, info.words) else { return nil }
        if received { surface.removeAllAttachments() }
        surface.tagSRGB()
        self.surface = surface
        self.width = info.width
        self.height = info.height
        self.bytesPerRow = info.stride
        self.bytes = info.bytes
    }

    deinit {
        _ = WidgetRustRule.ok(.surfaceBudgetGive, [WidgetRustRule.u(bytes)])
    }
}
