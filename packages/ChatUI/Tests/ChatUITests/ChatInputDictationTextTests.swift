import XCTest
import InputView
@testable import ChatInputPanel
@testable import ChatUI

final class ChatInputDictationTextTests: XCTestCase {
    func testInsertionJoinAndCompose() {
        for (p, t, s, e) in [("Hello", ", friend", "", ", friend"), ("", "Hello world", "", "Hello world"), ("", "  Hello \n", "", "Hello"), ("Hi", "   ", " there", ""), ("Hi", "there", "", " there"), ("Hi ", "there", "", "there"), ("Hi\n", "there", "", "there"), ("note (", "later", ")", "later"), ("", "Hello", "world", "Hello "), ("Say", "hello", ", friend", " hello"), ("你好", "世界", "", "世界"), ("今日", "は", "晴れ", "は"), ("", "你好。 明天见", "", "你好。明天见"), ("ＡＢＣ", "ＤＥＦ", "", " ＤＥＦ"), ("〰️", "你好", "", " 你好"), ("か\u{3099}", "Hello", "", " Hello"), ("안녕", "세상", "", " 세상"), ("Hello", "你好", "", " 你好")] {
            XCTAssertEqual(ChatInputDictationText.insertion(prefix: p, transcript: t, suffix: s), e)
        }
        for (a, b, e) in [("", "Hello", "Hello"), ("Hello.", "How are you", "Hello. How are you"), ("Hello. ", "How", "Hello. How"), ("Hello", "?", "Hello?"), ("Hello", "", "Hello"), ("你好。", "明天见", "你好。 明天见"), ("สวัสดี", "ครับ", "สวัสดี ครับ")] {
            XCTAssertEqual(ChatInputDictationText.join(a, b), e)
        }
        let revised = ChatInputDictationInsertion(text: .init(string: "你好。明天"), selection: 5 ..< 5, consumedTranscript: "你好。 明天")
        XCTAssertEqual(revised.compose("你好。 明日见。 再说").text.string, "你好。明天再说")

        let bold = ChatInputDictationInsertion(text: .init(string: "Hello world", attributes: [.bold(0 ..< 11)]), selection: 5 ..< 5, consumedTranscript: "Hello world").compose("Hello world again")
        XCTAssertTrue(bold.text.string == "Hello again world" && bold.text.attributes == [.bold(0 ..< 17)] && bold.text.selectionRange == bold.selection)
        let isEmoji: (ChatTextInputAttribute) -> Bool = { if case .animated = $0 { return true }; return false }
        let emoji = ChatInputDictationInsertion(text: .init(string: "🙂", attributes: [.animated(0 ..< 2, "🙂", 7, nil, nil)]), selection: 2 ..< 2, excludingAttribute: isEmoji).compose("hello")
        XCTAssertTrue(emoji.text.string == "🙂 hello" && !emoji.text.attributes.contains { $0.range.contains(3) && isEmoji($0) } && emoji.text.attributes.contains { $0.range.contains(0) && isEmoji($0) })
        let url = ChatInputDictationInsertion(text: .init(string: "Hello", attributes: [.bold(0 ..< 5), .url(0 ..< 5, "https://t.me")]), selection: 5 ..< 5, excludingAttribute: { if case .url = $0 { return true }; return false }).compose("there")
        XCTAssertEqual(url.text.attributes, [.bold(0 ..< 11), .url(0 ..< 5, "https://t.me")])

        let partial = ChatInputDictationInsertion(text: .init(string: "Hello world"), selection: 5 ..< 5)
        let r1 = partial.compose("big"), r2 = partial.compose("big blue")
        XCTAssertTrue(r1.text.string == "Hello big world" && r1.selection == 9 ..< 9 && r2.text.string == "Hello big blue world" && r2.selection == 14 ..< 14)
        for (base, sel, t, exp, expSel) in [("Hello there friend", 6 ..< 11, "my", "Hello my friend", 8 ..< 8), ("Hello", 5 ..< 5, "", "Hello", 5 ..< 5), ("Hi", 10 ..< 12, "there", "Hi there", 8 ..< 8)] {
            let r = ChatInputDictationInsertion(text: .init(string: base), selection: sel).compose(t)
            XCTAssertTrue(r.text.string == exp && r.selection == expSel)
        }

        let hw = Updated_ChatTextInputState(string: "Hello world")
        let mid = ChatInputDictationInsertion(text: hw, selection: 5 ..< 5), end = ChatInputDictationInsertion(text: hw, selection: 11 ..< 11)
        XCTAssertEqual((mid.compose("dear").text.string as NSString).substring(with: mid.insertedRange("dear")), " dear")
        XCTAssertEqual((end.compose("again").text.string as NSString).substring(with: end.insertedRange("again")), " again")
        XCTAssertEqual(end.insertedRange("  ").length, 0)
        XCTAssertEqual(ChatInputDictationInsertion(text: .init(string: "Hello there"), selection: 11 ..< 11, consumedTranscript: "there").insertedRange("there").length, 0)

        let s1 = ChatInputDictationInsertion(text: .init(string: "Hi"), selection: 2 ..< 2), after1 = s1.compose("there").text
        let s2 = ChatInputDictationInsertion(text: after1, selection: after1.length ..< after1.length), final = s2.compose("hola").text.string as NSString
        XCTAssertEqual(final.substring(with: ChatInputDictationText.sessionRange(s2.insertedRange("hola"), from: s1.start)), " there hola")
        XCTAssertEqual(final.substring(with: ChatInputDictationText.sessionRange(s2.insertedRange(""), from: s1.start)), " there")
        XCTAssertEqual(ChatInputDictationText.sessionRange(NSRange(location: 3, length: 4), from: nil), NSRange(location: 3, length: 4))
        XCTAssertEqual(ChatInputDictationText.sessionRange(NSRange(location: 3, length: 4), from: 5), NSRange(location: 3, length: 4))
    }

    func testLocaleLanguageDiffEnhanceAndMetrics() throws {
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
        let text = Updated_ChatTextInputState(string: "Hi.  how are you\nBye", attributes: [.bold(4 ..< 17)]), segRange = NSRange(location: 4, length: 13)
        let enhanced = try XCTUnwrap(ChatInputDictationText.replacingSegment(text, range: segRange, with: "  How are you? "))
        XCTAssertTrue(enhanced.text.string == "Hi.  How are you?\nBye" && enhanced.range == NSRange(location: 4, length: 14) && (enhanced.text.string as NSString).substring(with: enhanced.range) == " How are you?\n" && enhanced.text.attributes == [.bold(4 ..< 18)])
        XCTAssertTrue(ChatInputDictationText.replacingSegment(text, range: segRange, with: "how are you") == nil && ChatInputDictationText.replacingSegment(text, range: segRange, with: "   ") == nil && ChatInputDictationText.replacingSegment(text, range: NSRange(location: 20, length: 5), with: "x y") == nil)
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
