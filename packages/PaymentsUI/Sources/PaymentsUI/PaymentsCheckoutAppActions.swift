import AppAnalytics
import FeatureNavigation
import TelegramContext
import TelegramCore

public enum PaymentsCheckoutAppActions {
    public static func install() {
        AppActions.register(.featureMakePaymentsCheckoutController) { context, input in
            let (source, invoice, analyticsContext, completion) = input
            let mapped = checkoutCompletion(completion)
            if let analyticsContext {
                return PaymentsCheckoutController(context: context, source: source, invoice: invoice, analyticsContext: analyticsContext, completion: mapped)
            }
            return PaymentsCheckoutController(context: context, source: source, invoice: invoice, completion: mapped)
        }
    }

    static func checkoutCompletion(_ completion: ((PaymentCheckoutResult) -> Void)?) -> ((PaymentCheckoutCompletionStatus) -> Void)? {
        return completion.map { completion in
            return { status in
                switch status {
                case .paid: completion(.paid)
                case .cancelled: completion(.cancelled)
                case .failed: completion(.failed)
                }
            }
        }
    }
}
