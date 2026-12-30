#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import AppAnalytics
import Foundation
import Localization
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

public final class CheckoutShippingRequest: LoomPageBackend {
    private let analytics: AnalyticsContext
    private let source: BotPaymentInvoiceSource
    private let initial: Value
    var response: (Int, BotPaymentRequestedInfo, BotPaymentValidatedFormInfo)?

    init(_ source: BotPaymentInvoiceSource, _ initial: Value, analytics: AnalyticsContext) {
        self.analytics = analytics
        self.source = source
        self.initial = initial
    }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        switch read.operation {
        case .requestedInfo: emit(LoomAppDataUpdate(initial))
        case .paymentCountries: emit(LoomAppDataUpdate(CheckoutCardProvider.billingCountries()))
        default: return nil
        }
        return {}
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .validatePayment(request) = write.fields else { return false }
        guard let id = request["id"]?.asInt, case let .record(fields)? = request["info"] else { call.fail("generic"); return true }
        let address = fields["address1"]?.asString.map { street in
            BotPaymentShippingAddress(streetLine1: street, streetLine2: fields["address2"]?.text ?? "", city: fields["city"]?.text ?? "", state: fields["region"]?.text ?? "",
                                      countryIso2: fields["country"]?.text ?? "", postCode: fields["postcode"]?.text ?? "")
        }
        let info = BotPaymentRequestedInfo(name: fields["name"]?.asString, phone: fields["phone"]?.asString, email: fields["email"]?.asString, shippingAddress: address)
        let signal = backend.engine.payments.validateBotPaymentForm(saveInfo: request["saveInfo"]?.isTruthy == true, source: source, formInfo: info)
        call.complete(analytics.preservingPresentation(signal), value: { [weak self] result in
            self?.response = (id, info, result)
            return .int(id)
        }, error: { error in
            switch error {
            case .shippingNotAvailable: return "shippingNotAvailable"
            case .addressStateInvalid: return "stateInvalid"
            case .addressPostcodeInvalid: return "postcodeInvalid"
            case .addressCityInvalid: return "cityInvalid"
            case .nameInvalid: return "nameInvalid"
            case .emailInvalid: return "emailInvalid"
            case .phoneInvalid: return "phoneInvalid"
            case .generic: return "generic"
            }
        })
        return true
    }
}

public final class CheckoutCardProvider: LoomPageBackend {
    private let publishableKey: String
    private let isTesting: Bool
    private let provider: PaymentProvider
    var configuration: () -> URLSessionConfiguration = { .ephemeral }

    init(_ publishableKey: String, _ isTesting: Bool, _ provider: PaymentProvider) {
        self.publishableKey = publishableKey
        self.isTesting = isTesting
        self.provider = provider
    }

    static func billingCountries(from bundle: Bundle = .main) -> Value {
        guard let url = bundle.url(forResource: "countries", withExtension: nil), let data = try? String(contentsOf: url, encoding: .utf8) else { return .list([]) }
        let locale = Locale(identifier: appCurrentLanguage.languageCode)
        let countries = data.split(whereSeparator: \.isNewline).compactMap { line -> Value? in
            let fields = line.split(separator: ";", omittingEmptySubsequences: false)
            guard fields.count >= 3 else { return nil }
            return .record(["id": .string(String(fields[1])), "title": .string(locale.localizedString(forRegionCode: String(fields[1])) ?? String(fields[2]))])
        }
        return .list(countries)
    }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation == .billing else { return nil }
        let countries = Self.billingCountries()
        let center = NotificationCenter.default
        let publish = {
            let date = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: Date())
            emit(LoomAppDataUpdate(["countries": countries, "month": .int(date.month ?? 0), "year": .int(date.year ?? 0)]))
        }
        let observers = [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { _ in publish() }
        }
        publish()
        return { observers.forEach { center.removeObserver($0) } }
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .tokenize(card) = write.fields else { return false }
        let analytics = call.ownerScreen?.analyticsContext ?? Analytics.shared.unresolvedContext()
        call.complete(analytics.preservingPresentation(tokenize(card)), value: { $0 }, error: Self.failure)
        return true
    }

    func tokenize(_ card: LoomRecord) -> Signal<Value, Error> {
        switch provider {
        case .stripe: return stripe(card)
        case let .smartglocal(endpoint): return smartGlocal(card, customTokenizeUrl: endpoint)
        }
    }

    static func failure(_ error: Error) -> Value {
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
        guard let url = URL(string: endpoint), url.scheme?.lowercased() == "https", let body = try? JSONSerialization.data(withJSONObject: payload) else {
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
