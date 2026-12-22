import AppAnalytics
import InputDataUI
import LoomAppKit

func trackNavigationChild(_ controller: LoomPresentable?, analyticsContext: AnalyticsContext) {
    guard let controller else { return }
    let presentation = analyticsContext.beginPresentation()
    controller.analyticsContext = analyticsContext
    let onDeinit = controller.onDeinit
    controller.onDeinit = {
        onDeinit?()
        presentation.end()
    }
}
