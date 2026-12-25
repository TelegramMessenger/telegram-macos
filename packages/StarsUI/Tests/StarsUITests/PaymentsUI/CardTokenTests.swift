import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import LoomCore
import PlatformServices
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import StarsUI

final class CardTokenTests: XCTestCase {
    final class Site: URLProtocol {
        static var reply = "", moved = false, requests: [URLRequest] = [], bodies: [String] = []

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let url = request.url, let client else { return }
            Self.requests.append(request)
            var body = Data(), buffer = [UInt8](repeating: 0, count: 4096)
            if let stream = request.httpBodyStream {
                stream.open()
                while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(contentsOf: buffer[..<count]) }
                stream.close()
            }
            Self.bodies.append(String(decoding: request.httpBody ?? body, as: UTF8.self))
            if Self.moved, let target = URL(string: "https://elsewhere.test/v1/tokens"),
               let response = HTTPURLResponse(url: url, statusCode: 307, httpVersion: nil, headerFields: ["Location": target.absoluteString]) {
                client.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
            }
            if let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) {
                client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            }
            client.urlProtocol(self, didLoad: Data(Self.reply.utf8))
            client.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    private static let token = #"{"id":"tok_1Abc","livemode":false,"created":1766500000,"card":{"id":"card_1","brand":"American Express","last4":"0005","exp_month":12,"exp_year":2030}}"#
    private let card = LoomRecord(["number": "4242424242424242", "month": "03", "year": "30", "cvc": "123",
                                   "name": "Zoë O'Neil & Söhne + 100% [a]:#@!$()*,;=/?~", "country": "US", "zip": "SW1A 1AA"])

    override func setUp() {
        super.setUp()
        if let session = Platform.current.network.session(.ephemeral, handlers: PlatformSessionHandlers()) {
            session.invalidateAndCancel()
        } else {
            let previous = Platform.current
            Platform.install(Platform.headless(network: SessionNetwork()))
            addTeardownBlock { Platform.install(previous) }
        }
        (Site.reply, Site.moved, Site.requests, Site.bodies) = (Self.token, false, [], [])
    }

    func tokenize(_ provider: PaymentProvider = .stripe, card: LoomRecord? = nil) -> Value? {
        let checkout = CheckoutCardProvider("pk_live_1", false, provider)
        checkout.configuration = {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [Site.self]
            return configuration
        }
        let done = expectation(description: "token")
        var result: Value?
        let disposable = checkout.tokenize(card ?? self.card).start(next: { result = $0; done.fulfill() },
                                                                    error: { result = ["error": CheckoutCardProvider.failure($0)]; done.fulfill() })
        defer { disposable.dispose() }
        wait(for: [done], timeout: 10)
        return result
    }

    func record(_ value: Value?) -> LoomRecord? {
        guard case let .record(record)? = value else { return nil }
        return record
    }

    func testTheRequestKeepsTheBytesOfTheObjectiveCClient() throws {
        XCTAssertEqual(tokenize(), ["details": .record(["brand": "American Express", "last4": "0005"]), "data": #"{"type": "card", "id": "tok_1Abc"}"#])
        XCTAssertEqual(Site.bodies, ["card%5Baddress_country%5D=US&card%5Baddress_zip%5D=SW1A%201AA&card%5Bcvc%5D=123&card%5Bexp_month%5D=3&card%5Bexp_year%5D=30&card%5Bname%5D=Zo%C3%AB%20O%27Neil%20%26%20S%C3%B6hne%20%2B%20100%25%20%5Ba%5D%3A%23%40%21%24%28%29%2A%2C%3B%3D/?~&card%5Bnumber%5D=4242424242424242"])
        let request = try XCTUnwrap(Site.requests.first), headers = try XCTUnwrap(request.allHTTPHeaderFields)
        XCTAssertEqual(request.url?.absoluteString, "https://api.stripe.com/v1/tokens")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(headers["Authorization"], "Bearer pk_live_1")
        XCTAssertEqual(headers["Stripe-Version"], "2015-10-12")
        let agent = try XCTUnwrap(headers["X-Stripe-User-Agent"])
        let system = ProcessInfo.processInfo.operatingSystemVersionString
        XCTAssertTrue(agent.hasPrefix(#"{"lang":"objective-c","bindings_version":"9.1.0","os_version":""# + system + "\""), agent)
        XCTAssertTrue(["\"type\":\"arm64\"}", "\"type\":\"x86_64\"}"].contains(where: agent.hasSuffix), agent)
        XCTAssertEqual(Set(headers.keys).subtracting(["Content-Length"]), ["Authorization", "Stripe-Version", "X-Stripe-User-Agent"])
    }

    func testMissingFieldsAreLeftOutAndEmptyOnesAreSent() {
        _ = tokenize(card: LoomRecord(["number": "42", "month": "", "year": "", "cvc": "", "name": ""]))
        XCTAssertEqual(Site.bodies, ["card%5Bcvc%5D=&card%5Bexp_month%5D=0&card%5Bexp_year%5D=0&card%5Bname%5D=&card%5Bnumber%5D=42"])
    }

    func testAnOversizedReplyIsRefused() {
        Site.reply = Self.token + String(repeating: " ", count: CardTokenRequest.byteLimit)
        XCTAssertEqual(tokenize(), ["error": "failed"])
    }

    func testRepliesMatchTheObjectiveCClient() throws {
        func outcome(_ reply: String) -> String {
            do { return try StripeCardToken.parse(Data(reply.utf8)).map { "\($0.id)|\($0.brand)|\($0.last4)" } ?? "nil" } catch { return error.localizedDescription }
        }
        let failure: (String, String) -> String = { #"{"error":{"type":"\#($0)","message":"Provider text","code":"\#($1)"}}"# }
        let expected = [
            (Self.token, "tok_1Abc|American Express|0005"),
            (Self.token.replacingOccurrences(of: "American Express", with: "Mastercard"), "tok_1Abc|MasterCard|0005"),
            (Self.token.replacingOccurrences(of: "American Express", with: "UnionPay"), "tok_1Abc|Unknown|0005"),
            ("", "Error.Generic"), ("x", "Error.Generic"), ("{}", "Error.Generic"), (#"{"error":{}}"#, "Error.Generic"),
            (#"{"id":"tok_1","livemode":true,"created":1}"#, "nil"),
            (#"{"id":"tok_1","livemode":true,"created":1,"card":{"id":"c","last4":"1"}}"#, "nil"),
            (#"{"id":"tok\"1","livemode":true,"created":1}"#, "Error.Generic"),
            (failure("api_error", "x"), "Error.Generic"),
            (failure("invalid_request_error", "x"), "Provider text"),
            (failure("card_error", "x"), "Provider text"),
            (failure("card_error", "incorrect_number"), "Your_cards_number_is_invalid"),
            (failure("card_error", "invalid_expiry_month"), "Your_cards_expiration_month_is_invalid"),
            (failure("card_error", "invalid_expiry_year"), "Your_cards_expiration_year_is_invalid"),
            (failure("card_error", "incorrect_cvc"), "Your_cards_security_code_is_invalid"),
            (failure("card_error", "expired_card"), "Your_card_has_expired"),
            (failure("card_error", "card_declined"), "Your_card_was_declined"),
            (failure("card_error", "processing_error"), "Error.Generic"),
        ]
        for (reply, text) in expected { XCTAssertEqual(outcome(reply), text, reply) }
        XCTAssertTrue(outcome(failure("authentication_error", "x")).contains("com.stripe.lib"))
    }

    func testSmartGlocalKeepsItsRequestAndReply() throws {
        Site.reply = #"{"data":{"token":"t/1","info":{"masked_card_number":"4242 **** 4242","card_type":"visa"}}}"#
        let result = try XCTUnwrap(record(tokenize(.smartglocal("https://pay.test/card"))))
        XCTAssertEqual(result["details"], .record(["brand": "visa", "maskedNumber": "4242 **** 4242"]))
        let data = try JSONSerialization.jsonObject(with: Data(try XCTUnwrap(result["data"]?.asString).utf8)) as? [String: String]
        XCTAssertEqual(data, ["type": "card", "token": "t/1"])
        let request = try XCTUnwrap(Site.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://pay.test/card")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-PUBLIC-TOKEN"), "pk_live_1")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let sent = try JSONSerialization.jsonObject(with: Data(try XCTUnwrap(Site.bodies.first).utf8)) as? [String: [String: String]]
        XCTAssertEqual(sent, ["card": ["number": "4242424242424242", "expiration_month": "03", "expiration_year": "30", "security_code": "123"]])
    }
}

private final class SessionNetwork: PlatformNetwork {
    func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation {
        PlatformBlockObservation {}
    }

    func session(_ configuration: URLSessionConfiguration, handlers: PlatformSessionHandlers) -> URLSession? {
        URLSession(configuration: configuration, delegate: SessionDelegate(handlers), delegateQueue: .main)
    }
}

private final class SessionDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let handlers: PlatformSessionHandlers

    init(_ handlers: PlatformSessionHandlers) { self.handlers = handlers }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(handlers.redirect(request))
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        completionHandler(handlers.respond(response) ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if !handlers.receive(data) { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) { handlers.complete(error) }
}
