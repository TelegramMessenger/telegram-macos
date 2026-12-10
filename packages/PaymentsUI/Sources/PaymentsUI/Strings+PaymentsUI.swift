import Foundation
import Localization

enum L {
    enum checkout {
        static var _2FAText: String { Localization.translate(key: "Checkout.2FA.Text", hash: 0x4c328f5ddbed749c) }
        static var email: String { Localization.translate(key: "Checkout.Email", hash: 0x5b2d91ce3da8c023) }
        static var errorGeneric: String { Localization.translate(key: "Checkout.ErrorGeneric", hash: 0xae83b39dabb06db7) }
        static var errorInvoiceAlreadyPaid: String { Localization.translate(key: "Checkout.ErrorInvoiceAlreadyPaid", hash: 0xc58701b7c88a091c) }
        static var errorPaymentFailed: String { Localization.translate(key: "Checkout.ErrorPaymentFailed", hash: 0x50a4238577427f0f) }
        static var errorPrecheckoutFailed: String { Localization.translate(key: "Checkout.ErrorPrecheckoutFailed", hash: 0xcc78bec02ca2b541) }
        static var name: String { Localization.translate(key: "Checkout.Name", hash: 0xf3e4e9e3fb648f02) }
        static var newCardCardholderNamePlaceholder: String { Localization.translate(key: "Checkout.NewCard.CardholderNamePlaceholder", hash: 0x1e112a0d96cb136a) }
        static var newCardCardholderNameTitle: String { Localization.translate(key: "Checkout.NewCard.CardholderNameTitle", hash: 0x9cd6e05203f2d85e) }
        static var newCardPaymentCard: String { Localization.translate(key: "Checkout.NewCard.PaymentCard", hash: 0xb552fec4506ab79f) }
        static var newCardPostcodePlaceholder: String { Localization.translate(key: "Checkout.NewCard.PostcodePlaceholder", hash: 0x2c344d7878da01be) }
        static var newCardPostcodeTitle: String { Localization.translate(key: "Checkout.NewCard.PostcodeTitle", hash: 0xf52853e6d28aaeda) }
        static var newCardSaveInfoHelp: String { Localization.translate(key: "Checkout.NewCard.SaveInfoHelp", hash: 0x4af45d96d843ebbb) }
        static var newCardTitle: String { Localization.translate(key: "Checkout.NewCard.Title", hash: 0x2be8015a84757048) }
        static func passwordEntryText(_ p1: String) -> String { Localization.translate(key: "Checkout.PasswordEntry.Text", hash: 0xbf587a8ffe5f1562, [p1]) }
        static var passwordEntryTitle: String { Localization.translate(key: "Checkout.PasswordEntry.Title", hash: 0x7be82f417d0a6e03) }
        static var payNone: String { Localization.translate(key: "Checkout.PayNone", hash: 0x9b29d8f7cc42c46e) }
        static func payPrice(_ p1: String) -> String { Localization.translate(key: "Checkout.PayPrice", hash: 0x1018189cf0f2d1c2, [p1]) }
        static var paymentMethod: String { Localization.translate(key: "Checkout.PaymentMethod", hash: 0xc908d798e4d9c205) }
        static var paymentMethodNew: String { Localization.translate(key: "Checkout.PaymentMethod.New", hash: 0xfe31f152c558b981) }
        static var paymentMethodTitle: String { Localization.translate(key: "Checkout.PaymentMethod.Title", hash: 0x92eb10ae54edf7e7) }
        static var phone: String { Localization.translate(key: "Checkout.Phone", hash: 0x4df69700b1a440a9) }
        static var receiptTitle: String { Localization.translate(key: "Checkout.Receipt.Title", hash: 0xa43d665e1ce925b5) }
        static var shippingAddress: String { Localization.translate(key: "Checkout.ShippingAddress", hash: 0x12f0f4fcf8286897) }
        static var shippingMethod: String { Localization.translate(key: "Checkout.ShippingMethod", hash: 0x30792633b1e67ce3) }
        static var title: String { Localization.translate(key: "Checkout.Title", hash: 0xc645ae5cec07cd0d) }
        static var totalAmount: String { Localization.translate(key: "Checkout.TotalAmount", hash: 0xb0766c15bc76baca) }
    }

