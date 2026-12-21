import InputDataUI
import TelegramContext
import LoomAppKit

public extension StarsHooks {
    static func installPurchaseAppActions() {
        AppActions.register(.featureShowStarsPurchase) { context, input in
            let (window, currency, suffix, amount, analyticsContext) = input
            if let analyticsContext {
                let presentation = analyticsContext.beginPresentation()
                guard let controller = LoomScreens.modal("stars.list", context: context, native: ["currency": currency, "source": Star_ListScreenSource.buy(suffix: suffix, amount: amount), "analyticsContext": analyticsContext]) else {
                    presentation.end()
                    return
                }
                controller.analyticsContext = analyticsContext
                controller.screen.analyticsContext = analyticsContext
                let onDeinit = controller.onDeinit
                controller.onDeinit = {
                    onDeinit?()
                    presentation.end()
                }
                LoomScreens.present(controller, for: window)
            } else if let controller = LoomScreens.modal("stars.list", context: context, native: ["currency": currency, "source": Star_ListScreenSource.buy(suffix: suffix, amount: amount)]) {
                LoomScreens.present(controller, for: window)
            }
        }
        AppActions.register(.featureShowStarsPurchaseForStoryReply) { context, input in
            let (window, amount, analyticsContext, completed) = input
            let presentation = analyticsContext.beginPresentation()
            var purchased = false
            guard let controller = LoomScreens.modal("stars.list", context: context, native: ["source": Star_ListScreenSource.buy(suffix: nil, amount: amount), "analyticsContext": analyticsContext, "onPurchased": {
                guard !purchased else { return }
                purchased = true
                completed(true)
            }]) else {
                completed(false)
                presentation.end()
                return
            }
            controller.analyticsContext = analyticsContext
            controller.screen.analyticsContext = analyticsContext
            let onDeinit = controller.onDeinit
            controller.onDeinit = {
                onDeinit?()
                if !purchased { completed(false) }
                presentation.end()
            }
            LoomScreens.present(controller, for: window)
        }
    }
}
