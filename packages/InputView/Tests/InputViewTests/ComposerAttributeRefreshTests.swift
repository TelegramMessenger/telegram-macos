import Foundation
import XCTest
@testable import InputView
@testable import ChatInputText
import Colors
import PlatformServices
import LoomCore

class ComposerAttributeRefreshTests: XCTestCase {
    func testSendingAdjacentDatesKeepsBothTimestampsAcrossFormattingRuns() {
        let draft = ChatTextInputState(inputText: "😀MonTue", selectionRange: 0 ..< 0, attributes: [
            .date(2 ..< 5, 1_700_000_000), .date(5 ..< 8, 1_700_086_400), .bold(3 ..< 6)
        ])
        let sent = draft.subInputState(from: NSMakeRange(0, draft.inputText.utf16.count))
        XCTAssertEqual(sent.inputText, draft.inputText)
        XCTAssertEqual(sent.attributes, draft.attributes)
        let entities = sent.messageTextEntities([]).compactMap { entity -> ChatTextInputAttribute? in
            if case let .FormattedDate(_, date) = entity.type {
                return .date(entity.range, date)
            }
            return nil
        }
        XCTAssertEqual(entities, [.date(2 ..< 5, 1_700_000_000), .date(5 ..< 8, 1_700_086_400)])
    }

    func testProjectingStyledTextPreservesWholeCodeAndQuoteRanges() {
        let text = NSMutableAttributedString(string: "prefix 🧑‍💻 code tail")
        let range = (text.string as NSString).range(of: "🧑‍💻 code")
        let span = range.location ..< NSMaxRange(range)
        text.addAttribute(.font, value: LoomFont.systemFont(ofSize: 13), range: NSRange(location: 0, length: text.length))
        text.addAttribute(.foregroundColor, value: PlatformColor(0xff0000).ink, range: NSRange(location: range.location + 1, length: 3))
        text.addAttribute(TextInputAttributes.bold, value: true, range: NSRange(location: 0, length: 6))
        XCTAssertEqual(chatTextAttributes(from: text), [.bold(0 ..< 6)])
        text.addAttribute(TextInputAttributes.code, value: "swift", range: range)
        text.addAttribute(TextInputAttributes.monospace, value: true, range: range)
        XCTAssertEqual(chatTextAttributes(from: text), [.bold(0 ..< 6), .pre(span, "swift")])
        text.addAttribute(TextInputAttributes.quote, value: TextInputTextQuoteAttribute(collapsed: true), range: range)
        XCTAssertEqual(chatTextAttributes(from: text), [.bold(0 ..< 6), .pre(span, "swift"), .quote(span, true)])
        text.removeAttribute(TextInputAttributes.code, range: range)
        text.removeAttribute(TextInputAttributes.monospace, range: range)
        XCTAssertEqual(chatTextAttributes(from: text), [.bold(0 ..< 6), .quote(span, true)])
    }

    func testDraftEqualityIncludesSelectionAndEntitiesButIgnoresDisplayColors() {
        let draft = ChatTextInputState(inputText: "a😀b", selectionRange: 1 ..< 3, attributes: [.bold(1 ..< 3)])
        let original = draft.textInputState()
        var moved = original
        moved.selectionRange = 3 ..< 3
        XCTAssertEqual(original, original)
        XCTAssertNotEqual(original, moved)

        let copy = NSMutableAttributedString(attributedString: original.storageText(fontSize: 13, textColor: .black, accentTextColor: PlatformColor(0x0000ff), spoilersRevealed: false))
        copy.addAttribute(.foregroundColor, value: PlatformColor(0xff0000).ink, range: NSRange(location: 0, length: copy.length))
        XCTAssertEqual(original, Updated_ChatTextInputState(storage: copy, selectionRange: original.selectionRange))
        XCTAssertNotEqual(original, Updated_ChatTextInputState(storage: copy, selectionRange: moved.selectionRange))
        copy.removeAttribute(TextInputAttributes.bold, range: NSRange(location: 1, length: 2))
        XCTAssertNotEqual(original, Updated_ChatTextInputState(storage: copy, selectionRange: original.selectionRange))
        let different = ChatTextInputState(inputText: "c😀b", selectionRange: draft.selectionRange, attributes: draft.attributes)
        XCTAssertNotEqual(original, different.textInputState())
    }

    func testClearFormattingOnlyChangesSelectedText() {
        let draft = ChatTextInputState(inputText: "abc😀def", selectionRange: 1 ..< 7, attributes: [
            .bold(0 ..< 8), .animated(3 ..< 5, "😀", 123, nil, nil), .analyticsExcluded(0 ..< 8)
        ])
        let state = draft.textInputState()
        let result = chatTextInputClearFormattingAttributes(state)
        XCTAssertEqual(result.selectionRange, state.selectionRange)
        XCTAssertEqual(result.string, state.string)
        XCTAssertEqual(result.attributes, [.bold(0 ..< 1), .bold(7 ..< 8), .animated(3 ..< 5, "😀", 123, nil, nil), .analyticsExcluded(0 ..< 8)])
    }

