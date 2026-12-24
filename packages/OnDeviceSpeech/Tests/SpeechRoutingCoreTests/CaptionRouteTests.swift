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

    func testCaptionLanguageChangesRequireSupportedEvidence() throws {
        let routing = SpeechRouting(groups: ["a": ["no"], "b": ["en"]], installed: ["a"])
        let initial = try XCTUnwrap(routing.captionRoute(language: "nb-NO"))
        XCTAssertEqual(initial, routing.startingCaptions(["en", "nn_NO"]))
        var selection = CaptionLanguageSelection()
        func check(_ code: String, _ seconds: Double) -> String? {
            let verdict = SpeechLanguageVerdict(probabilities: [code: 0.95], speechSeconds: seconds)
            return selection.route(verdict, remembered: "no", current: initial) { routing.route(for: $0, current: $1, sure: true) }?.languages.first
        }
        XCTAssertNil(check("en", 1))
        XCTAssertNil(check("sk", 1.4))
        XCTAssertEqual(check("en", 3), "en")
        XCTAssertEqual(check("no", 7), "no")
    }
}
