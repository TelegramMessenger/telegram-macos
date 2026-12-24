import AppAnalytics
import InputDataUI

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
