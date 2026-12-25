import XCTest
@testable import SpeechRoutingCore

final class SpeechRoutingTests: XCTestCase {
    func testLanguageLabelsAndVariants() {
        XCTAssertEqual(SpeechLanguageCodes.labels(["nb-NO", "nn_NO", "en-US", "EN"]), ["no", "en"])
        XCTAssertNil(SpeechLanguageCodes.labels(["en", "en--US"]))
        XCTAssertNil(SpeechLanguageCodes.labels(["en", "123"]))
        XCTAssertNil(SpeechLanguageCodes.labels([]))
        XCTAssertEqual(SpeechLanguageCodes.ordered("en", in: ["en-US", "EN", "en", "en-GB"]), ["EN", "en-US", "en-GB"])
        XCTAssertEqual(SpeechLanguageCodes.resolve(["uz", "en"], in: ["uz-Cyrl", "uz-Latn", "en"], variants: ["uz": "UZ-LATN"]), ["uz-Latn", "en"])
    }

    func testStartingRoutePrefersInstalledMatchingPack() throws {
        let routing = SpeechRouting(groups: ["a": ["en", "fr"], "b": ["en", "de"], "c": ["no"]], installed: ["b"])
        let route = try XCTUnwrap(routing.starting(candidates: ["EN-us", "de", "en", "fr"], fallback: false))
        XCTAssertEqual(route.modelKey, "b")
        XCTAssertEqual(route.languages, ["en", "de"])
        XCTAssertNil(routing.starting(candidates: ["xx"], fallback: false))
        XCTAssertEqual(routing.starting(candidates: ["xx"], fallback: true)?.modelKey, "b")
    }

    func testRouteSwitchRequiresInstalledOrCertainEvidence() throws {
        let routing = SpeechRouting(groups: ["a": ["en"], "b": ["no"], "c": ["fr"]], installed: ["a", "b"])
        let initial = try XCTUnwrap(routing.starting(candidates: ["en"], fallback: false))
        XCTAssertEqual(routing.route(for: "no", current: initial, sure: false)?.modelKey, "b")
        XCTAssertNil(routing.route(for: "fr", current: initial, sure: false))
        XCTAssertEqual(routing.route(for: "fr", current: initial, sure: true)?.modelKey, "c")
        XCTAssertNil(routing.route(for: "nospeech", current: initial, sure: true))
        XCTAssertNil(routing.route(for: "xx", current: initial, sure: true))
    }

    func testLiveRoutingOnlyUsesCandidateLanguages() throws {
        let routing = SpeechRouting(groups: ["a": ["en", "fr"], "b": ["de"]], installed: ["a"])
        let initial = try XCTUnwrap(routing.starting(candidates: ["en", "fr"], fallback: false))
        let probabilities: [String: Float] = ["en": 0.1, "fr": 0.2, "de": 0.6, "other": 0.1]
        XCTAssertEqual(routing.route(among: probabilities, current: initial, live: true)?.languages, ["fr", "en"])
        XCTAssertEqual(routing.route(among: probabilities, current: initial, live: false)?.modelKey, "b")
    }

    func testVerdictThresholdAndSwitchHysteresis() {
        func verdict(_ probability: Float, _ seconds: Double, previous: String? = nil) -> String? {
            SpeechLanguageVerdict(probabilities: ["en": probability], speechSeconds: seconds).language(previous: previous)
        }
        XCTAssertNil(verdict(1, 0.99))
        XCTAssertNil(verdict(0.84, 1))
        XCTAssertEqual(verdict(0.85, 1), "en")
        XCTAssertEqual(verdict(0.75, 2), "en")
        XCTAssertEqual(verdict(0.6, 5), "en")
        XCTAssertEqual(verdict(0.5, 10), "en")
        XCTAssertNil(verdict(0.79, 10, previous: "fr"))
        XCTAssertEqual(verdict(0.8, 10, previous: "fr"), "en")
        XCTAssertNil(SpeechLanguageVerdict(probabilities: ["other": 0.9, "en": 0.1], speechSeconds: 10).language())
        XCTAssertEqual(SpeechLanguageVerdict(probabilities: ["fr": 0.9, "en": 0.9], speechSeconds: 10).language(), "en")
    }
}
