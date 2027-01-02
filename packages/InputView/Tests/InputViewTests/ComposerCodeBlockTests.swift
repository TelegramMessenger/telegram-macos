import Foundation
import XCTest
@testable import InputView
@testable import ChatInputText
@testable import TelegramHelpers

final class ComposerCodeBlockTests: XCTestCase {
    private func send(_ state: ChatTextInputState) -> ChatTextInputState {
        state.subInputState(from: NSMakeRange(0, state.inputText.utf16.count))
    }

    private func send(_ text: String) -> ChatTextInputState {
        send(ChatTextInputState(inputText: text))
    }

    private func assertRoundTrip(_ text: String, _ attributes: [ChatTextInputAttribute], file: StaticString = #filePath, line: UInt = #line) {
        var state = ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: attributes)
        let expected = state.attributes.map { attribute -> ChatTextInputAttribute in
            if case let .pre(range, nil) = attribute { return .pre(range, "") }
            return attribute
        }
        for _ in 0 ..< 2 {
            state = send(state.textInputState().fencingPreBlocks.textInputState())
            XCTAssertEqual(state.inputText, text, file: file, line: line)
            XCTAssertEqual(state.attributes, expected, file: file, line: line)
        }
    }

    func testEditingKeepsTheFirstLineOfABlockWithoutLanguage() {
        let code = "first = 1\nsecond = 2"
        assertRoundTrip(code, [.pre(0 ..< code.utf16.count, nil)])
        assertRoundTrip("intro\n" + code, [.pre(6 ..< 6 + code.utf16.count, nil)])
    }

    func testEditingABlockWithLanguageAddsNoLineBreak() {
        let code = "print(1)\nprint(2)"
        assertRoundTrip(code, [.pre(0 ..< code.utf16.count, "python")])
        assertRoundTrip("x", [.pre(0 ..< 1, "swift")])
        assertRoundTrip("one line", [.pre(0 ..< 8, nil)])
    }

    func testEditingLongUnicodeCodeUsesOneMoreBacktickThanTheLongestRun() {
        let code = String(repeating: "👩‍💻 e\u{301} `` value\n", count: 160) + "`````😀```"
        let text = "✍️ " + code + " done"
        let start = "✍️ ".utf16.count
        let attributes: [ChatTextInputAttribute] = [.pre(start ..< start + code.utf16.count, "swift")]
        let original = ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: attributes)
        let box = original.textInputState().fencingPreBlocks
        XCTAssertEqual(box.string, "✍️ ``````swift\n" + code + "`````` done")
        assertRoundTrip(text, attributes)
    }

    func testEditingKeepsEveryBacktick() {
        for code in ["name = `x`", "````x", "a ``` b", "`", "``````", "x````\ny"] {
            assertRoundTrip(code, [.pre(0 ..< code.utf16.count, nil)])
            assertRoundTrip("text " + code + " more", [.pre(5 ..< 5 + code.utf16.count, "js")])
        }
    }

    func testEditingKeepsFormattingAfterABlock() {
        let text = "a ``` b\nafter bold"
        assertRoundTrip(text, [.pre(0 ..< 7, nil), .bold(14 ..< 18)])
        let two = "x\ny tail z\nw end"
        assertRoundTrip(two, [.pre(0 ..< 3, nil), .pre(9 ..< 12, "c"), .bold(13 ..< 16)])
    }

    func testEditingKeepsACodeBlockInsideAQuote() {
        let text = "quoted\nprint(1)\nprint(2)\nafter"
        assertRoundTrip(text, [.quote(0 ..< text.utf16.count, false), .pre(7 ..< 24, "python")])
        assertRoundTrip(text, [.quote(0 ..< 24, true), .pre(7 ..< 24, nil)])
        assertRoundTrip("```\nquoted\n```", [.quote(4 ..< 10, true)])
    }

    func testEveryKindOfMarkKeepsItsValueWhenSent() {
        let typed = String(repeating: "é", count: 300) + "```go\nx```", code = typed.utf16.count - 1
        let marks: [ChatTextInputAttribute] = [
            .bold(4 ..< 5), .italic(5 ..< 6), .pre(6 ..< 7, "swift"), .pre(8 ..< 9, ""), .pre(10 ..< 11, "swift"), .code(7 ..< 8),
            .strikethrough(9 ..< 10), .uid(4 ..< 5, 7), .uid(5 ..< 6, 8), .url(9 ..< 10, "a"), .url(11 ..< 12, "b"), .spoiler(11 ..< 12),
            .underline(12 ..< 13), .animated(2 ..< 4, "😀", 42, nil, nil), .date(12 ..< 13, 1, format: .dateAndTime), .date(13 ..< 14, 2, format: nil),
            .quote(2 ..< 5, true), .quote(5 ..< 14, false), .analyticsExcluded(0 ..< 14)
        ]
        let draft = ChatTextInputState(inputText: typed + " 😀abcdefghijkl", selectionRange: 0 ..< 0,
                                       attributes: marks.map { $0.updateRange($0.range.lowerBound + code ..< $0.range.upperBound + code) })
        let sent = draft.subInputState(from: NSMakeRange(300, draft.inputText.utf16.count - 302))
        XCTAssertEqual(sent.inputText, "x 😀abcdefghij")
        XCTAssertEqual(sent.attributes, (marks + [.pre(0 ..< 1, "go")]).sorted())
    }

    func testListContinuationDistinguishesCodeFromOtherMarkdown() {
        let paragraph = "Try **this** plan and see __emphasis__ works.\n"
        let prefix = String(repeating: paragraph, count: 70)
        let item = NSAttributedString(string: prefix + "8. Task 😀")
        let next = continueBulletListIfNeeded(text: item, insertionPoint: item.length)
        XCTAssertEqual(next?.0.string, item.string + "\n9. ")
        XCTAssertEqual(next?.1, item.length + 4)
        let fenced = NSAttributedString(string: "```\n" + item.string)
        XCTAssertNil(continueBulletListIfNeeded(text: fenced, insertionPoint: fenced.length))
        let inline = NSAttributedString(string: "word `code --")
        XCTAssertTrue(isInsideCode(inline, range: NSRange(location: inline.length - 2, length: 2)))
        let plain = NSAttributedString(string: "word **bold** --")
        XCTAssertFalse(isInsideCode(plain, range: NSRange(location: plain.length - 2, length: 2)))
    }

    func testListAndDashConversionAfterManyMarkdownRanges() throws {
        let line = "Try **this** plan and `code` __now__ ☕️.\u{2028}"
        let prefix = String(repeating: line, count: 90)
        let list = NSAttributedString(string: prefix + "3. Task 😀")
        let next = try XCTUnwrap(continueBulletListIfNeeded(text: list, insertionPoint: list.length))
        XCTAssertEqual(next.0.string, list.string + "\n4. ")
        XCTAssertEqual(next.1, next.0.length)

        let fenced = NSAttributedString(string: prefix + "```swift\u{fffc}value\n3. Task 😀")
        XCTAssertNil(continueBulletListIfNeeded(text: fenced, insertionPoint: fenced.length))
        for (suffix, inCode) in [("plain --", false), ("`code --", true), ("||hidden|| --", false), ("```\ncode\n``` --", false)] {
            let draft = NSAttributedString(string: prefix + suffix)
            XCTAssertEqual(isInsideCode(draft, range: NSMakeRange(draft.length - 2, 2)), inCode)
        }
    }

    func testSendingMarkdownTrimsFormattingToTheRemainingText() {
        let empty = send("**   **")
        XCTAssertEqual(empty.inputText, "")
        XCTAssertTrue(empty.attributes.isEmpty)
        XCTAssertTrue(empty.messageTextEntities([]).isEmpty)

        let surrounded = send("** \t ** __🚉__ ||  ||")
        XCTAssertEqual(surrounded.inputText, "🚉")
        XCTAssertEqual(surrounded.attributes, [.italic(0 ..< 2)])
        XCTAssertEqual(surrounded.messageTextEntities([]).map(\.range), [0 ..< 2])
    }

    private func expanded(_ text: String, _ marks: [ChatTextInputAttribute] = []) -> String {
        ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: marks).expandingEmojiShortcuts(handle: emojiShortcutsHandle).inputText
    }

    func testEveryShortcutExpandsInTheDraftSentByTheComposer() throws {
        let table = try String(contentsOf: URL(fileURLWithPath: #filePath + "/../../../../../rust/emoji-glyphs/src/shortcuts.txt").standardized, encoding: .utf8)
        let pairs = table.split(separator: "\n").map { $0.split(separator: " ").map(String.init) }
        XCTAssertGreaterThan(pairs.count, 1100)
        XCTAssertEqual(expanded(pairs.map { $0[0] }.joined(separator: " ")), pairs.map { $0[1] }.joined(separator: " "))
    }

    func testShortcutsRespectExplicitAndTypedLiteralsAtUTF16Offsets() {
        let prefix = String(repeating: "Meet Alice at noon. 👩‍💻 e\u{301} 東京 ", count: 80)
        let text = prefix + "XD :) <3 :smile: :joy: hello"
        let heart = (text as NSString).range(of: "<3").location
        for mark in [ChatTextInputAttribute.code(heart ..< heart + 2), .url(heart ..< heart + 1, "link"), .uid(heart ..< heart + 2, 1), .pre(heart ..< heart + 2, nil)] {
            XCTAssertEqual(expanded(text, [mark]), prefix + "😆 🙂 <3 😄 😂 hello")
        }
        XCTAssertEqual(expanded("👋 :smile: :joy: :P :smile: end", [.code(20 ..< 27), .code(12 ..< 13)]), "👋 😄 :joy: 😛 :smile: end")
        XCTAssertEqual(expanded("🙂\u{2028}` :P `\u{fffc}```\n :joy: \n``` :)"), "🙂\n` :P `\u{fffc}```\n :joy: \n``` 🙂")
        XCTAssertEqual(expanded(":)\u{00a0}:smile:\t<3\r\n:joy:\u{2028}XD\u{3000}:-)! 👩🏾‍🚀:) :D! :)b e\u{301} :P"), "🙂\u{00a0}😄\t❤️\r\n😂\n😆\u{3000}:-)! 👩🏾‍🚀:) :D! :)b e\u{301} 😛")
    }
}
