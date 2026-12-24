import IsolatedBulk
import PlatformServices
import WidgetRenderContract
import WidgetRenderCore

extension WidgetSurfaceAllocation {
    static func makeFrame(width: Int, height: Int) -> PlatformFrameSurface? {
        XPCFrameSurface.make(width: width, height: height, pixelFormat: WidgetSurfaceLayout.bgraPixelFormat)
    }

    func clearFrame() -> Bool { surface.zeroBytes(offset: 0, count: surface.allocationSize) }
    func synchronizeFrame() -> Bool { surface.copyBytes(offset: 0, count: 4) != nil }
}

extension WidgetColorMatrix {
    func apply(to allocation: WidgetSurfaceAllocation) {
        guard WidgetSurfaceAllocation.acceptable(allocation.surface) else { return }
        _ = Platform.current.multiplyColors(of: allocation.surface, by: rows)
    }
}
