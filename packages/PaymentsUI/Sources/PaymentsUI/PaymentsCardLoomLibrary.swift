import Cocoa
import AppAnalytics
import InputDataUI
import LoomCore
import LoomTelegram
import Stripe
import SwiftSignalKit
import TelegramContext
import TGUIKit

enum PaymentsCardLoomLibrary {
    private final class Request {
        let disposable = MetaDisposable()

        deinit {
            disposable.dispose()
        }
    }

    private struct CardToken {
        let details: Value
        let data: String

        var value: Value {
            .record(["details": details, "data": .string(data)])
        }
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

    private enum TokenizationError: Error {
        case invalidResponse
    }

    static func make(context: any AccountContextProtocol, publishableKey: String, isTesting: Bool, provider: PaymentProvider) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.paymentCard])
        let request = Request()

        libraries.implementSource("paymentCard.formData") { _, _, update in
            let countries = billingCountries()
            let publish = {
                let date = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: Date())
                update(.record(["countries": countries, "month": .int(date.month ?? 0), "year": .int(date.year ?? 0)]))
            }
            let center = NotificationCenter.default
            let day = center.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { _ in publish() }
            let zone = center.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { _ in publish() }
            publish()
            return {
                center.removeObserver(day)
                center.removeObserver(zone)
            }
        }
        libraries.implementAction("paymentCard.pickCountry", pickCountry(context: context))
        libraries.implementAction("paymentCard.tokenize") { [weak context] args, call in
            guard let view = call.origin as? NSView,
                  let screen = LoomScreenController.owner(of: view),
                  let window = (view.window as? Window) ?? context?.window else {
                call.send(args[0].text, [args[1], .null, .null, .bool(false)])
                return
            }
            let event = args[0].text
            let id = args[1]
            let card = args[2]
            let token: Signal<CardToken?, Error>
            switch provider {
            case .stripe:
                token = tokenizeStripe(card, publishableKey: publishableKey)
            case let .smartglocal(customTokenizeUrl):
                token = tokenizeSmartGlocal(card, publishableKey: publishableKey, isTesting: isTesting, customTokenizeUrl: customTokenizeUrl)
            }

            let analytics = screen.analyticsContext ?? Analytics.shared.unresolvedContext()
            let presentation = analytics.beginPresentation()
            defer { presentation.end() }
            let cancellable = token |> deliverOnMainQueue |> afterDisposed {
                call.send(event, [id, .null, .null, .bool(true)])
            }
            let progress = showModalProgress(signal: cancellable, for: window)
            request.disposable.set(analytics.preservingPresentation(progress).start(next: { [weak view] token in
                guard view?.window != nil else { return }
                call.send(event, [id, token?.value ?? .null, .null, .bool(false)])
            }, error: { [weak view] error in
                guard view?.window != nil else { return }
                if error is TokenizationError {
                    call.send(event, [id, .null, .null, .bool(false)])
                    return
                }
                let message = error.localizedDescription
                let number = card["number"].text
                let cvc = card["cvc"].text
                let digits = String(message.filter { $0.isASCII && $0.isNumber })
                let containsCardData = (!number.isEmpty && digits.contains(number)) || (!cvc.isEmpty && message.contains(cvc))
                call.send(event, [id, .null, containsCardData ? .null : .string(message), .bool(false)])
            }))
        }
        libraries.implementAction("paymentCard.cancel") { _, _ in
            request.disposable.set(nil)
        }
        return libraries
    }

    static func method(_ result: Value) -> BotCheckoutPaymentMethod? {
        guard let title = result["title"].asString, let data = result["data"].asString else { return nil }
        return .webToken(BotCheckoutPaymentWebToken(title: title, data: data, saveOnServer: result["saveOnServer"].isTruthy))
    }

    static func pickCountry(context: any AccountContextProtocol) -> ([Value], LoomCall) -> Void {
        return { [weak context] args, call in
            guard let view = call.origin as? NSView, let window = (view.window as? Window) ?? context?.window,
                  let values = args[3].asList else { return }
            let event = args[0].text
            let selected = args[2].text
            let countries = values.map { item in
                ValuesSelectorValue(localized: item["title"].text, value: item["id"].text)
            }
            if let selector = ValuesSelectorModalController(values: countries, selected: countries.first(where: { $0.value == selected }), title: args[1].text, onComplete: { country in
                call.send(event, [.string(country.value)])
            }) {
                showModal(with: selector, for: window)
            }
        }
    }

    static func billingCountries() -> Value {
        guard let url = Bundle.main.url(forResource: "countries", withExtension: nil),
              let data = try? String(contentsOf: url, encoding: .utf8) else { return .list([]) }
        let countries = data.split(whereSeparator: \.isNewline).compactMap { line -> Value? in
            let fields = line.split(separator: ";", omittingEmptySubsequences: false)
            guard fields.count >= 3 else { return nil }
            return .record(["id": .string(String(fields[1])), "title": .string(String(fields[2]))])
        }
        return .list(countries)
    }

    private static func tokenizeStripe(_ card: Value, publishableKey: String) -> Signal<CardToken?, Error> {
        let configuration = STPPaymentConfiguration.shared().copy() as! STPPaymentConfiguration
        configuration.smsAutofillDisabled = true
        configuration.publishableKey = publishableKey
        configuration.appleMerchantIdentifier = "merchant.ph.telegra.Telegraph"
        let apiClient = STPAPIClient(configuration: configuration)
        let params = STPCardParams()
        params.number = card["number"].text
        params.expMonth = UInt(card["month"].text) ?? 0
        params.expYear = UInt(card["year"].text) ?? 0
        params.cvc = card["cvc"].text
        params.name = card["name"].asString
        params.addressCountry = card["country"].asString
        params.addressZip = card["zip"].asString

        return Signal { subscriber in
            apiClient.createToken(withCard: params, completion: { token, error in
                if let error {
                    subscriber.putError(error)
                    return
                }
                if let token, let card = token.card {
                    let brand = STPAPIClient.string(with: card.brand)
                    let details: Value = .record(["brand": .string(brand), "last4": .string(card.last4())])
                    subscriber.putNext(CardToken(details: details, data: "{\"type\": \"card\", \"id\": \"\(token.tokenId)\"}"))
                } else {
                    subscriber.putNext(nil)
                }
                subscriber.putCompletion()
            })
            return ActionDisposable {
                _ = apiClient.publishableKey
            }
        }
    }

    private static func tokenizeSmartGlocal(_ card: Value, publishableKey: String, isTesting: Bool, customTokenizeUrl: String?) -> Signal<CardToken?, Error> {
        let endpoint = customTokenizeUrl ?? (isTesting
            ? "https://tgb-playground.smart-glocal.com/cds/v1/tokenize/card"
            : "https://tgb.smart-glocal.com/cds/v1/tokenize/card")
        let payload = ["card": [
            "number": card["number"].text,
            "expiration_month": card["month"].text,
            "expiration_year": card["year"].text,
            "security_code": card["cvc"].text,
        ]]
        guard let url = URL(string: endpoint), let body = try? JSONSerialization.data(withJSONObject: payload) else {
            return .fail(TokenizationError.invalidResponse)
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
                guard let data else {
                    subscriber.putError(TokenizationError.invalidResponse)
                    return
                }
                do {
                    let decoder = JSONDecoder()
                    decoder.keyDecodingStrategy = .convertFromSnakeCase
                    let result = try decoder.decode(SmartGlocalResponse.self, from: data).data
                    let maskedNumber = result.info.maskedCardNumber
                    let details: Value = .record([
                        "brand": .string(result.info.cardType),
                        "maskedNumber": .string(maskedNumber),
                        "numericSuffix": .bool(maskedNumber.suffix(4).allSatisfy(\.isNumber)),
                    ])
                    let tokenData = try JSONSerialization.data(withJSONObject: ["type": "card", "token": result.token])
                    subscriber.putNext(CardToken(details: details, data: String(decoding: tokenData, as: UTF8.self)))
                    subscriber.putCompletion()
                } catch {
                    subscriber.putError(TokenizationError.invalidResponse)
                }
            }
            task.resume()
            return ActionDisposable { task.cancel() }
        }
    }
}

private extension Value {
    subscript(key: String) -> Value {
        if case let .record(fields) = self {
            return fields[key] ?? .null
        }
        return .null
    }
}
