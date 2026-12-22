import PlatformServices
import XCTest
@testable import OnDeviceSpeech

final class TranslateLanguageDetectionTests: XCTestCase {
    private func detect(_ hypotheses: [String: Double]) -> String? {
        Translate.detectLanguage(for: "text", using: FixedRecognition(hypotheses))
    }

    func testMostProbableSupportedLanguageWins() {
        XCTAssertEqual(detect(["en": 0.2, "de": 0.7, "fr": 0.1]), "de")
        XCTAssertEqual(detect(["bo": 0.8, "ru": 0.15, "uk": 0.05]), "ru")
    }

    func testRegionalAndNorwegianCodesKeepTheDetectedSpelling() {
        XCTAssertEqual(detect(["zh-Hant": 0.9, "ja": 0.1]), "zh-Hant")
        XCTAssertEqual(detect(["nb": 0.6, "da": 0.4]), "nb")
    }

    func testNoSupportedLanguageMeansNoResult() {
        XCTAssertNil(detect([:]))
        XCTAssertNil(detect(["bo": 0.9, "und": 0.1]))
    }

    func testOnlyTheStartOfTheTextIsRecognized() {
        let recognition = FixedRecognition([:])
        _ = Translate.detectLanguage(for: String(repeating: "a", count: 256) + "b", using: recognition)
        XCTAssertEqual(recognition.text, String(repeating: "a", count: 256))
        XCTAssertEqual(recognition.maximum, 4)
    }
}

private final class FixedRecognition: PlatformLanguageRecognition {
    private let result: [String: Double]
    private(set) var text: String?
    private(set) var maximum: Int?

    init(_ result: [String: Double]) { self.result = result }

    func hypotheses(for text: String, maximum: Int) -> [String: Double] {
        self.text = text
        self.maximum = maximum
        return result
    }
}
