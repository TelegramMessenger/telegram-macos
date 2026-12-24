import PlatformServices
import XCTest
@testable import TranslationLanguages

final class TranslateLanguageCodeTests: XCTestCase {
    private func isTranslationTarget(_ code: String) -> Bool {
        return Translate.codes.contains(where: { $0.code.contains(code) })
    }

    func testEveryPlatformDetectsTheLanguage() {
        let text = "Сегодня очень хорошая погода, и мы идём гулять в парк."
        let previous = Platform.current
        defer { Platform.install(previous) }
        XCTAssertEqual(Translate.detectLanguage(for: text), "ru")
        Platform.install(Platform.headless())
        XCTAssertEqual(Translate.detectLanguage(for: text), "ru")
        XCTAssertNil(Translate.detectLanguage(for: "12:30"))
    }

    func testRegionalInterfaceLanguageIsNotATranslationTarget() {
        XCTAssertFalse(isTranslationTarget("pt-br"))
    }

    func testRegionalInterfaceLanguageNormalizesToBaseLanguage() {
        XCTAssertEqual(Translate.normalizeLanguageCode("pt-br"), "pt")
        XCTAssertEqual(Translate.normalizeLanguageCode("zh-hans"), "zh")
    }

    func testNorwegianBokmalNormalizesToNorwegian() {
        XCTAssertEqual(Translate.normalizeLanguageCode("nb"), "no")
    }

    func testTraditionalChineseIsNotSimplified() {
        for code in ["zh-Hant", "zh-hant", "zh-hant-raw", "zh-Hant-TW", "zh-tw", "zh-hk", "zh-mo"] {
            XCTAssertEqual(Translate.normalizeLanguageCode(code), "zh-TW", code)
        }
        XCTAssertTrue(Translate.supportedTranslationLanguages.contains("zh-TW"))
        XCTAssertEqual(Translate.find("zh-Hans")?.language, "Chinese (Simplified)")
    }

    func testDetectedAndSelectedCodesShareOneCanonicalCode() {
        for (detected, selected) in [("zh-Hans", "zh-CN"), ("zh-Hant", "zh-TW"), ("nb", "no"), ("pt", "pt-br"), ("he", "iw")] {
            XCTAssertEqual(Translate.canonicalLanguageCode(detected), Translate.canonicalLanguageCode(selected), detected)
        }
        XCTAssertNotEqual(Translate.canonicalLanguageCode("zh-Hant"), Translate.canonicalLanguageCode("zh-CN"))
        XCTAssertEqual(Translate.canonicalLanguageCode("xx"), "xx")
    }

    func testDetectedLanguageMatchesInterfaceAndIgnoredCodes() {
        for (detected, code) in [("zh-Hans", "zh-hans"), ("zh-Hans", "zh-CN"), ("zh-Hant", "zh-hant"), ("zh-Hant", "zh-TW"), ("nb", "no"), ("pt", "pt-br"), ("en", "en-GB")] {
            XCTAssertTrue(Translate.isLanguage(detected, in: ["ru", code]), "\(detected) \(code)")
        }
        for (detected, code) in [("zh-Hans", "zh-TW"), ("zh-Hans", "zh-hk"), ("zh-Hant", "zh-CN"), ("nb", "da"), ("en", "xx"), ("en", "")] {
            XCTAssertFalse(Translate.isLanguage(detected, in: ["ru", code]), "\(detected) \(code)")
        }
    }

    func testSupportedCodesAreKept() {
        for value in Translate.codes {
            for code in value.code {
                XCTAssertEqual(Translate.normalizeLanguageCode(code), code)
            }
        }
    }

    func testOfficialInterfaceLanguagesNormalizeToTranslationTargets() {
        let interfaceLanguages = ["en", "ar", "be", "ca", "hr", "cs", "nl", "fi", "fr", "de", "he", "hu", "id", "it", "kk", "ko", "ms", "nb", "fa", "pl", "pt-br", "ru", "sr", "sk", "es", "sv", "tr", "uk", "uz"]
        for language in interfaceLanguages {
            XCTAssertTrue(isTranslationTarget(Translate.normalizeLanguageCode(language)), language)
        }
    }

    func testFindUsesNormalizedCode() {
        XCTAssertEqual(Translate.find("pt-br")?.code, ["pt"])
        XCTAssertEqual(Translate.find("nb")?.code, ["no"])
        XCTAssertEqual(Translate.find("zh-TW")?.code, ["zh-TW"])
        XCTAssertEqual(Translate.find("fil")?.language, "Tagalog (Filipino)")
    }
}
