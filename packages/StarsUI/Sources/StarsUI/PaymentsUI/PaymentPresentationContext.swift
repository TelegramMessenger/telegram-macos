import AppAnalytics
import InputDataUI
import LoomAppKit

func presentPaymentChild(_ controller: ModalPresentable, analyticsContext: AnalyticsContext, for window: Window) {
    attachPaymentChild(controller, analyticsContext: analyticsContext)
    LoomScreens.present(controller, for: window)
}

func attachPaymentChild(_ controller: ModalPresentable, analyticsContext: AnalyticsContext) {
    let lifetime = analyticsContext.beginPresentation()
    controller.analyticsContext = analyticsContext
    (controller as? LoomScreenModal)?.screen.analyticsContext = analyticsContext
    let onDeinit = controller.onDeinit
    controller.onDeinit = {
        onDeinit?()
        lifetime.end()
    }
}
