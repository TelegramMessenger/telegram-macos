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

    func testChangesSelectionAndEnhance() {
        for (old, new, exp) in [("hello how are you", "Hello, how are you?", ["H", ",", "?"]), ("same text", "same text", []), ("i think its fine", "I think it's fine.", ["I", "'", "."]), ("привет как дела", "Привет, как дела?", ["П", ",", "?"]), ("ok 👍🏽", "OK 👍🏽!", ["OK", "!"]), ("", "New", ["New"]), ("abc", "", [])] {
            XCTAssertEqual(ChatInputDictationText.changes(from: old, to: new, at: 0, selection: 0 ..< 0).changed.map { (new as NSString).substring(with: $0) }, exp)
        }
        let utf16New = "👍🏽 Yes!", utf16Ranges = ChatInputDictationText.changes(from: "👍🏽 yes", to: utf16New, at: 0, selection: 0 ..< 0).changed
        XCTAssertTrue(utf16Ranges.map { (utf16New as NSString).substring(with: $0) } == ["Y", "!"] && utf16Ranges.first?.location == ("👍🏽 " as NSString).length)

        XCTAssertTrue(ChatInputDictationText.enhanceableText("  hello  ") == nil && ChatInputDictationText.enhanceableText("") == nil && ChatInputDictationText.enhanceableText(" hello there ") == "hello there" && ChatInputDictationText.enhanceableText("你好。明天见") == "你好。明天见" && ChatInputDictationText.enhanceableText("a " + String(repeating: "b", count: 4096)) == nil)
        for (sel, exp) in [(14 ..< 14, 16 ..< 16), (20 ..< 22, 22 ..< 24), (1 ..< 3, 1 ..< 3), (6 ..< 8, 16 ..< 16)] {
            XCTAssertEqual(ChatInputDictationText.changes(from: "0123456789", to: "0123456789ab", at: 4, selection: sel).selection, exp)
        }
    }
}