    func testLinkAndTextReplacementsKeepNeighborsAndAnalyticsExclusion() {
        let url = "https://example.org/new"
        let other = "https://example.org/old"
        let range = 2 ..< 7
        for exclusion in [nil, 0 ..< 2, 6 ..< 8] as [Range<Int>?] {
            var attributes: [ChatTextInputAttribute] = [
                .bold(0 ..< 9), .italic(3 ..< 6), .url(1 ..< 8, other),
                .animated(4 ..< 6, "😀", 42, nil, nil)
            ]
            if let exclusion { attributes.append(.analyticsExcluded(exclusion)) }
            let input = ChatTextInputState(inputText: "ab12😀3cd", selectionRange: 0 ..< 0, attributes: attributes).textInputState()
            for inherited in [false, true] {
                for label in ["x", "🚉 arrival", ""] {
                    let end = range.lowerBound + label.utf16.count
                    let linked = chatTextInputAddLinkAttribute(input, selectionRange: range, url: url, text: label, inheritedAnalyticsExclusion: inherited)
                    let replacement = Updated_ChatTextInputState(string: label, attributes: [.underline(0 ..< label.utf16.count)])
                    let translated = chatTextInputReplaceSelectedText(input, selectionRange: range, text: replacement, inheritedAnalyticsExclusion: inherited)
                    XCTAssertEqual(linked.selectionRange, range.lowerBound ..< end)
                    XCTAssertEqual(translated.selectionRange, end ..< end)
                    for state in [linked, translated] {
                        XCTAssertEqual(state.string, "ab" + label + "cd")
                        XCTAssertEqual(state.fragment(in: 0 ..< 2), input.fragment(in: 0 ..< 2))
                        XCTAssertEqual(state.fragment(in: end ..< end + 2), input.fragment(in: 7 ..< 9))
                        let inserted = state.fragment(in: range.lowerBound ..< end)
                        XCTAssertEqual(inserted.hasExcludedAnalytics, !label.isEmpty && (inherited || exclusion?.overlaps(range) == true))
                        XCTAssertFalse(inserted.attributes.contains { if case .bold = $0 { return true }; if case .animated = $0 { return true }; return false })
                    }
                    if !label.isEmpty {
                        XCTAssertTrue(linked.fragment(in: end - 1 ..< end).attributes.contains(.url(0 ..< 1, url)))
                        XCTAssertTrue(translated.fragment(in: end - 1 ..< end).attributes.contains(.underline(0 ..< 1)))
                    }
                }
            }
        }
    }

    func testALinkOnTheSameTextKeepsItsFormatting() {
        let url = "https://example.org/new"
        let input = ChatTextInputState(inputText: "ab12😀3cd", selectionRange: 2 ..< 7, attributes: [
            .quote(0 ..< 9, false), .bold(0 ..< 9), .italic(3 ..< 6), .strikethrough(2 ..< 7), .underline(6 ..< 8), .spoiler(2 ..< 3),
            .animated(4 ..< 6, "😀", 42, nil, nil), .url(1 ..< 8, "https://example.org/old"), .analyticsExcluded(6 ..< 8)
        ]).textInputState()
        let linked = chatTextInputAddLinkAttribute(input, selectionRange: 2 ..< 7, url: url, text: "12😀3")
        XCTAssertEqual(linked.string, input.string)
        XCTAssertEqual(linked.selectionRange, 2 ..< 7)
        let isLink = { (attribute: ChatTextInputAttribute) in ChatTextInputStyle.url.matches(attribute) }
        XCTAssertEqual(linked.attributes.filter(isLink), [.url(1 ..< 2, "https://example.org/old"), .url(2 ..< 7, url), .url(7 ..< 8, "https://example.org/old")])
        XCTAssertEqual(linked.attributes.filter { !isLink($0) }, input.attributes.filter { !isLink($0) })
        let other = ChatTextInputState(inputText: "abcdefgh", selectionRange: 2 ..< 6, attributes: [
            .code(0 ..< 3), .uid(3 ..< 4, 7), .date(4 ..< 5, 1_700_000_000), .pre(5 ..< 8, "swift")
        ]).textInputState()
        XCTAssertEqual(chatTextInputAddLinkAttribute(other, selectionRange: 2 ..< 6, url: url, text: "cdef").attributes.filter { !isLink($0) }, [.pre(6 ..< 8, "swift"), .code(0 ..< 2)])
    }

