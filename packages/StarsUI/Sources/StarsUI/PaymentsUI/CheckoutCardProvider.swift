import AppAnalytics
import Foundation
import LoomCore
import StripeTokens
import SwiftSignalKit
import TelegramCore

public final class CheckoutShippingRequest {
    private let analytics: AnalyticsContext
    private let source: BotPaymentInvoiceSource
    private let initial: Value
    var response: (Int, BotPaymentRequestedInfo, BotPaymentValidatedFormInfo)?

    public typealias Validation = Signal<BotPaymentValidatedFormInfo, ValidateBotPaymentFormError>
    public var binding: (source: BotPaymentInvoiceSource, initial: Value, preserve: (Validation) -> Validation, validated: (Int, BotPaymentRequestedInfo, BotPaymentValidatedFormInfo) -> Void) {
        (source, initial, analytics.preservingPresentation, { [weak self] in self?.response = ($0, $1, $2) })
    }

    init(_ source: BotPaymentInvoiceSource, _ initial: Value, analytics: AnalyticsContext) {
        self.analytics = analytics
        self.source = source
        self.initial = initial
    }
}

public final class CheckoutCardProvider {
    private let publishableKey: String
    private let isTesting: Bool
    private let provider: PaymentProvider

    init(_ publishableKey: String, _ isTesting: Bool, _ provider: PaymentProvider) {
        self.publishableKey = publishableKey
        self.isTesting = isTesting
        self.provider = provider
    }

    public func tokenize(_ card: LoomRecord) -> Signal<Value, Error> {
        switch provider {
        case .stripe: return stripe(card)
        case let .smartglocal(endpoint): return smartGlocal(card, customTokenizeUrl: endpoint)
        }
    }

    public static func failure(_ error: Error) -> Value {
        error is ProviderError ? "failed" : ["message": .string(error.localizedDescription)]
    }

    private enum ProviderError: Error {
        case invalidResponse
    }

    private struct SmartGlocalResponse: Decodable {
        struct TokenData: Decodable {
            struct CardInfo: Decodable {
                let maskedCardNumber: String
                let cardType: String
            }

            let token: String
            let info: CardInfo
        }

        let data: TokenData
    }

    private func stripe(_ card: LoomRecord) -> Signal<Value, Error> {
        let month = UInt(card["month"]?.text ?? "") ?? 0
        let year = UInt(card["year"]?.text ?? "") ?? 0
        var fields = ["number": card["number"]?.text ?? "", "exp_month": String(month), "exp_year": String(year), "cvc": card["cvc"]?.text ?? ""]
        fields["name"] = card["name"]?.asString
        fields["address_country"] = card["country"]?.asString
        fields["address_zip"] = card["zip"]?.asString
        let request = StripeToken.request(publishableKey: publishableKey, card: fields)

        return Signal { subscriber in
            let task = URLSession.shared.dataTask(with: request) { data, response, error in
                do {
                    let token = try StripeToken(data: data, response: response, error: error)
                    if let card = token.card {
                        let details: Value = .record(["brand": .string(card.brand), "last4": .string(card.last4)])
                        subscriber.putNext(["details": details, "data": .string("{\"type\": \"card\", \"id\": \"\(token.id)\"}")])
                    } else {
                        subscriber.putNext(.null)
                    }
                    subscriber.putCompletion()
                } catch {
                    subscriber.putError(error)
                }
            }
            task.resume()
            return ActionDisposable { task.cancel() }
        }
    }

    private func smartGlocal(_ card: LoomRecord, customTokenizeUrl: String?) -> Signal<Value, Error> {
        let endpoint = customTokenizeUrl ?? (isTesting
            ? "https://tgb-playground.smart-glocal.com/cds/v1/tokenize/card"
            : "https://tgb.smart-glocal.com/cds/v1/tokenize/card")
        let payload = ["card": [
            "number": (card["number"]?.text ?? ""),
            "expiration_month": (card["month"]?.text ?? ""),
            "expiration_year": (card["year"]?.text ?? ""),
            "security_code": (card["cvc"]?.text ?? ""),
        ]]
        guard let url = URL(string: endpoint), let body = try? JSONSerialization.data(withJSONObject: payload) else {
            return .fail(ProviderError.invalidResponse)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(publishableKey, forHTTPHeaderField: "X-PUBLIC-TOKEN")
        request.httpBody = body

        return Signal { subscriber in
            let task = URLSession.shared.dataTask(with: request) { data, _, error in
                if let error {
                    subscriber.putError(error)
                    return
                }
                guard let data, data.count <= 65536 else {
                    subscriber.putError(ProviderError.invalidResponse)
                    return
                }
                do {
                    let decoder = JSONDecoder()
                    decoder.keyDecodingStrategy = .convertFromSnakeCase
                    let result = try decoder.decode(SmartGlocalResponse.self, from: data).data
                    let details: Value = .record([
                        "brand": .string(result.info.cardType),
                        "maskedNumber": .string(result.info.maskedCardNumber),
                    ])
                    let tokenData = try JSONSerialization.data(withJSONObject: ["type": "card", "token": result.token])
                    subscriber.putNext(["details": details, "data": .string(String(decoding: tokenData, as: UTF8.self))])
                    subscriber.putCompletion()
                } catch {
                    subscriber.putError(ProviderError.invalidResponse)
                }
            }
            task.resume()
            return ActionDisposable { task.cancel() }
        }
    }
}
