import Foundation
import XCTest
@testable import InputView
@testable import ChatInputText

final class ComposerCodeBlockTests: XCTestCase {
    private struct Entity: Equatable {
        let kind: String
        let range: Range<Int>
        let value: String
    }

    private func entities(_ state: ChatTextInputState) -> [Entity] {
        return state.attributes.compactMap { attribute -> Entity? in
            switch attribute {
            case let .pre(range, language):
                return Entity(kind: "pre", range: range, value: language ?? "")
            case let .quote(range, collapsed):
                return Entity(kind: "quote", range: range, value: collapsed ? "collapsed" : "")
            case let .bold(range):
                return Entity(kind: "bold", range: range, value: "")
            case let .code(range):
                return Entity(kind: "code", range: range, value: "")
            case let .italic(range):
                return Entity(kind: "italic", range: range, value: "")
            case let .url(range, url):
                return Entity(kind: "url", range: range, value: url)
            default:
                return nil
            }
        }.sorted { ($0.range.lowerBound, $0.kind) < ($1.range.lowerBound, $1.kind) }
    }

    private func editAndSave(_ state: ChatTextInputState) -> ChatTextInputState {
        let box = state.textInputState().fencingPreBlocks.textInputState()
        return box.subInputState(from: NSMakeRange(0, box.inputText.utf16.count))
    }

    private func send(_ text: String) -> ChatTextInputState {
        let state = ChatTextInputState(inputText: text)
        return state.subInputState(from: NSMakeRange(0, (text as NSString).length))
    }

