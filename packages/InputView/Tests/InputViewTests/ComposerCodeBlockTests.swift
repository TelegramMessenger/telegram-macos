import XCTest
@testable import InputView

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
            default:
                return nil
            }
        }.sorted { ($0.range.lowerBound, $0.kind) < ($1.range.lowerBound, $1.kind) }
    }

    private func editAndSave(_ state: ChatTextInputState) -> ChatTextInputState {
        let box = state.makeAttributeString(addPreAsBlock: true)
        let edited = ChatTextInputState(inputText: box.string, selectionRange: 0 ..< 0, attributes: chatTextAttributes(from: box))
        return edited.subInputState(from: NSMakeRange(0, box.length))
    }

    private func send(_ text: String) -> ChatTextInputState {
        let state = ChatTextInputState(inputText: text)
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

    func testTypedFencesOfDifferentLengthKeepTheExtraBackticks() {
        let longer = send("```a````")
        XCTAssertEqual(longer.inputText, "a`")
        XCTAssertEqual(entities(longer), [Entity(kind: "pre", range: 0 ..< 2, value: "")])
        let long = send("`````\na ``` b\n`````")
        XCTAssertEqual(long.inputText, "a ``` b")
        XCTAssertEqual(entities(long), [Entity(kind: "pre", range: 0 ..< 7, value: "")])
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
}
