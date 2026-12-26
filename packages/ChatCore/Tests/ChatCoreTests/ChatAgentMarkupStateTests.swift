import XCTest
import InputView
@testable import ChatCore

final class ChatAgentMarkupStateTests: XCTestCase {
    func testTheModelsTaggedAnswerKeepsFormattingOnTheSameWords() throws {
        let typed = ChatTextInputState(inputText: "i has a apple", selectionRange: 13 ..< 13, attributes: [.bold(0 ..< 1), .italic(8 ..< 13)])
        XCTAssertEqual(ChatAgentMarkup.encode(typed), "<f0>i</f0> has a <f1>apple</f1>")

        let answer = "<f0>I</f0> have an <f1>apple</f1>."
        let fixed = try XCTUnwrap(ChatAgentMarkup.decode(answer, original: typed))
        XCTAssertEqual(fixed.inputText, "I have an apple.")
        XCTAssertEqual(fixed.attributes, [.bold(0 ..< 1), .italic(10 ..< 15)])
        XCTAssertEqual(fixed.selectionRange, 16 ..< 16, "the cursor ends after the rewritten text")
    }

    func testPlainTextNeedsNoTags() throws {
        let typed = ChatTextInputState(inputText: "i has a apple")
        XCTAssertEqual(ChatAgentMarkup.encode(typed), "i has a apple")
        XCTAssertEqual(try XCTUnwrap(ChatAgentMarkup.decode("I have an apple.", original: typed)).inputText, "I have an apple.")
    }

    func testACustomEmojiMustComeBackUnchanged() throws {
        let typed = ChatTextInputState(inputText: "hi 😀", selectionRange: 5 ..< 5, attributes: [.animated(3 ..< 5, "😀", 42, nil, nil)])
        let marked = try XCTUnwrap(ChatAgentMarkup.encode(typed))
        XCTAssertEqual(marked, "hi <f0>😀</f0>")
        let kept = try XCTUnwrap(ChatAgentMarkup.decode("Hi <f0>😀</f0>!", original: typed))
        XCTAssertEqual(kept.inputText, "Hi 😀!")
        XCTAssertEqual(kept.attributes.first?.range, 3 ..< 5)
        XCTAssertNil(ChatAgentMarkup.decode("Hi <f0>🙂</f0>!", original: typed), "a swapped custom emoji would show the wrong sticker, so the rewrite is refused")
        XCTAssertNil(ChatAgentMarkup.decode("Hi there!", original: typed), "dropped tags are refused")
    }
}
