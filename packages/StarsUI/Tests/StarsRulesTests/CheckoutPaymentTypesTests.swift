import StarsRules
import XCTest

final class CheckoutPaymentTypesTests: XCTestCase {
    func testStripeAsksOnlyForTheFieldsOfTheInvoice() throws {
        let cases: [(String, [Bool])] = [
            (#"{"publishable_key":"pk"}"#, [false, false, false]),
            (#"{"publishable_key":"pk","need_country":true,"need_zip":false}"#, [false, true, false]),
            (#"{"publishable_key":"pk","need_cardholder_name":1,"need_country":1,"need_zip":1}"#, [true, true, true]),
        ]
        for (params, fields) in cases {
            let method = try XCTUnwrap(requestedPaymentMethod(provider: "stripe", params: params))
            XCTAssertEqual(method.0, "pk")
            XCTAssertEqual([method.1.cardholderName, method.1.country, method.1.zipCode], fields, params)
            XCTAssertEqual(method.2, .stripe)
        }
    }

    func testSmartGlocalTokenIsAnAddressOnlyOnItsOwnHost() throws {
        for address in ["https://smart-glocal.com/token", "https://pay.smart-glocal.com/token", "HTTPS://smart-glocal.com/token", "https://PAY.smart-glocal.com/token", "https://SMART-GLOCAL.COM/token", "https://pay.SMART-GLOCAL.COM/token"] {
            let method = try XCTUnwrap(requestedPaymentMethod(provider: "smartglocal", params: #"{"public_token":"\#(address)"}"#))
            XCTAssertEqual(method.2, .smartglocal(address), address)
        }
        for token in ["token", "http://smart-glocal.com/token", "https://not-smart-glocal.com/token", "https://smart-glocal.com.example.org/token"] {
            let method = try XCTUnwrap(requestedPaymentMethod(provider: "smartglocal", params: #"{"public_token":"\#(token)"}"#))
            XCTAssertEqual(method.0, token)
            XCTAssertEqual(method.2, .smartglocal(nil), token)
        }
    }

    func testOtherProvidersAndDamagedParametersHaveNoCardForm() {
        XCTAssertNil(requestedPaymentMethod(provider: "other", params: #"{"publishable_key":"pk"}"#))
        for provider in ["stripe", "smartglocal"] {
            for params in ["", "[]", "{", "{}", #"{"publishable_key":1,"public_token":1}"#] {
                XCTAssertNil(requestedPaymentMethod(provider: provider, params: params), params)
            }
        }
    }
}
