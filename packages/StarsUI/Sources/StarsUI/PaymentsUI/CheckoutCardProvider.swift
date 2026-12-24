#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import AppAnalytics
import Foundation
import LoomCore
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
    var configuration: () -> URLSessionConfiguration = { .ephemeral }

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
        error is CardTokenRequest.Failure ? "failed" : ["message": .string(error.localizedDescription)]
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
        let number: (String) -> String = { String(UInt(card[$0]?.text ?? "") ?? 0) }
        let fields = [
            "number": card["number"]?.text ?? "", "cvc": card["cvc"]?.text ?? "",
            "exp_month": number("month"), "exp_year": number("year"),
            "name": card["name"]?.asString, "address_country": card["country"]?.asString, "address_zip": card["zip"]?.asString,
        ].compactMapValues { $0 }
        return token(StripeCardToken.request(fields: fields, publishableKey: publishableKey)) { data in
            guard let token = try StripeCardToken.parse(data) else { return .null }
            let details: Value = .record(["brand": .string(token.brand), "last4": .string(token.last4)])
            return ["details": details, "data": .string("{\"type\": \"card\", \"id\": \"\(token.id)\"}")]
        }
    }

    private func token(_ request: URLRequest?, parse: @escaping (Data) throws -> Value) -> Signal<Value, Error> {
        guard let request else { return .fail(CardTokenRequest.Failure.invalidResponse) }
        let configuration = configuration
        return Signal { subscriber in
            let task = CardTokenRequest.send(request, configuration: configuration()) { result in
                do {
                    subscriber.putNext(try parse(result.get()))
                    subscriber.putCompletion()
                } catch {
                    subscriber.putError(error)
                }
            }
            return ActionDisposable { task?.cancel() }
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
        guard let url = URL(string: endpoint), url.scheme == "https", let body = try? JSONSerialization.data(withJSONObject: payload) else {
            return .fail(CardTokenRequest.Failure.invalidResponse)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(publishableKey, forHTTPHeaderField: "X-PUBLIC-TOKEN")
        request.httpBody = body

        return token(request) { data in
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            guard let result = try? decoder.decode(SmartGlocalResponse.self, from: data).data,
                  let tokenData = try? JSONSerialization.data(withJSONObject: ["type": "card", "token": result.token]) else {
                throw CardTokenRequest.Failure.invalidResponse
            }
            let details: Value = .record(["brand": .string(result.info.cardType), "maskedNumber": .string(result.info.maskedCardNumber)])
            return ["details": details, "data": .string(String(decoding: tokenData, as: UTF8.self))]
        }
    }
}
