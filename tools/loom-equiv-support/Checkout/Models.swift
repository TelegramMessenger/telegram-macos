import AppKit
import LoomCore
import LoomTelegram

struct BotPaymentForm {
    let invoice: BotPaymentInvoice
    var canSaveCredentials = false
    var passwordMissing = false
}
struct Peer { let displayTitle: String }
struct BotCheckoutPaymentMethod { let title: String }

struct FixtureInvoice {
    struct Photo {
        struct Dimensions { let size: CGSize }
        let dimensions: Dimensions?
    }
    let title: String
    let description: String
    let photo: Photo?
}

enum LoomMediaImages {
    static func name(_ key: String) -> String { "media:" + key }
}

protocol AccountContextProtocol: AnyObject {}
private final class FixtureContext: AccountContextProtocol {}

enum AppActions {
    enum Action { case paymentsFormatPhoneNumber }
    static func perform(_ action: Action, _ context: any AccountContextProtocol, _ number: String) -> String? { number }
}

struct LinkHooks {
    enum ParsingType { case Links }
    static let shared = Self()
    func globalLinkExecutor() -> Self { self }
    func resolveLink(_ value: Any) -> String? { value as? String }
    func detectLinks(_ text: NSMutableAttributedString, _ types: [ParsingType]) {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for match in detector?.matches(in: text.string, range: NSRange(location: 0, length: text.length)) ?? [] {
            let url = text.attributedSubstring(from: match.range).string
            text.addAttribute(.link, value: url, range: match.range)
        }
    }
}

extension NSFont {
    static func normal(_ size: CGFloat) -> NSFont { systemFont(ofSize: size) }
    static func medium(_ size: CGFloat) -> NSFont { systemFont(ofSize: size, weight: .medium) }
}

extension CGFloat {
    static let text: CGFloat = 13
}

public struct CheckoutSample {
    public var title = ""
    public var description = ""
    public var hasPhoto = false
    public var photoSize: CGSize?
    public var status = "ready"
    public var currency = "USD"
    public var merchant: String?
    public var prices: [BotPaymentPrice] = []
    public var suggestions: [Int64]?
    public var recurring: Bool?
    public var requested = BotPaymentInvoiceFields()
    public var info = BotPaymentRequestedInfo(name: nil, phone: nil, email: nil, shippingAddress: nil)
    public var shippingOptions: [String]?
    public var selectedShipping: String?
    public var method: String?
    public var webToken: (canSave: Bool, passwordMissing: Bool)?

    public init() {}

    public var preview: [String: Value] {
        let photo = hasPhoto ? FixtureInvoice.Photo(dimensions: photoSize.map(FixtureInvoice.Photo.Dimensions.init)) : nil
        return PaymentsCheckoutLoomLibrary.previewState(invoice: FixtureInvoice(title: title, description: description, photo: photo))
    }

    public func libraries() -> LoomLibraries {
        let context = FixtureContext()
        let library = LoomLibraries.standard.merged(with: PaymentsCheckoutLoomLibrary.presentationLibraries(context: context))
        let checkout = Checkout()
        library.implementSource("checkout.form") { _, _, update in
            if status == "ready" {
                checkout.form = BotPaymentForm(invoice: BotPaymentInvoice(isTest: false, requestedFields: requested, currency: currency, prices: prices,
                    tip: suggestions.map { .init(max: 9_999_999, suggested: $0) },
                    termsInfo: recurring.map { .init(termsUrl: "https://example.org/terms", isRecurrent: $0) }, subscriptionPeriod: nil))
                checkout.form?.canSaveCredentials = webToken?.canSave ?? false
                checkout.form?.passwordMissing = webToken?.passwordMissing ?? false
                checkout.info = info
                checkout.merchant = merchant.map(Peer.init)
                func option(_ title: String) -> BotPaymentShippingOption {
                    .init(id: title, title: title, prices: [.init(label: "Delivery", amount: 300)])
                }
                checkout.validatedInfo = .init(id: nil, shippingOptions: shippingOptions?.map(option))
                checkout.shipping = selectedShipping.map(option)
                checkout.method = method.map(BotCheckoutPaymentMethod.init)
                checkout.update = update
                checkout.publish()
            } else {
                update(["status": .string(status)])
            }
            return { _ = context }
        }
        if webToken != nil {
            library.implementAction("checkout.pickMethod") { args, call in
                guard let form = checkout.form else { return }
                checkout.setMethod(BotCheckoutPaymentMethod(title: "Web card"))
                checkout.offerSave(event: args[0].text, form: form, call: call)
            }
        }
        return library
    }

    public static func failure(_ error: SendBotPaymentFormError) -> [Value] {
        [.string("failed")] + Checkout.paymentError(error)
    }
}
