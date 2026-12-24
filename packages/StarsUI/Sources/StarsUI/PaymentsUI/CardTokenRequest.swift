import Foundation
import PlatformServices
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum CardTokenRequest {
    enum Failure: Error { case invalidResponse }

    static let byteLimit = 65536

    static func send(_ request: URLRequest, configuration: URLSessionConfiguration = .ephemeral,
                     completion: @escaping (Result<Data, Error>) -> Void) -> URLSessionDataTask? {
        var body = Data(), handlers = PlatformSessionHandlers(), oversized = false
        configuration.urlCache = nil
        handlers.respond = { _ in true }
        handlers.receive = {
            oversized = oversized || body.count + $0.count > byteLimit
            if !oversized { body.append($0) }
            return !oversized
        }
        handlers.complete = { error in
            completion(oversized ? .failure(Failure.invalidResponse) : error.map(Result.failure) ?? .success(body))
        }
        guard let session = Platform.current.network.session(configuration, handlers: handlers) else {
            completion(.failure(Failure.invalidResponse))
            return nil
        }
        let task = session.dataTask(with: request)
        task.resume()
        session.finishTasksAndInvalidate()
        return task
    }
}

struct StripeCardToken: Equatable {
    let id, brand, last4: String

    static func request(fields: [String: String], publishableKey: String) -> URLRequest? {
        guard let url = URL(string: "https://api.stripe.com/v1/tokens") else { return nil }
        #if arch(arm64)
        let machine = "arm64"
        #else
        let machine = "x86_64"
        #endif
        let system = ProcessInfo.processInfo.operatingSystemVersionString
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = form(fields)
        request.setValue("{\"lang\":\"objective-c\",\"bindings_version\":\"9.1.0\",\"os_version\":\"\(system)\",\"type\":\"\(machine)\"}", forHTTPHeaderField: "X-Stripe-User-Agent")
        request.setValue("2015-10-12", forHTTPHeaderField: "Stripe-Version")
        request.setValue("Bearer " + publishableKey, forHTTPHeaderField: "Authorization")
        return request
    }

    static func form(_ fields: [String: String]) -> Data {
        Data(fields.sorted { $0.key < $1.key }.map { "card%5B\($0.key)%5D=\(escaped($0.value))" }.joined(separator: "&").utf8)
    }

    private static func escaped(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~/?")) ?? ""
    }

    static func parse(_ data: Data) throws -> StripeCardToken? {
        guard data.count <= CardTokenRequest.byteLimit, let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw failure("Error.Generic") }
        if let error = reply.error {
            guard let type = error.type, let message = error.message else { throw failure("Error.Generic") }
            switch type {
            case "api_error": throw failure("Error.Generic")
            case "invalid_request_error": throw failure(message)
            case "card_error": throw failure(error.code.flatMap { messages[$0] } ?? message)
            default: throw failure(nil)
            }
        }
        guard let id = reply.id, reply.livemode != nil, reply.created != nil,
              !id.isEmpty, id.utf8.allSatisfy({ $0 == 95 || $0 == 45 || 48...57 ~= $0 || 65...90 ~= $0 || 97...122 ~= $0 }) else { throw failure("Error.Generic") }
        guard let card = reply.card, card.id != nil, let brand = card.brand, let last4 = card.last4,
              card.exp_month != nil, card.exp_year != nil else { return nil }
        return StripeCardToken(id: id, brand: brands[brand.lowercased()] ?? "Unknown", last4: last4)
    }

    private static let brands = ["visa": "Visa", "american express": "American Express", "mastercard": "MasterCard", "discover": "Discover", "jcb": "JCB", "diners club": "Diners Club"]

    private static let messages = [
        "incorrect_number": "Your_cards_number_is_invalid",
        "invalid_number": "Your_cards_number_is_invalid",
        "invalid_expiry_month": "Your_cards_expiration_month_is_invalid",
        "invalid_expiry_year": "Your_cards_expiration_year_is_invalid",
        "invalid_cvc": "Your_cards_security_code_is_invalid",
        "incorrect_cvc": "Your_cards_security_code_is_invalid",
        "expired_card": "Your_card_has_expired",
        "card_declined": "Your_card_was_declined",
        "processing_error": "Error.Generic",
    ]

    private static func failure(_ message: String?) -> NSError {
        NSError(domain: "com.stripe.lib", code: 0, userInfo: message.map { [NSLocalizedDescriptionKey: $0] } ?? [:])
    }

    private struct Reply: Decodable {
        struct Failure: Decodable { let type, message, code: String? }
        struct Card: Decodable {
            let id, brand, last4: String?
            let exp_month, exp_year: Int?
        }

        let error: Failure?
        let id: String?
        let livemode: Bool?
        let created: Double?
        let card: Card?
    }
}
