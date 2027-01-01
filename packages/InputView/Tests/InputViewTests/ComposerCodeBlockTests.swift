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

    private func assertSent(_ input: String, with attributes: [ChatTextInputAttribute]? = nil, as text: String,
                            _ expected: [ChatTextInputAttribute], file: StaticString = #filePath, line: UInt = #line) {
        let sent = attributes.map { send(ChatTextInputState(inputText: input, selectionRange: 0 ..< 0, attributes: $0)) } ?? send(input)
        XCTAssertEqual(sent.inputText, text, file: file, line: line)
        XCTAssertEqual(sent.attributes, expected, file: file, line: line)
        XCTAssertTrue(sent.attributes.allSatisfy { $0.range.upperBound <= sent.inputText.utf16.count }, file: file, line: line)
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
    }

    func testTypedFenceOnItsOwnLineSendsJustTheCode() {
        assertSent("text\n```\nlet a = 1\nlet b = 2\n```", as: "text\nlet a = 1\nlet b = 2", [.pre(5 ..< 24, "")])
    }

    func testAnUnclosedInlineMarkerStopsAtTheNewlineBeforeTheNextPair() {
        assertSent("**first\n**second** and **third**", as: "**first\nsecond and third", [.bold(8 ..< 14), .bold(19 ..< 24)])
    }

    func testTypedFirstLineIsALanguageOnlyWhenItLooksLikeOne() {
        assertSent("```swift\nlet a = 1```", as: "let a = 1", [.pre(0 ..< 9, "swift")])
        assertSent("```c++\nint a;```", as: "int a;", [.pre(0 ..< 6, "c++")])
        assertSent("```hello world\nfoo\n```", as: "hello world\nfoo", [.pre(0 ..< 15, "")])
        assertSent("```abc\n```", as: "abc", [.pre(0 ..< 3, "")])
        XCTAssertEqual(send("```print()\nx```").inputText, "print()\nx")
    }

    func testTypedFencesNextToLettersAndBrackets() {
        assertSent("hey```abc```", as: "heyabc", [.pre(3 ..< 6, "")])
        assertSent("(```abc```)", as: "(abc)", [.pre(1 ..< 4, "")])
        assertSent("```a```b ```c```", as: "ab c", [.pre(0 ..< 1, ""), .pre(3 ..< 4, "")])
    }

    func testEntityImmediatelyAfterATypedFenceUsesTheSentRange() {
        assertSent("```a```bold", with: [.bold(7 ..< 11)], as: "abold", [.bold(1 ..< 5), .pre(0 ..< 1, "")])
    }

    func testLinkAfterTwoTypedFencesUsesSentUTF16Offsets() {
        let prefix = "```swift\n😀``` and ```x```"
        let text = prefix + "link"
        let url = "https://example.org"
        assertSent(text, with: [.url(prefix.utf16.count ..< text.utf16.count, url)], as: "😀 and xlink",
                   [.pre(0 ..< 2, "swift"), .pre(7 ..< 8, ""), .url(8 ..< 12, url)])
    }

    func testTypedFencesOfDifferentLengthKeepTheExtraBackticks() {
        assertSent("```a````", as: "a`", [.pre(0 ..< 2, "")])
        assertSent("`````\na ``` b\n`````", as: "a ``` b", [.pre(0 ..< 7, "")])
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

        assertSent("**\u{3000}Hi** __👩‍💻\u{a0}__", as: "Hi 👩‍💻", [.bold(0 ..< 2), .italic(3 ..< 8)])
        assertSent("**\u{600} **", as: "\u{600}", [.bold(0 ..< 1)])
    }

    func testSendingInterleavedMarkdownKeepsLinksAndEnclosingQuotesAtTheirUTF16Offsets() {
        let inputRow = "😀 **one** __two__ ```swift\nx``` end"
        let sentRow = "😀 one __two__ x end"
        let count = 24
        let text = Array(repeating: inputRow, count: count).joined(separator: "\n")
        let expected = Array(repeating: sentRow, count: count).joined(separator: "\n")
        func span(_ token: String, in row: String, at index: Int) -> Range<Int> {
            let range = (row as NSString).range(of: token)
            let start = index * (row.utf16.count + 1) + range.location
            return start ..< start + range.length
        }
        for quoted in [false, true] {
            var input = [ChatTextInputAttribute]()
            var output = [ChatTextInputAttribute]()
            for i in 0 ..< count {
                let url = "https://example.org/\(i)"
                input.append(.url(span("two", in: inputRow, at: i), url))
                input.append(.underline(span("end", in: inputRow, at: i)))
                output.append(.bold(span("one", in: sentRow, at: i)))
                output.append(.url(span("two", in: sentRow, at: i), url))
                output.append(.pre(span("x", in: sentRow, at: i), "swift"))
                output.append(.underline(span("end", in: sentRow, at: i)))
                if quoted {
                    input.append(.quote(span("```swift\nx```", in: inputRow, at: i), true))
                    output.append(.quote(span("x", in: sentRow, at: i), true))
                }
            }
            if quoted {
                input.append(.analyticsExcluded(0 ..< 2))
                output.append(.analyticsExcluded(0 ..< expected.utf16.count))
            }
            assertSent(text, with: input, as: expected, output.sorted())
        }
    }

    func testExplicitLinkInsideSecondMarkdownSpanSurvivesSending() {
        let url = "https://example.org"
        assertSent("**one** __two__", with: [.url(10 ..< 13, url)], as: "one __two__", [.bold(0 ..< 3), .url(6 ..< 9, url)])
    }

    func testOnlyTheLinkedSpanIsExcludedFromConsecutiveMarkdown() {
        let url = "https://example.org"
        assertSent("**😀** __two__ ~~three~~", with: [.url(17 ..< 22, url)], as: "😀 two ~~three~~",
                   [.bold(0 ..< 2), .italic(3 ..< 6), .url(9 ..< 14, url)])
    }

    func testFormattingOnSeparatorDoesNotCancelNeighboringMarkdown() {
        assertSent("**😀** __two__", with: [.underline(6 ..< 7)], as: "😀 two", [.bold(0 ..< 2), .italic(3 ..< 6), .underline(2 ..< 3)])
    }

    func testLinkOnPunctuationAfterTypedFenceKeepsItsSentPosition() {
        let url = "https://example.org"
        assertSent("```\nabc```. More", with: [.url(10 ..< 16, url)], as: "abc. More", [.pre(0 ..< 3, ""), .url(3 ..< 9, url)])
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

    func testSendingLongPlainTextKeepsFormattingAndFindsEachTrailingDelimiter() {
        let prefix = String(repeating: "🌏 hello ", count: 400)
        let start = prefix.utf16.count
        let span = start ..< start + 2
        let cases: [(String, ChatTextInputAttribute)] = [
            ("**", .bold(span)), ("__", .italic(span)), ("~~", .strikethrough(span)),
            ("||", .spoiler(span)), ("`", .code(span))
        ]
        for (marker, attribute) in cases {
            assertSent(prefix + marker + "😀" + marker, as: prefix + "😀", [attribute])
        }
        assertSent(" " + prefix + "\u{2028}😀  ", with: [.underline(1 ..< 3)], as: prefix + "\n😀", [.underline(0 ..< 2)])
    }

    func testUnformattedASCIISlicesTrimOnlyOuterWhitespace() {
        let whitespace = " \t\n\u{b}\u{c}\r\n"
        let text = whitespace + "a" + whitespace + "b" + whitespace
        XCTAssertEqual(send(text).inputText, "a" + whitespace + "b")
        XCTAssertEqual(send(whitespace).inputText, "")
        assertSent(whitespace + "**abc**" + whitespace, as: "abc", [.bold(0 ..< 3)])
    }

    func testPlainAndAttributedDraftsProjectTheSameUTF16Selection() {
        let sample = "  🌎 **bold** \u{2028}Cafe\u{301}  "
        let end = sample.utf16.count
        let plain = ChatTextInputState(inputText: sample + "x")
        let styled = ChatTextInputState(inputText: sample + "x", selectionRange: 0 ..< 0, attributes: [.bold(end ..< end + 1)])
        for start in 0 ... end {
            for stop in start ... end {
                let range = NSRange(location: start, length: stop - start)
                let actual = plain.subInputState(from: range)
                let expected = styled.subInputState(from: range)
                XCTAssertEqual(actual.inputText, expected.inputText)
                XCTAssertEqual(actual.attributes, expected.attributes)
                XCTAssertEqual(actual.selectionRange, expected.selectionRange)
            }
        }
    }

    func testUnformattedUnicodeMatchesAttributedTrimmingAtGraphemeEdges() {
        let samples = [
            "  中文  ", "🌏\u{2028}東京\u{fffc}niño", " \u{301}a \u{301} ", " \u{fe0f}x\r\n",
            "\u{3000}☕️\u{a0}", "אבגד\u{200b}\u{205f}", " \u{301}**hi**\u{2009}", "x\u{fffc}\u{301}",
            "  👩‍💻\t", "\u{2028}\u{fffc}\u{2028}", "  \u{301} ", "𝄞\u{0000}text"
        ]
        for sample in samples {
            let end = sample.utf16.count
            let rich = ChatTextInputState(inputText: sample + "x", selectionRange: 0 ..< 0, attributes: [.bold(end ..< end + 1)])
            let expected = rich.subInputState(from: NSRange(location: 0, length: end))
            let plain = send(sample)
            XCTAssertEqual(Array(plain.inputText.utf16), Array(expected.inputText.utf16), sample.debugDescription)
            XCTAssertEqual(plain.attributes, expected.attributes)
        }
    }

    func testFenceAroundPastedFormattingSendsACodeBlock() {
        assertSent("```\nbold text\n```", with: [.bold(4 ..< 8)], as: "bold text", [.pre(0 ..< 9, "")])
        assertSent("```swift\nlet x = `1`\n```", with: [.italic(9 ..< 12), .url(13 ..< 14, "https://telegram.org"), .code(18 ..< 19)],
                   as: "let x = `1`", [.pre(0 ..< 11, "swift")])
    }

    func testBackticksAroundPastedFormattingSendInlineCode() {
        assertSent("say `hello world` now", with: [.bold(5 ..< 10), .code(11 ..< 16)], as: "say hello world now", [.code(4 ..< 15)])
        assertSent("`docs`", with: [.url(1 ..< 5, "https://telegram.org")], as: "docs", [.code(0 ..< 4)])
    }

    func testQuoteAroundACodeBlockWithPastedFormattingIsKept() {
        assertSent("quote\n```\nbold\n```", with: [.quote(0 ..< 18, false), .bold(10 ..< 14)],
                   as: "quote\nbold", [.pre(6 ..< 10, ""), .quote(0 ..< 10, false)])
    }

    func testInlineMarkdownInsideAQuoteIsParsed() {
        assertSent("😀\n**bold** ||hidden|| `code`\n__after__", with: [.quote(3 ..< 29, false)], as: "😀\nbold hidden code\nafter",
                   [.quote(3 ..< 19, false), .bold(3 ..< 7), .spoiler(8 ..< 14), .code(15 ..< 19), .italic(20 ..< 25)].sorted())
    }

    func testEveryInlineCodeSpanDropsItsPastedFormatting() {
        assertSent("`a` `b`", with: [.bold(1 ..< 2), .italic(5 ..< 6)], as: "a b", [.code(0 ..< 1), .code(2 ..< 3)])
    }

    func testFormattingAcrossTheBackticksKeepsThemLiteral() {
        assertSent("`hello` world", with: [.bold(3 ..< 10)], as: "`hello` world", [.bold(3 ..< 10)])
        assertRoundTrip("```\nquoted\n```", [.quote(4 ..< 10, true)])
        assertSent("**bold**", with: [.italic(2 ..< 6)], as: "**bold**", [.italic(2 ..< 6)])
    }
}
