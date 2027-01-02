import XCTest
@testable import SpeechRoutingCore

final class CaptionRouteTests: XCTestCase {
    func testChangingUzbekScriptOnlyInvalidatesUzbekCaptions() throws {
        let codes = ["uz-Cyrl", "uz-Latn"]
        var routing = SpeechRouting(groups: ["pack": ["uz", "en"]], installed: ["pack"], variants: ["uz": "uz-Cyrl"])
        let cyrillic = try XCTUnwrap(routing.captionRoute(language: "uz"))
        let english = try XCTUnwrap(routing.captionRoute(language: "en"))
        XCTAssertEqual(cyrillic.recognitionCodes(in: codes), ["uz-Cyrl"])

        routing.variants["uz"] = "uz-Latn"
        let latin = try XCTUnwrap(routing.captionRoute(language: "uz"))
        XCTAssertNotEqual(latin, cyrillic)
        XCTAssertEqual(latin.modelKey, cyrillic.modelKey)
        XCTAssertEqual(latin.recognitionCodes(in: codes), ["uz-Latn"])
        XCTAssertEqual(routing.captionRoute(language: "en"), english)
        XCTAssertEqual(routing.captionRoute(language: "uz-Cyrl"), latin)

        routing.variants["uz"] = "uz-Cyrl"
        XCTAssertEqual(routing.captionRoute(language: "uz"), cyrillic)
    }
}
