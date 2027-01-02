import XCTest
@testable import SpeechRoutingCore

final class SpeechRoutingTests: XCTestCase {
    func testBridgeForwardsCodesRoutingAndVerdicts() throws {
        XCTAssertEqual(SpeechLanguageCodes.labels(["nb-NO", "en-US"]), ["no", "en"])
        var routing = SpeechRouting(groups: ["pack": ["uz", "en"], "other": ["fr"]], installed: ["pack"], variants: ["uz": "uz-Cyrl"])
        let cyrillic = try XCTUnwrap(routing.captionRoute(language: "uz"))
        XCTAssertEqual(cyrillic.recognitionCodes(in: ["uz-Cyrl", "uz-Latn"]), ["uz-Cyrl"])
        routing.variants["uz"] = "uz-Latn"
        XCTAssertNotEqual(routing.captionRoute(language: "uz"), cyrillic)
        XCTAssertEqual(routing.starting(candidates: ["EN-us"], fallback: false)?.modelKey, "pack")
        XCTAssertEqual(SpeechLanguageVerdict(probabilities: ["en": 0.9], speechSeconds: 2).language(), "en")
    }
}