    func testRemoveLinkOnlyAffectsSelectionAndKeepsOtherStyles() {
        let url = "https://example.org"
        let draft = ChatTextInputState(inputText: "abcdef", selectionRange: 2 ..< 4, attributes: [.bold(0 ..< 6), .url(0 ..< 6, url)])
        let result = chatTextInputClearFormattingAttributes(draft.textInputState(), style: .url)
        XCTAssertEqual(result.attributes, [.bold(0 ..< 6), .url(0 ..< 2, url), .url(4 ..< 6, url)])
    }

    func testChangingQuoteCollapseKeepsTheSelectionAndOverlappingFormatting() throws {
        let text = "A👩‍💻 test B"
        let length = text.utf16.count
        let target = 1 ..< length - 1
        let state = Updated_ChatTextInputState(string: text, attributes: [.quote(0 ..< length, false), .bold(0 ..< 6), .italic(7 ..< 11)], selectionRange: 6 ..< 6)
        for keepSelection in [false, true] {
            let changed = chatTextInputAddQuoteAttribute(state, selectionRange: target, collapsed: true, doNotUpdateSelection: keepSelection)
            XCTAssertEqual(changed.selectionRange, keepSelection ? state.selectionRange : target)
            XCTAssertEqual(changed.string, text)
            XCTAssertEqual(changed.attributes, [.bold(0 ..< 6), .italic(7 ..< 11), .quote(0 ..< 1, false), .quote(1 ..< length - 1, true), .quote(length - 1 ..< length, false)])
        }
    }

    func testReturnInsideAListMarkerDoesNotInsertAnotherMarker() throws {
        let before = "Hello 👋\n"
        let start = before.utf16.count
        for (marker, next) in [("• ", "• "), ("- ", "- "), ("12. ", "13. "), ("009. ", "10. ")] {
            for body in ["", "👩‍💻 notes"] {
                let text = NSAttributedString(string: before + marker + body + "\nNext")
                let end = start + marker.utf16.count
                for caret in (start + 1) ..< end {
                    XCTAssertNil(continueBulletListIfNeeded(text: text, insertionPoint: caret), "\(marker) at \(caret - start)")
                }
                let (output, caret) = try XCTUnwrap(continueBulletListIfNeeded(text: text, insertionPoint: end))
                let prefix = body.isEmpty ? before : before + marker + "\n" + next
                XCTAssertEqual(output.string, prefix + body + "\nNext")
                XCTAssertEqual(caret, prefix.utf16.count)
            }
        }
    }

    func testEndingAnEmptyListItemKeepsTheFollowingParagraphSeparate() throws {
        let before = "Hello 👋\n"
        for marker in ["• ", "- ", "2. ", "007. "] {
            for separator in ["\n", "\r\n", "\u{2028}"] {
                let next = NSAttributedString(string: "Next", attributes: [TextInputAttributes.bold: true as NSNumber])
                let text = NSMutableAttributedString(string: before + marker + separator)
                text.append(next)
                let caret = (before + marker).utf16.count
                let (result, cursor) = try XCTUnwrap(continueBulletListIfNeeded(text: text, insertionPoint: caret))
                XCTAssertEqual(result.string, before + separator + next.string)
                XCTAssertEqual(cursor, before.utf16.count)
                XCTAssertEqual(result.attributedSubstring(from: NSRange(location: result.length - next.length, length: next.length)), next)
                XCTAssertEqual(text.string, before + marker + separator + next.string)
            }
        }
    }

    func testListContinuationDoesNotReachIntoThePreviousLine() {
        for separator in ["\n", "\r", "\r\n", "\u{2028}", "\u{2029}"] {
            let previous = "• Item" + separator
            let text = NSAttributedString(string: previous + "Next")
            XCTAssertNil(continueBulletListIfNeeded(text: text, insertionPoint: previous.utf16.count))
        }
    }

    func testNumberedListStopsAtLargestRepresentableNumber() {
        let last = NSAttributedString(string: "\(Int.max). item")
        XCTAssertNil(continueBulletListIfNeeded(text: last, insertionPoint: last.length))
        let empty = NSAttributedString(string: "\(Int.max). ")
        let removed = continueBulletListIfNeeded(text: empty, insertionPoint: empty.length)
        XCTAssertEqual(removed?.0.string, "")
        XCTAssertEqual(removed?.1, 0)
        let previous = NSAttributedString(string: "\(Int.max - 1). item")
        let continued = continueBulletListIfNeeded(text: previous, insertionPoint: previous.length)
        let expected = previous.string + "\n" + empty.string
        XCTAssertEqual(continued?.0.string, expected)
        XCTAssertEqual(continued?.1, expected.utf16.count)
    }
}