    enum checkoutInfo {
        static var receiverInfoEmail: String { Localization.translate(key: "CheckoutInfo.ReceiverInfoEmail", hash: 0x0ea04355061a516e) }
        static var receiverInfoEmailPlaceholder: String { Localization.translate(key: "CheckoutInfo.ReceiverInfoEmailPlaceholder", hash: 0x25303396c91f2b48) }
        static var receiverInfoName: String { Localization.translate(key: "CheckoutInfo.ReceiverInfoName", hash: 0x9a0de59e2c9c553e) }
        static var receiverInfoNamePlaceholder: String { Localization.translate(key: "CheckoutInfo.ReceiverInfoNamePlaceholder", hash: 0x440ef7d663ce93fc) }
        static var receiverInfoPhone: String { Localization.translate(key: "CheckoutInfo.ReceiverInfoPhone", hash: 0xd6a28d71d5a7a203) }
        static var receiverInfoTitle: String { Localization.translate(key: "CheckoutInfo.ReceiverInfoTitle", hash: 0x9bd090118dd51103) }
        static var saveInfo: String { Localization.translate(key: "CheckoutInfo.SaveInfo", hash: 0xc9beb3f9da171a1e) }
        static var saveInfoHelp: String { Localization.translate(key: "CheckoutInfo.SaveInfoHelp", hash: 0x5ff644fd20ef7275) }
        static var shippingInfoAddress1: String { Localization.translate(key: "CheckoutInfo.ShippingInfoAddress1", hash: 0xcca4643305dbd208) }
        static var shippingInfoAddress1Placeholder: String { Localization.translate(key: "CheckoutInfo.ShippingInfoAddress1Placeholder", hash: 0xb606f3ca09d5e0bd) }
        static var shippingInfoAddress2: String { Localization.translate(key: "CheckoutInfo.ShippingInfoAddress2", hash: 0xa3b2d8d329f1ccae) }
        static var shippingInfoAddress2Placeholder: String { Localization.translate(key: "CheckoutInfo.ShippingInfoAddress2Placeholder", hash: 0x61c36dc1c5d0e2cc) }
        static var shippingInfoCity: String { Localization.translate(key: "CheckoutInfo.ShippingInfoCity", hash: 0x96a3da9432d767f7) }
        static var shippingInfoCityPlaceholder: String { Localization.translate(key: "CheckoutInfo.ShippingInfoCityPlaceholder", hash: 0xb524abf3928919b0) }
        static var shippingInfoCountry: String { Localization.translate(key: "CheckoutInfo.ShippingInfoCountry", hash: 0xe975491b7184f3b8) }
        static var shippingInfoCountryPlaceholder: String { Localization.translate(key: "CheckoutInfo.ShippingInfoCountryPlaceholder", hash: 0xa228ca59b22c7881) }
        static var shippingInfoPostcode: String { Localization.translate(key: "CheckoutInfo.ShippingInfoPostcode", hash: 0x21c62c7c1732944f) }
        static var shippingInfoPostcodePlaceholder: String { Localization.translate(key: "CheckoutInfo.ShippingInfoPostcodePlaceholder", hash: 0xd97ecd4c5ea6253d) }
        static var shippingInfoState: String { Localization.translate(key: "CheckoutInfo.ShippingInfoState", hash: 0x4a3917974c79d0ca) }
        static var shippingInfoStatePlaceholder: String { Localization.translate(key: "CheckoutInfo.ShippingInfoStatePlaceholder", hash: 0x5bb9f41cd683bf31) }
        static var shippingInfoTitle: String { Localization.translate(key: "CheckoutInfo.ShippingInfoTitle", hash: 0x202ca302089786a2) }
        static var title: String { Localization.translate(key: "CheckoutInfo.Title", hash: 0x164ac09ca1e94d1b) }
    }

    enum gift {
        static var optionsGiftBuyLimitReached: String { Localization.translate(key: "Gift.Options.Gift.BuyLimitReached", hash: 0xad821925a9ad8fe7) }
        static var sendDisallowError: String { Localization.translate(key: "Gift.Send.Disallow.Error", hash: 0x79a21fcec4a0ad55) }
        static var soldOutError: String { Localization.translate(key: "Gift.SoldOut.Error", hash: 0x8fbba32b7282abd3) }
    }

    enum inApp {
        static var linksOpenLink: String { Localization.translate(key: "InApp.Links.OpenLink", hash: 0x78e2a747e716508c) }
        static var linksOpenLinkTitle: String { Localization.translate(key: "InApp.Links.OpenLinkTitle", hash: 0xeb10e8cc5797b9c2) }
    }

    enum lockdown {
        static var blockedLinks: String { Localization.translate(key: "Lockdown.Blocked.Links", hash: 0xeb51c22cd5b85241) }
        static var blockedPayments: String { Localization.translate(key: "Lockdown.Blocked.Payments", hash: 0x67c770254981dc53) }
    }

    enum modal {
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
        static var done: String { Localization.translate(key: "Modal.Done", hash: 0xfe2c5945525e8101) }
        static var notNow: String { Localization.translate(key: "Modal.NotNow", hash: 0x751d5efe53ca3e9c) }
        static var yes: String { Localization.translate(key: "Modal.Yes", hash: 0xadcb56e3dab8a06a) }
    }

    enum payments {
        static func paid(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Payments.Paid", hash: 0xba57b9668a97756d, [p1, p2]) }
        static var receiptTip: String { Localization.translate(key: "Payments.Receipt.Tip", hash: 0x266179c1c9a98b74) }
        static var tipLabel: String { Localization.translate(key: "Payments.TipLabel", hash: 0xf68b017fc602d079) }
        static var warninTitle: String { Localization.translate(key: "Payments.WarninTitle", hash: 0x7595a17237ec0fcc) }
        static func warningText(_ p1: String, _ p2: String, _ p3: String, _ p4: String) -> String { Localization.translate(key: "Payments.WarningText", hash: 0x8326be0ce99c8014, [p1, p2, p3, p4]) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }
}
