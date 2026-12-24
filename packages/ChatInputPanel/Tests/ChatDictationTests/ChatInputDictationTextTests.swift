import Foundation
import XCTest
@testable import ChatDictation

final class ChatInputDictationTextTests: XCTestCase {
    func testInsertionAndJoin() {
        for (p, t, s, e) in [("Hello", ", friend", "", ", friend"), ("", "Hello world", "", "Hello world"), ("", "  Hello \n", "", "Hello"), ("Hi", "   ", " there", ""), ("Hi", "there", "", " there"), ("Hi ", "there", "", "there"), ("Hi\n", "there", "", "there"), ("note (", "later", ")", "later"), ("", "Hello", "world", "Hello "), ("Say", "hello", ", friend", " hello"), ("你好", "世界", "", "世界"), ("今日", "は", "晴れ", "は"), ("", "你好。 明天见", "", "你好。明天见"), ("ＡＢＣ", "ＤＥＦ", "", " ＤＥＦ"), ("〰️", "你好", "", " 你好"), ("か\u{3099}", "Hello", "", " Hello"), ("안녕", "세상", "", " 세상"), ("Hello", "你好", "", " 你好")] {
            XCTAssertEqual(ChatInputDictationText.insertion(prefix: p, transcript: t, suffix: s), e)
        }
        for (a, b, e) in [("", "Hello", "Hello"), ("Hello.", "How are you", "Hello. How are you"), ("Hello. ", "How", "Hello. How"), ("Hello", "?", "Hello?"), ("Hello", "", "Hello"), ("你好。", "明天见", "你好。 明天见"), ("สวัสดี", "ครับ", "สวัสดี ครับ")] {
            XCTAssertEqual(ChatInputDictationText.join(a, b), e)
        }

        XCTAssertEqual(ChatInputDictationText.sessionRange(NSRange(location: 3, length: 4), from: nil), NSRange(location: 3, length: 4))
        XCTAssertEqual(ChatInputDictationText.sessionRange(NSRange(location: 3, length: 4), from: 5), NSRange(location: 3, length: 4))
    }

