import AppAnalytics
import InputDataUI
import LoomAppKit

func presentPaymentChild(_ controller: ModalPresentable, analyticsContext: AnalyticsContext, for window: Window) {
    let lifetime = analyticsContext.beginPresentation()
    controller.analyticsContext = analyticsContext
    (controller as? LoomScreenModal)?.screen.analyticsContext = analyticsContext
    let onDeinit = controller.onDeinit
    controller.onDeinit = {
        onDeinit?()
        lifetime.end()
    }
    LoomScreens.present(controller, for: window)
}
