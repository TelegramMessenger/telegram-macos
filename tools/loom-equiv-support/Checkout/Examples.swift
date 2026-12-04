import CheckoutFixture
import Foundation
import LoomCore

func checkoutExamples() -> [ScreenExample] {
    let presentationFunctions: Set<String> = [
        "checkout.previewSpans", "checkout.linkRuns", "checkout.termsSpans", "checkout.markdownRuns",
        "checkout.tipRows", "checkout.tipLabelWidths"
    ]
    let observedSlots: Set<String> = ["payButton", "canClose", "phase", "accepted", "tip", "tipText", "methodToSave"]
    var cases: [ScreenExample] = []
    func add(_ name: String, _ sample: CheckoutSample, state: [String: Value] = [:], events: [String: [Value]] = ["primary": [], "close": []]) {
        cases.append(ScreenExample(name: name, state: sample.preview.merging(state) { _, new in new }, events: events,
                                   presentationFunctions: presentationFunctions, observedSlots: observedSlots) { _ in
            sample.libraries()
        })
    }
    var sample = CheckoutSample()
    for status in ["loading", "failed", "unknown", "ready"] {
        sample.status = status
        add(status, sample)
    }
    sample.title = "Invoice https://example.org/item"
    sample.description = "Details at https://example.org/help"
    sample.hasPhoto = true
    sample.prices = [.init(label: "Item", amount: 1250)]
    sample.suggestions = []
    sample.requested = [.name]
    add("one-missing-name-default-photo", sample)
    sample.requested = [.shippingAddress, .phone, .email, .name, .init(rawValue: 1 << 25)]
    sample.shippingOptions = []
    sample.recurring = false
    sample.suggestions = [200]
    sample.merchant = FixtureDomain.strings[2] + " **{merchant}** https://example.org"
    sample.photoSize = CGSize(width: 333, height: 71)
    add("all-missing-empty-options-one-tip", sample)
    sample.info = .init(name: FixtureDomain.strings[3], phone: "", email: "", shippingAddress:
        .init(streetLine1: FixtureDomain.strings[3], streetLine2: "", city: "City", state: "State", countryIso2: "US", postCode: "00000"))
    sample.merchant = FixtureDomain.strings[3] + " [a](b) {merchant}"
    sample.prices += [.init(label: "Item", amount: -250), .init(label: FixtureDomain.strings[2], amount: 1)]
    sample.currency = "UNKNOWN"
    sample.suggestions = [0, 125, 125, 12_345_678]
    sample.photoSize = CGSize(width: 37, height: 103)
    add("present-empty-strings-unselected-shipping", sample)
    sample.method = "Visa 4242"
    sample.selectedShipping = "Standard"
    sample.shippingOptions = ["Express", "Standard"]
    sample.recurring = true
    add("shipping-recurring-wrapped-duplicate-tips", sample, state: ["tip": 125])
    add("accepted", sample, state: ["accepted": true], events: ["primary": [], "saveMethod": [], "editTip": ["9999999999"]])
    sample.photoSize = .zero
    sample.currency = "JPY"
    sample.requested = [.init(rawValue: 1 << 25)]
    sample.suggestions = nil
    add("unknown-field-zero-photo", sample)
    sample = CheckoutSample()
    sample.prices = (1...128).map { .init(label: "Item \($0)", amount: Int64(37 * $0)) }
    sample.selectedShipping = "Standard"
    sample.shippingOptions = ["Express", "Standard"]
    add("128-invoice-lines-plus-shipping", sample)
    sample = CheckoutSample()
    for (canSave, passwordMissing) in FixtureDomain.product(FixtureDomain.booleans, FixtureDomain.booleans) {
        sample.webToken = (canSave, passwordMissing)
        add("web-token-save-\(canSave)-missing-password-\(passwordMissing)", sample)
    }
    sample.webToken = nil
    sample.method = "Card"
    let errors: [(String, SendBotPaymentFormError)] = [
        ("generic", .generic), ("precheckout", .precheckoutFailed), ("declined", .paymentFailed), ("paid", .alreadyPaid),
        ("sold-out", .starGiftOutOfStock), ("disallowed", .disallowedStarGift), ("limit", .starGiftUserLimit),
        ("server", .serverProvided(FixtureDomain.strings[3])), ("empty-server", .serverProvided(""))
    ]
    for (name, error) in errors {
        add(name, sample, state: ["phase": "submitting"], events: ["payment": CheckoutSample.failure(error)])
    }
    return cases
}
