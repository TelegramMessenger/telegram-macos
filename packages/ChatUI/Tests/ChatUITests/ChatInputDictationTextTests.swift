import XCTest
import InputView
@testable import ChatDictation
@testable import ChatInputPanel
@testable import ChatUI

final class ChatInputDictationTextTests: XCTestCase {
    func testInsertionComposesTheText() {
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
    }

    func testAnEnhancedSegmentReplacesTheRecognizedOne() throws {
        let text = Updated_ChatTextInputState(string: "Hi.  how are you\nBye", attributes: [.bold(4 ..< 17)]), segRange = NSRange(location: 4, length: 13)
        let enhanced = try XCTUnwrap(ChatInputDictationText.replacingSegment(text, range: segRange, with: "  How are you? "))
        XCTAssertTrue(enhanced.text.string == "Hi.  How are you?\nBye" && enhanced.range == NSRange(location: 4, length: 14) && (enhanced.text.string as NSString).substring(with: enhanced.range) == " How are you?\n" && enhanced.text.attributes == [.bold(4 ..< 18)])
        XCTAssertTrue(ChatInputDictationText.replacingSegment(text, range: segRange, with: "how are you") == nil && ChatInputDictationText.replacingSegment(text, range: segRange, with: "   ") == nil && ChatInputDictationText.replacingSegment(text, range: NSRange(location: 20, length: 5), with: "x y") == nil)
    }
}
