import PlatformServices
import WidgetRenderCore
@_spi(WidgetRenderServer) import WidgetRenderXPC

extension WidgetSurfaceAllocation {
    func clearFrame() -> Bool {
        surface.zeroBytes()
    }
}

extension WidgetColorMatrix {
    func apply(to allocation: WidgetSurfaceAllocation) {
        guard WidgetSurfaceAllocation.acceptable(allocation.surface) else { return }
        _ = Platform.current.multiplyColors(of: allocation.surface, by: platformMatrix)
    }
}
