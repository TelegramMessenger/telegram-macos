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
        _ = allocation.surface.applyColorMatrix(coefficients: coefficients, divisor: Self.divisor)
    }
}
