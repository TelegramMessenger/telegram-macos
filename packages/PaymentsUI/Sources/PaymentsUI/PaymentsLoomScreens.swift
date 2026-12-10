import InputDataUI
import LoomCore
import TelegramContext
import TelegramCore

public extension AppAction where Input == String, Output == String {
    static var paymentsFormatPhoneNumber: Self { .init("payments.formatPhoneNumber") }
}

public enum PaymentsLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("payments.card", bundle: .module) { context, arguments in
            guard let publishableKey = arguments.native("publishableKey", as: String.self),
                  let provider = arguments.native("provider", as: PaymentProvider.self) else {
                return nil
            }
            let isTesting = arguments.native("isTesting", as: Bool.self) ?? arguments.state["isTesting"]?.isTruthy ?? false
            return PaymentsCardLoomLibrary.make(context: context, publishableKey: publishableKey, isTesting: isTesting, provider: provider)
        }
        LoomScreenRegistry.register("payments.selectmethod", bundle: .module) { _, arguments in
            guard let form = arguments.native("form", as: BotPaymentForm.self),
                  let methods = arguments.native("methods", as: [BotCheckoutPaymentMethod].self) else {
                return nil
            }
            let select = arguments.native("select", as: ((BotPaymentSavedCredentials) -> Void).self) ?? { _ in }
            let addNew = arguments.native("addNew", as: (() -> Void).self) ?? {}
            let addPaymentMethod = arguments.native("addPaymentMethod", as: ((String, BotPaymentForm) -> Void).self) ?? { _, _ in }
            return PaymentsLoomLibrary.make(form: form, methods: methods, select: select, addNew: addNew, addPaymentMethod: addPaymentMethod)
        }
        LoomScreenRegistry.register("payments.shippinginfo", bundle: .module) { context, arguments in
            guard let source = arguments.native("source", as: BotPaymentInvoiceSource.self),
                  let initial = arguments.native("initial", as: Value.self),
                  let result = arguments.native("result", as: PaymentsShippingInfoLoomLibrary.ValidationResult.self) else {
                return nil
            }
            return PaymentsShippingInfoLoomLibrary.make(context: context, source: source, initial: initial, result: result)
        }
        LoomScreenRegistry.register("payments.shippingmethod", bundle: .module)
    }
}