    func testLocaleLanguageDiffEnhanceAndMetrics() {
        let localeCases: [([String], [String], String?)] = [
            (["en-US"], ["en_GB", "en_US"], "en_US"), (["ru-US"], ["en_US", "ru_RU"], "ru_RU"), (["en-RU"], ["en_AU", "en_GB", "en_US"], "en_US"),
            (["de-CH"], ["de_AT", "de_CH", "de_DE"], "de_CH"), (["en-RU", "ru_RU"], ["en_US", "ru_RU"], "en_US"), (["ru_RU@rg=dezzzz"], ["en_US", "ru_RU"], "ru_RU"),
            (["xx-YY", "fr_FR"], ["fr-CA", "fr-FR"], "fr-FR"), (["xx-YY"], ["en_US"], nil), ([], ["en_US"], nil),
        ]
        for (p, s, e) in localeCases { XCTAssertEqual(ChatInputDictationText.resolveLocale(preferred: p, supported: s), e) }
        let sup = ["en_AU", "en_GB", "en_US", "ru_RU", "zh_CN", "zh_HK", "zh_TW", "nb_NO", "he_IL"]
        let langCases: [([String], [String], String?)] = [
            (["en"], ["ru-RU", "en-GB"], "en_GB"), (["en"], ["ru-RU"], "en_US"), (["ru"], [], "ru_RU"), (["ru_RU"], ["en-GB"], "ru_RU"),
            (["zh-CN", "zh"], ["zh-Hant-TW"], "zh_CN"), (["zh-TW"], ["zh-Hans-CN"], "zh_TW"), (["no"], [], "nb_NO"), (["he", "iw"], [], "he_IL"), (["eo"], ["en-GB"], nil),
        ]
        for (c, p, e) in langCases { XCTAssertEqual(ChatInputDictationText.resolveLanguage(c, preferred: p, supported: sup), e) }
        let autoSup = ["en_US", "en_GB", "ru_RU", "de_DE"]
        XCTAssertEqual(ChatInputDictationText.automaticLocales(preferred: ["ru-RU", "en-RU", "en-GB", "ru"], supported: autoSup, limit: 4), ["ru_RU", "en_US"])
        XCTAssertEqual(ChatInputDictationText.automaticLocales(preferred: ["en-GB", "ru-RU", "de-DE"], supported: autoSup, limit: 2), ["en_GB", "ru_RU"])
        XCTAssertEqual(ChatInputDictationText.automaticLocales(preferred: ["xx"], supported: autoSup, limit: 2), [])
        let flags: [(String, String?)] = [("en_GB", "🇬🇧"), ("ru-RU", "🇷🇺"), ("zh-Hant-TW", "🇹🇼"), ("zh_CN", "🇨🇳"), ("en", nil), ("es-419", nil)]
        for (id, f) in flags { XCTAssertEqual(ChatInputDictationText.flag(for: id), f) }
        for (id, c) in [("ru_RU", "RU"), ("en-US@rg=gbzzzz", "EN"), ("zh-Hant-TW", "ZH")] { XCTAssertEqual(ChatInputDictationText.languageCode(of: id), c) }

        for (old, new, exp) in [("hello how are you", "Hello, how are you?", ["H", ",", "?"]), ("same text", "same text", []), ("i think its fine", "I think it's fine.", ["I", "'", "."]), ("привет как дела", "Привет, как дела?", ["П", ",", "?"]), ("ok 👍🏽", "OK 👍🏽!", ["OK", "!"]), ("", "New", ["New"]), ("abc", "", [])] {
            XCTAssertEqual(ChatInputDictationText.changedCharacters(from: old, to: new).map { (new as NSString).substring(with: $0) }, exp)
        }
        XCTAssertEqual(ChatInputDictationText.changedCharacters(from: "a b c d", to: "A b c D", limit: 1).map { ("A b c D" as NSString).substring(with: $0) }, ["A b c D"])
        let utf16New = "👍🏽 Yes!", utf16Ranges = ChatInputDictationText.changedCharacters(from: "👍🏽 yes", to: utf16New)
        XCTAssertTrue(utf16Ranges.map { (utf16New as NSString).substring(with: $0) } == ["Y", "!"] && utf16Ranges.first?.location == ("👍🏽 " as NSString).length)

        XCTAssertTrue(ChatInputDictationText.enhanceableText("  hello  ") == nil && ChatInputDictationText.enhanceableText("") == nil && ChatInputDictationText.enhanceableText(" hello there ") == "hello there" && ChatInputDictationText.enhanceableText("你好。明天见") == "你好。明天见" && ChatInputDictationText.enhanceableText("a " + String(repeating: "b", count: 4096)) == nil)
        for (sel, exp) in [(14 ..< 14, 16 ..< 16), (20 ..< 22, 22 ..< 24), (1 ..< 3, 1 ..< 3), (6 ..< 8, 16 ..< 16)] {
            XCTAssertEqual(ChatInputDictationText.selection(sel, afterReplacing: NSRange(location: 4, length: 10), length: 12), exp)
        }

        var stable = ChatInputDictationStability(), unstable = ChatInputDictationStability()
        for (p, c) in [("", "Hello"), ("Hello", "Hello how"), ("Hello how", "Hello how are"), ("Hello how are", "Hello how are you")] { stable.update(previous: p, current: c) }
        for (p, c) in [("Privet", "Pre vet cock"), ("Pre vet cock", "Previous cake ago"), ("Previous cake ago", "Pretty cat a go")] { unstable.update(previous: p, current: c) }
        XCTAssertEqual(stable.value, 1, accuracy: 0.0001); XCTAssertLessThan(unstable.value, 0.5); XCTAssertEqual(ChatInputDictationStability().value, 0.5, accuracy: 0.0001)
        XCTAssertGreaterThan(ChatInputDictationText.score(stability: 0.9, confidence: 0.9, priority: 1), ChatInputDictationText.score(stability: 0.9, confidence: 0.3, priority: 0))
        XCTAssertGreaterThan(ChatInputDictationText.score(stability: 0.8, confidence: nil, priority: 0), ChatInputDictationText.score(stability: 0.8, confidence: nil, priority: 1))
    }
}
