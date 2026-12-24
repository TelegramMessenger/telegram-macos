import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct StripeToken: Equatable {
    public let id: String
    public let card: Card?

    public struct Card: Equatable {
        public let brand, last4: String
    }

    public static func request(publishableKey: String, card: [String: String]) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://api.stripe.com/v1/tokens")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + publishableKey, forHTTPHeaderField: "Authorization")
        request.setValue("2015-10-12", forHTTPHeaderField: "Stripe-Version")
        request.setValue(clientDetails, forHTTPHeaderField: "X-Stripe-User-Agent")
        request.httpBody = Data(card.sorted { $0.key < $1.key }.map { escaped("card[\($0.key)]") + "=" + escaped($0.value) }.joined(separator: "&").utf8)
        return request
    }

    public init(data: Data?, response: URLResponse?, error: Error?) throws {
        let answer = data.flatMap { $0.count > 65_536 ? nil : (try? JSONSerialization.jsonObject(with: $0)) } as? [String: Any]
        if let failure = answer?["error"] { throw Self.failure(failure as? [String: Any] ?? [:]) }
        if let error { throw error }
        guard response is HTTPURLResponse, let answer, let id = answer["id"] as? String, Self.has(["livemode", "created"], in: answer) else {
            throw Self.unexpected
        }
        self.id = id
        card = (answer["card"] as? [String: Any]).flatMap { card in
            guard Self.has(["id", "exp_month", "exp_year"], in: card), let brand = card["brand"] as? String, let last4 = card["last4"] as? String else { return nil }
            return Card(brand: Self.brands[brand.lowercased()] ?? "Unknown", last4: last4)
        }
    }

    private static let brands = [
        "visa": "Visa", "american express": "American Express", "mastercard": "MasterCard",
        "discover": "Discover", "jcb": "JCB", "diners club": "Diners Club",
    ]

    private static let cardErrors = [
        "incorrect_number": "Your_cards_number_is_invalid", "invalid_number": "Your_cards_number_is_invalid",
        "invalid_expiry_month": "Your_cards_expiration_month_is_invalid", "invalid_expiry_year": "Your_cards_expiration_year_is_invalid",
        "invalid_cvc": "Your_cards_security_code_is_invalid", "incorrect_cvc": "Your_cards_security_code_is_invalid",
        "expired_card": "Your_card_has_expired", "card_declined": "Your_card_was_declined", "processing_error": "Error.Generic",
    ]

    private static let unexpected = error(60, "Error.Generic")

    private static func failure(_ details: [String: Any]) -> Error {
        guard let message = details["message"] as? String, let type = details["type"] as? String else { return unexpected }
        switch type {
        case "api_error": return unexpected
        case "invalid_request_error": return error(50, message)
        case "card_error": return error(70, (details["code"] as? String).flatMap { cardErrors[$0] } ?? message)
        default: return error(0, nil)
        }
    }

    private static func error(_ code: Int, _ message: String?) -> Error {
        NSError(domain: "com.stripe.lib", code: code, userInfo: message.map { [NSLocalizedDescriptionKey: $0] })
    }

    private static func has(_ keys: [String], in fields: [String: Any]) -> Bool {
        keys.allSatisfy { fields[$0].map { !($0 is NSNull) } ?? false }
    }

    private static let unescaped = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~/?")

    private static func escaped(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unescaped) ?? ""
    }

    private static let clientDetails: String = {
        #if arch(arm64)
        let machine = "arm64"
        #else
        let machine = "x86_64"
        #endif
        let details = ["lang": "objective-c", "bindings_version": "9.1.0", "os_version": ProcessInfo.processInfo.operatingSystemVersionString, "type": machine]
        return (try? JSONSerialization.data(withJSONObject: details, options: .sortedKeys)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }()
}
