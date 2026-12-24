import BoundedMemory
import WidgetRenderCore
import WidgetRenderNative
@_spi(WidgetRenderServer) import WidgetRenderXPC

extension WidgetSurfaceAllocation {
    func clearFrame() -> Bool {
        withLockedFrame { SurfaceBytes.zero($0) }
    }
}

extension WidgetColorMatrix {
    func apply(to allocation: WidgetSurfaceAllocation) {
        guard WidgetSurfaceAllocation.acceptable(allocation.surface) else { return }
        _ = allocation.withLockedFrame {
            WRSurfaceApplyColorMatrix($0, coefficients, coefficients.count, Self.divisor)
        }
    }
}
