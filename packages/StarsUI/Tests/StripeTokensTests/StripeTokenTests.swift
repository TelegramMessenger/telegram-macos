import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StripeTokens
import XCTest

final class StripeTokenTests: XCTestCase {
    private let card = ["id": "card_1", "last4": "4242", "brand": "Visa", "exp_month": "12", "exp_year": "2030"]

    func testRequestCarriesTheKeyAndTheSortedEscapedFields() throws {
        let request = StripeToken.request(publishableKey: "pk_test_1", card: [
            "number": "4242424242424242", "exp_month": "1", "exp_year": "30", "cvc": "123",
            "name": "ÅSA O'NEIL + 100%&=/? 👴🏻\n\u{0}", "address_country": "SE", "address_zip": "",
        ])
        XCTAssertEqual(request.url?.absoluteString, "https://api.stripe.com/v1/tokens")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer pk_test_1")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Stripe-Version"), "2015-10-12")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded")
        let details = try JSONDecoder().decode([String: String].self, from: Data(XCTUnwrap(request.value(forHTTPHeaderField: "X-Stripe-User-Agent")).utf8))
        XCTAssertEqual(details.keys.sorted(), ["bindings_version", "lang", "os_version", "type"])
        XCTAssertEqual(details["bindings_version"], "9.1.0")
        XCTAssertEqual(String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self), [
            "card%5Baddress_country%5D=SE", "card%5Baddress_zip%5D=", "card%5Bcvc%5D=123", "card%5Bexp_month%5D=1", "card%5Bexp_year%5D=30",
            "card%5Bname%5D=%C3%85SA%20O%27NEIL%20%2B%20100%25%26%3D/?%20%F0%9F%91%B4%F0%9F%8F%BB%0A%00", "card%5Bnumber%5D=4242424242424242",
        ].joined(separator: "&"))
    }

    func testAnswerBecomesATokenWithTheDisplayedBrand() throws {
        for (brand, shown) in [("Visa", "Visa"), ("american express", "American Express"), ("MasterCard", "MasterCard"), ("Discover", "Discover"),
                               ("JCB", "JCB"), ("Diners Club", "Diners Club"), ("UnionPay", "Unknown")] {
            let token = try answer(["id": "tok_1", "livemode": false, "created": 1, "card": card.merging(["brand": brand]) { $1 }])
            XCTAssertEqual(token.id, "tok_1")
            XCTAssertEqual(token.card?.brand, shown)
            XCTAssertEqual(token.card?.last4, "4242")
        }
    }

    func testTokenWithoutACompleteCardHasNoCard() throws {
        for key in card.keys {
            var fields: [String: Any] = card
            fields[key] = NSNull()
            XCTAssertNil(try answer(["id": "tok_1", "livemode": false, "created": 1, "card": fields]).card, key)
        }
        XCTAssertNil(try answer(["id": "tok_1", "livemode": false, "created": 1]).card)
    }

    func testCardErrorsKeepTheirTexts() {
        for (code, text) in [
            "incorrect_number": "Your_cards_number_is_invalid", "invalid_number": "Your_cards_number_is_invalid",
            "invalid_expiry_month": "Your_cards_expiration_month_is_invalid", "invalid_expiry_year": "Your_cards_expiration_year_is_invalid",
            "invalid_cvc": "Your_cards_security_code_is_invalid", "incorrect_cvc": "Your_cards_security_code_is_invalid",
            "expired_card": "Your_card_has_expired", "card_declined": "Your_card_was_declined", "processing_error": "Error.Generic", "new_code": "From Stripe",
        ] {
            expectFailure(["error": ["type": "card_error", "code": code, "message": "From Stripe"]], 70, text)
        }
        expectFailure(["error": ["type": "card_error", "message": "From Stripe"]], 70, "From Stripe")
        expectFailure(["error": ["type": "invalid_request_error", "message": "From Stripe"]], 50, "From Stripe")
        expectFailure(["error": ["type": "api_error", "message": "From Stripe"]], 60, "Error.Generic")
        expectFailure(["error": ["type": "rate_limit_error", "message": "From Stripe"]], 0, nil)
        expectFailure(["error": ["type": "card_error"]], 60, "Error.Generic")
        expectFailure(["error": NSNull()], 60, "Error.Generic")
    }

    func testUnreadableAnswersFail() {
        for fields in [[:], ["id": "tok_1", "created": 1], ["id": "tok_1", "livemode": true, "created": NSNull()], ["id": 1, "livemode": true, "created": 1]] as [[String: Any]] {
            expectFailure(fields, 60, "Error.Generic")
        }
        for body in ["", "[1]", "<html>", "null", #"{"id": "tok_1", "livemode": true, "created": 1, "more": ""# + String(repeating: "a", count: 65_536) + #""}"#] {
            XCTAssertThrowsError(try StripeToken(data: Data(body.utf8), response: Self.response, error: nil)) { XCTAssertEqual(($0 as NSError).code, 60) }
        }
    }

    func testNetworkErrorIsPassedOnUnlessStripeExplainedTheFailure() throws {
        let offline = URLError(.notConnectedToInternet)
        XCTAssertThrowsError(try StripeToken(data: nil, response: nil, error: offline)) { XCTAssertEqual(($0 as? URLError)?.code, .notConnectedToInternet) }
        let body = try JSONSerialization.data(withJSONObject: ["error": ["type": "card_error", "code": "expired_card", "message": "Expired"]])
        XCTAssertThrowsError(try StripeToken(data: body, response: Self.response, error: offline)) { XCTAssertEqual($0.localizedDescription, "Your_card_has_expired") }
    }

    private static let response = HTTPURLResponse(url: URL(string: "https://api.stripe.com/v1/tokens")!, statusCode: 200, httpVersion: nil, headerFields: nil)

    private func answer(_ fields: [String: Any]) throws -> StripeToken {
        try StripeToken(data: JSONSerialization.data(withJSONObject: fields), response: Self.response, error: nil)
    }

    private func expectFailure(_ fields: [String: Any], _ code: Int, _ text: String?, line: UInt = #line) {
        XCTAssertThrowsError(try answer(fields), line: line) {
            let error = $0 as NSError
            XCTAssertEqual(error.domain, "com.stripe.lib", line: line)
            XCTAssertEqual(error.code, code, line: line)
            XCTAssertEqual(error.userInfo[NSLocalizedDescriptionKey] as? String, text, line: line)
        }
    }
}