    private func send(_ text: String, _ attributes: [ChatTextInputAttribute]) -> ChatTextInputState {
        let state = ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: attributes)
        return state.subInputState(from: NSMakeRange(0, (text as NSString).length))
    }

    private func assertRoundTrip(_ text: String, _ attributes: [ChatTextInputAttribute], file: StaticString = #filePath, line: UInt = #line) {
        let original = ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: attributes)
        let once = editAndSave(original)
        XCTAssertEqual(once.inputText, text, file: file, line: line)
        XCTAssertEqual(entities(once), entities(original), file: file, line: line)
        let twice = editAndSave(once)
        XCTAssertEqual(twice.inputText, text, file: file, line: line)
        XCTAssertEqual(entities(twice), entities(original), file: file, line: line)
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

    func testEditingKeepsTheTextOfABlockWhoseLanguageAFenceCannotName() {
        for language in ["Visual Basic", "C/C++", "a`b"] {
            for code in ["x", "x\ny"] {
                let text = "quoted\n" + code + "\nafter"
                let pre = 7 ..< 7 + code.utf16.count
                for quotes in [[], [ChatTextInputAttribute.quote(0 ..< text.utf16.count, false)]] {
                    let saved = editAndSave(ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: quotes + [.pre(pre, language)]))
                    XCTAssertEqual(saved.inputText, text)
                    XCTAssertEqual(entities(saved), quotes.map { Entity(kind: "quote", range: $0.range, value: "") } + [Entity(kind: "pre", range: pre, value: "")])
                }
            }
        }
    }

    func testTypedFenceOnItsOwnLineSendsJustTheCode() {
        let state = send("text\n```\nlet a = 1\nlet b = 2\n```")
        XCTAssertEqual(state.inputText, "text\nlet a = 1\nlet b = 2")
        XCTAssertEqual(entities(state), [Entity(kind: "pre", range: 5 ..< 24, value: "")])
    }

    func testAnUnclosedInlineMarkerStopsAtTheNewlineBeforeTheNextPair() {
        let state = send("**first\n**second** and **third**")
        XCTAssertEqual(state.inputText, "**first\nsecond and third")
        XCTAssertEqual(entities(state), [Entity(kind: "bold", range: 8 ..< 14, value: ""), Entity(kind: "bold", range: 19 ..< 24, value: "")])
    }

    func testTypedFirstLineIsALanguageOnlyWhenItLooksLikeOne() {
        XCTAssertEqual(entities(send("```swift\nlet a = 1```")), [Entity(kind: "pre", range: 0 ..< 9, value: "swift")])
        XCTAssertEqual(entities(send("```c++\nint a;```")), [Entity(kind: "pre", range: 0 ..< 6, value: "c++")])
        let label = send("```hello world\nfoo\n```")
        XCTAssertEqual(label.inputText, "hello world\nfoo")
        XCTAssertEqual(entities(label), [Entity(kind: "pre", range: 0 ..< 15, value: "")])
        let only = send("```abc\n```")
        XCTAssertEqual(only.inputText, "abc")
        XCTAssertEqual(entities(only), [Entity(kind: "pre", range: 0 ..< 3, value: "")])
        XCTAssertEqual(send("```print()\nx```").inputText, "print()\nx")
    }

    func testTypedFencesNextToLettersAndBrackets() {
        let glued = send("hey```abc```")
        XCTAssertEqual(glued.inputText, "heyabc")
        XCTAssertEqual(entities(glued), [Entity(kind: "pre", range: 3 ..< 6, value: "")])
        let bracket = send("(```abc```)")
        XCTAssertEqual(bracket.inputText, "(abc)")
        XCTAssertEqual(entities(bracket), [Entity(kind: "pre", range: 1 ..< 4, value: "")])
        let two = send("```a```b ```c```")
        XCTAssertEqual(two.inputText, "ab c")
        XCTAssertEqual(entities(two), [Entity(kind: "pre", range: 0 ..< 1, value: ""), Entity(kind: "pre", range: 3 ..< 4, value: "")])
    }

    func testEntityImmediatelyAfterATypedFenceUsesTheSentRange() {
        let text = "```a```bold"
        let draft = ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: [.bold(7 ..< 11)])
        let sent = draft.subInputState(from: NSRange(location: 0, length: text.utf16.count))
        XCTAssertEqual(sent.inputText, "abold")
        XCTAssertEqual(sent.attributes, [.bold(1 ..< 5), .pre(0 ..< 1, "")])
    }

    func testLinkAfterTwoTypedFencesUsesSentUTF16Offsets() {
        let prefix = "```swift\n😀``` and ```x```"
        let text = prefix + "link"
        let url = "https://example.org"
        let draft = ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: [.url(prefix.utf16.count ..< text.utf16.count, url)])
        let sent = draft.subInputState(from: NSRange(location: 0, length: text.utf16.count))
        XCTAssertEqual(sent.inputText, "😀 and xlink")
        XCTAssertEqual(sent.attributes, [.pre(0 ..< 2, "swift"), .pre(7 ..< 8, ""), .url(8 ..< 12, url)])
    }

    func testTypedFencesOfDifferentLengthKeepTheExtraBackticks() {
        let longer = send("```a````")
        XCTAssertEqual(longer.inputText, "a`")
        XCTAssertEqual(entities(longer), [Entity(kind: "pre", range: 0 ..< 2, value: "")])
        let long = send("`````\na ``` b\n`````")
        XCTAssertEqual(long.inputText, "a ``` b")
        XCTAssertEqual(entities(long), [Entity(kind: "pre", range: 0 ..< 7, value: "")])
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

        let padded = send("**\u{3000}Hi** __👩‍💻\u{a0}__")
        XCTAssertEqual(padded.inputText, "Hi 👩‍💻")
        XCTAssertEqual(padded.attributes, [.bold(0 ..< 2), .italic(3 ..< 8)])

        let joined = send("**\u{600} **")
        XCTAssertEqual(joined.inputText, "\u{600}")
        XCTAssertEqual(joined.attributes, [.bold(0 ..< 1)])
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
            let draft = ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: input)
            let sent = draft.subInputState(from: NSMakeRange(0, text.utf16.count))
            XCTAssertEqual(sent.inputText, expected)
            XCTAssertEqual(sent.attributes, output.sorted())
        }
    }

    func testExplicitLinkInsideSecondMarkdownSpanSurvivesSending() {
        let text = "**one** __two__"
        let url = "https://example.org"
        let draft = ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: [.url(10 ..< 13, url)])
        let sent = draft.subInputState(from: NSRange(location: 0, length: text.utf16.count))
        XCTAssertEqual(sent.inputText, "one __two__")
        XCTAssertEqual(sent.attributes, [.bold(0 ..< 3), .url(6 ..< 9, url)])
        XCTAssertTrue(sent.attributes.allSatisfy { $0.range.upperBound <= sent.inputText.utf16.count })
    }

    func testOnlyTheLinkedSpanIsExcludedFromConsecutiveMarkdown() {
        let text = "**😀** __two__ ~~three~~"
        let url = "https://example.org"
        let draft = ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: [.url(17 ..< 22, url)])
        let sent = draft.subInputState(from: NSRange(location: 0, length: text.utf16.count))
        XCTAssertEqual(sent.inputText, "😀 two ~~three~~")
        XCTAssertEqual(sent.attributes, [.bold(0 ..< 2), .italic(3 ..< 6), .url(9 ..< 14, url)])
    }

    func testFormattingOnSeparatorDoesNotCancelNeighboringMarkdown() {
        let text = "**😀** __two__"
        let draft = ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: [.underline(6 ..< 7)])
        let sent = draft.subInputState(from: NSRange(location: 0, length: text.utf16.count))
        XCTAssertEqual(sent.inputText, "😀 two")
        XCTAssertEqual(sent.attributes.sorted { $0.range.lowerBound < $1.range.lowerBound }, [.bold(0 ..< 2), .underline(2 ..< 3), .italic(3 ..< 6)])
    }

    func testLinkOnPunctuationAfterTypedFenceKeepsItsSentPosition() {
        let text = "```\nabc```. More"
        let url = "https://example.org"
        let draft = ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: [.url(10 ..< 16, url)])
        let sent = draft.subInputState(from: NSRange(location: 0, length: text.utf16.count))
        XCTAssertEqual(sent.inputText, "abc. More")
        XCTAssertEqual(sent.attributes, [.pre(0 ..< 3, ""), .url(3 ..< 9, url)])
    }

    func testDraftWithoutBackticksKeepsExplicitLiteralRanges() {
        let text = "🙂 code link user pre **bold**"
        let attributes: [ChatTextInputAttribute] = [.code(3 ..< 7), .url(8 ..< 12, "https://example.org"), .uid(13 ..< 17, 1), .pre(18 ..< 21, nil)]
        let state = ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: attributes)
        XCTAssertEqual(state.literalRanges, state.attributes.map { NSRange(location: $0.range.lowerBound, length: $0.range.count) })
    }

    func testLiteralRangesNormalizeComposerLineBreaksWithoutShiftingUnicodeRanges() {
        let normalized = ChatTextInputState(inputText: "🙂\n`first`\n`second`.")
        let draft = ChatTextInputState(inputText: "🙂\u{2028}`first`\u{fffc}`second`.")
        XCTAssertEqual(normalized.literalRanges.count, 2)
        XCTAssertEqual(draft.literalRanges, normalized.literalRanges)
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
            let sent = send(prefix + marker + "😀" + marker)
            XCTAssertEqual(sent.inputText, prefix + "😀")
            XCTAssertEqual(sent.attributes, [attribute])
        }
        let text = " " + prefix + "\u{2028}😀  "
        let draft = ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: [.underline(1 ..< 3)])
        let plain = draft.subInputState(from: NSRange(location: 0, length: text.utf16.count))
        XCTAssertEqual(plain.inputText, prefix + "\n😀")
        XCTAssertEqual(plain.attributes, [.underline(0 ..< 2)])
    }

    func testUnformattedASCIISlicesTrimOnlyOuterWhitespace() {
        let whitespace = " \t\n\u{b}\u{c}\r\n"
        let text = whitespace + "a" + whitespace + "b" + whitespace
        XCTAssertEqual(send(text).inputText, "a" + whitespace + "b")
        XCTAssertEqual(send(whitespace).inputText, "")
        let marked = send(whitespace + "**abc**" + whitespace)
        XCTAssertEqual(marked.inputText, "abc")
        XCTAssertEqual(marked.attributes, [.bold(0 ..< 3)])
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

    func testLiteralRangesCoverCodeLinksAndTypedCode() {
        let text = "x 8) ```\ny = max(a, B)\n``` and `D:` :)"
        let state = ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: [.code(0 ..< 1), .url(2 ..< 4, "https://telegram.org")])
        let nsText = text as NSString
        let ranges = state.literalRanges.map { nsText.substring(with: $0) }
        XCTAssertTrue(ranges.contains("x"))
        XCTAssertTrue(ranges.contains("8)"))
        XCTAssertTrue(ranges.contains("\ny = max(a, B)\n"))
        XCTAssertTrue(ranges.contains("D:"))
        XCTAssertFalse(ranges.contains { $0.contains(":)") })
    }

    func testFenceAroundPastedFormattingSendsACodeBlock() {
        let plain = send("```\nbold text\n```", [.bold(4 ..< 8)])
        XCTAssertEqual(plain.inputText, "bold text")
        XCTAssertEqual(entities(plain), [Entity(kind: "pre", range: 0 ..< 9, value: "")])

        let text = "```swift\nlet x = `1`\n```"
        let language = send(text, [.italic(9 ..< 12), .url(13 ..< 14, "https://telegram.org"), .code(18 ..< 19)])
        XCTAssertEqual(language.inputText, "let x = `1`")
        XCTAssertEqual(entities(language), [Entity(kind: "pre", range: 0 ..< 11, value: "swift")])
    }

    func testBackticksAroundPastedFormattingSendInlineCode() {
        let state = send("say `hello world` now", [.bold(5 ..< 10), .code(11 ..< 16)])
        XCTAssertEqual(state.inputText, "say hello world now")
        XCTAssertEqual(entities(state), [Entity(kind: "code", range: 4 ..< 15, value: "")])
        let link = send("`docs`", [.url(1 ..< 5, "https://telegram.org")])
        XCTAssertEqual(link.inputText, "docs")
        XCTAssertEqual(entities(link), [Entity(kind: "code", range: 0 ..< 4, value: "")])
    }

    func testQuoteAroundACodeBlockWithPastedFormattingIsKept() {
        let block = send("quote\n```\nbold\n```", [.quote(0 ..< 18, false), .bold(10 ..< 14)])
        XCTAssertEqual(block.inputText, "quote\nbold")
        XCTAssertEqual(entities(block), [Entity(kind: "quote", range: 0 ..< 10, value: ""), Entity(kind: "pre", range: 6 ..< 10, value: "")])
    }

    func testInlineMarkdownInsideAQuoteIsParsed() {
        let state = send("😀\n**bold** ||hidden|| `code`\n__after__", [.quote(3 ..< 29, false)])
        XCTAssertEqual(state.inputText, "😀\nbold hidden code\nafter")
        XCTAssertEqual(state.attributes, [.quote(3 ..< 19, false), .bold(3 ..< 7), .spoiler(8 ..< 14), .code(15 ..< 19), .italic(20 ..< 25)].sorted())
    }

    func testEveryInlineCodeSpanDropsItsPastedFormatting() {
        let state = send("`a` `b`", [.bold(1 ..< 2), .italic(5 ..< 6)])
        XCTAssertEqual(state.inputText, "a b")
        XCTAssertEqual(entities(state), [Entity(kind: "code", range: 0 ..< 1, value: ""), Entity(kind: "code", range: 2 ..< 3, value: "")])
    }

    func testFormattingAcrossTheBackticksKeepsThemLiteral() {
        let inline = send("`hello` world", [.bold(3 ..< 10)])
        XCTAssertEqual(inline.inputText, "`hello` world")
        XCTAssertEqual(entities(inline), [Entity(kind: "bold", range: 3 ..< 10, value: "")])
        assertRoundTrip("```\nquoted\n```", [.quote(4 ..< 10, true)])
        let bold = send("**bold**", [.italic(2 ..< 6)])
        XCTAssertEqual(bold.inputText, "**bold**")
        XCTAssertEqual(entities(bold), [Entity(kind: "italic", range: 2 ..< 6, value: "")])
    }
}
