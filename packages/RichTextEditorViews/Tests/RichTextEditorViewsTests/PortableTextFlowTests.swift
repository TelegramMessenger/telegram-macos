import Foundation
import LoomCore
import LoomNavigation
import LoomSignalBridge
import LoomUI
import PlatformServices
import RichTextEditorCore
import XCTest
@testable import RichTextEditorViews

final class PortableTextFlowTests: AppKitTestCase {
    private func text(_ string: String, size: CGFloat = 16, _ change: (inout LoomEditorParagraph) -> Void = { _ in }) -> NSAttributedString {
        var paragraph = LoomEditorParagraph()
        change(&paragraph)
        return NSAttributedString(string: string, attributes: [.font: LoomFont.systemFont(ofSize: size), .foregroundColor: LoomColor.black, .paragraphStyle: paragraph.attribute])
    }

    private func flow(_ string: String, width: CGFloat = 200, _ change: (inout LoomEditorParagraph) -> Void = { _ in }) -> PlatformTextFlow {
        guard let flow = Platform.textEditors?.makeFlow(text(string, change), width: width) else { preconditionFailure("The platform has a text flow") }
        return flow
    }

    private func lines(_ flow: PlatformTextFlow) -> [PlatformTextFlowLine] {
        var found: [PlatformTextFlowLine] = []
        flow.visitLines { found.append($0); return true }
        return found
    }

    func testLinesCountFromTheirParagraphAndCoverTheText() {
        let string = "Several words that wrap in a narrow column\nshort\n\nend\n", flow = flow(string, width: 120), found = lines(flow)
        XCTAssertGreaterThan(found.count, 5)
        XCTAssertEqual(found.map { (string as NSString).substring(with: NSRange(location: $0.paragraphStart + $0.range.location, length: $0.range.length)) }.joined(), string)
        XCTAssertEqual(Set(found.map(\.paragraphStart)), [0, 43, 49, 50])
        for (upper, lower) in zip(found, found.dropFirst()) { XCTAssertEqual(upper.origin.y + upper.bounds.maxY, lower.origin.y + lower.bounds.minY, accuracy: 0.01) }
        for line in found where line.bounds.width > 0 { XCTAssertTrue(line.bounds.minY < line.baseline && line.baseline < line.bounds.maxY) }
        XCTAssertGreaterThan(flow.height, found.last.map { $0.origin.y + $0.bounds.maxY } ?? 0)
    }

    func testVisitingStopsWhenItIsTold() {
        var visits = 0
        flow("a\nb\nc").visitLines { _ in visits += 1; return false }
        XCTAssertEqual(visits, 1)
        flow("").visitLines { _ in XCTFail("An empty text has no line"); return true }
    }

    func testAPointFindsItsCharacterInEveryLine() {
        for string in ["Hello wide world of words", "\u{5E9}\u{5DC}\u{5D5}\u{5DD} \u{5E2}\u{5D5}\u{5DC}\u{5DD}", "a\u{1F468}\u{200D}\u{1F469}b"] {
            let flow = flow(string, width: 90), text = string as NSString
            for line in lines(flow) where line.range.length > 0 {
                let start = line.paragraphStart + line.range.location
                var index = start
                while index < start + line.range.length {
                    let letter = text.rangeOfComposedCharacterSequence(at: index)
                    guard let box = flow.segments(in: letter).first else { XCTFail("No box at \(index)"); break }
                    if box.width > 1 {
                        let hit = line.index(CGPoint(x: box.midX - line.origin.x - line.bounds.minX, y: line.bounds.height / 2)) + line.paragraphStart
                        XCTAssertTrue(NSLocationInRange(hit, letter) || hit == NSMaxRange(letter), "\(string) \(index) \(hit)")
                    }
                    index = NSMaxRange(letter)
                }
            }
        }
    }

    func testSelectionBoxesFollowTheLinesAndAnEmptyRangeIsACaret() throws {
        let flow = flow("abc def ghi", width: 60), found = lines(flow)
        XCTAssertGreaterThan(found.count, 1)
        XCTAssertEqual(flow.segments(in: NSRange(location: 0, length: 11)).count, found.count)
        let caret = flow.segments(in: NSRange(location: 1, length: 0))
        XCTAssertEqual(caret.count, 1)
        XCTAssertEqual(caret[0].width, 0)
        XCTAssertEqual(caret[0].minX, try XCTUnwrap(flow.segments(in: NSRange(location: 0, length: 1)).first).maxX, accuracy: 0.01)
        XCTAssertEqual(flow.segments(in: NSRange(location: 0, length: 12)), [])
        XCTAssertEqual(flow.segments(in: NSRange(location: 11, length: 0)).count, 1)
        XCTAssertGreaterThan(try XCTUnwrap(self.flow("").segments(in: NSRange(location: 0, length: 0)).first).height, 0)
    }

    func testARightToLeftParagraphStartsAtTheRight() throws {
        let flow = flow("\u{5E9}\u{5DC}\u{5D5}\u{5DD}", width: 200) { $0.alignment = .right }
        let start = try XCTUnwrap(flow.segments(in: NSRange(location: 0, length: 0)).first), end = try XCTUnwrap(flow.segments(in: NSRange(location: 4, length: 0)).first)
        XCTAssertEqual(start.minX, 200, accuracy: 0.01)
        XCTAssertLessThan(end.minX, start.minX)
    }

    func testAnotherWidthWrapsAgainAndAnEditIsTold() {
        let flow = flow("Several words that wrap", width: 400), height = flow.height
        flow.width = 80
        XCTAssertGreaterThan(flow.height, height * 2)
        var edits = 0
        flow.onEdit = { edits += 1 }
        flow.text.setAttributedString(text("One"))
        XCTAssertGreaterThan(edits, 0)
        XCTAssertEqual(flow.height, height, accuracy: 0.01)
    }

    func testAnAttachmentTakesItsRoomInTheLine() throws {
        final class Badge: PlatformTextAttachment {
            let attachmentImage: AnyObject? = nil
            func attachmentBounds(for attributes: [NSAttributedString.Key: Any]) -> CGRect { CGRect(x: 0, y: -5, width: 30, height: 40) }
        }
        let content = NSMutableAttributedString(attributedString: text("ab"))
        content.insert(NSAttributedString(string: "\u{FFFC}", attributes: [.font: LoomFont.systemFont(ofSize: 16), .attachment: Badge().attribute]), at: 1)
        let flow = try XCTUnwrap(Platform.textEditors?.makeFlow(content, width: 200))
        XCTAssertEqual(try XCTUnwrap(flow.segments(in: NSRange(location: 1, length: 1)).first).width, 30, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(flow.height, 40)
    }

    func testAnEmojiAloneMakesItsLineAsHighAsTextDoes() throws {
        var attributes = CharacterAttributes()
        attributes.emoji = EmojiRef(id: "1", instanceID: "1", altText: "a")
        func height(_ runs: [TextRun]) -> CGFloat { BlockBox(paragraph: ParagraphBlock(id: BlockID("p"), runs: runs), mapper: AttributedStringMapper(), width: 300).height }
        let emoji = TextRun(text: "\u{FFFC}", attributes: attributes)
        XCTAssertEqual(height([emoji]), height([TextRun(text: "Text")]), accuracy: 0.01)
        XCTAssertEqual(height([emoji]), height([TextRun(text: "Text "), emoji]), accuracy: 0.01)
    }

    func testAMarkedBackgroundIsPaintedUnderItsLetters() throws {
        let content = NSMutableAttributedString(attributedString: text("plain marked"))
        content.addAttribute(.backgroundColor, value: PlatformColor(red: 1, green: 1, blue: 0).ink, range: NSRange(location: 6, length: 6))
        let flow = try XCTUnwrap(Platform.textEditors?.makeFlow(content, width: 300)), place = try XCTUnwrap(flow.segments(in: NSRange(location: 6, length: 6)).first)
        guard case let .group(parts)? = flow.paint(at: CGPoint(x: 10, y: 20)) as? LoomContextPaint, case let .fill(.rect(frame), .coreGraphics(color))? = parts.first else { return XCTFail("No background") }
        XCTAssertEqual(frame, place.offsetBy(dx: 10, dy: 20))
        XCTAssertEqual(color.blue, 0)
        XCTAssertEqual(parts.count, 2)
    }

    func testTheCaretAtTheEndOfAWrappedLineAndAfterABreak() throws {
        let word = try XCTUnwrap(self.flow("abc ").segments(in: NSRange(location: 0, length: 4)).first).width, flow = flow("abc def\nghi\n", width: word + 4), found = lines(flow)
        XCTAssertGreaterThan(found.count, 2)
        func caret(_ index: Int) throws -> CGRect { try XCTUnwrap(flow.segments(in: NSRange(location: index, length: 0)).first) }
        XCTAssertEqual(try caret(4).minY, found[1].bounds.minY, accuracy: 0.01)
        XCTAssertEqual(try caret(7).minY, found[1].bounds.minY, accuracy: 0.01)
        XCTAssertGreaterThan(try caret(7).minX, try caret(6).minX)
        XCTAssertEqual(try caret(12).minX, 0, accuracy: 0.01)
        XCTAssertGreaterThan(try caret(12).minY, try caret(11).minY)
    }

    func testMixedDirectionsKeepOneCaretForEveryPlace() throws {
        let string = "abc \u{5E9}\u{5DC}\u{5D5}\u{5DD} def", flow = flow(string, width: 300)
        let places = try (0 ... (string as NSString).length).map { try XCTUnwrap(flow.segments(in: NSRange(location: $0, length: 0)).first).minX }
        XCTAssertTrue(places[1] > places[0] && places[2] > places[1])
        XCTAssertTrue(places[6] < places[5] && places[7] < places[6], "\(places)")
        XCTAssertEqual(places.max(), places.last)
    }

    func testAPointBesideALineFindsTheLetterAtThatEdge() throws {
        let string = "abc \u{5E9}\u{5DC}\u{5D5}\u{5DD}", flow = flow(string, width: 300), line = try XCTUnwrap(lines(flow).first)
        XCTAssertEqual(line.index(CGPoint(x: line.bounds.width + 90, y: 5)), 4)
        XCTAssertEqual(line.index(CGPoint(x: -90, y: 5)), 0)
    }

    func testAReplacedPartIsLaidOutAnew() throws {
        let layout = BlockLayout(attributedString: text("one two three"), width: 300), height = layout.boundingHeight
        layout.replace(start: 4, end: 7, with: text("2\nand a much longer part that needs lines of its own"))
        XCTAssertGreaterThan(layout.boundingHeight, height * 2)
        XCTAssertEqual(layout.caretRect(atOffset: layout.length).minY, layout.boundingHeight - layout.caretRect(atOffset: 0).height, accuracy: 3)
        layout.replace(start: 0, end: layout.length, with: text("one"))
        XCTAssertEqual(layout.boundingHeight, height, accuracy: 0.01)
    }

    func testAHiddenRangeKeepsItsRoom() throws {
        let flow = flow("open hidden open"), range = NSRange(location: 5, length: 6), before = flow.segments(in: range), height = flow.height
        flow.hide([range])
        XCTAssertEqual(flow.segments(in: range), before)
        XCTAssertEqual(flow.height, height)
        flow.text.setAttributedString(text("a"))
        flow.hide([])
        XCTAssertEqual(flow.segments(in: range), [])
    }

    func testARangeOutsideTheTextHasNoBoxes() {
        let flow = flow("0")
        XCTAssertEqual(flow.segments(in: NSRange(location: 1, length: 0)).count, 1)
        XCTAssertEqual(flow.segments(in: NSRange(location: 1, length: 1)), [])
        XCTAssertEqual(flow.segments(in: NSRange(location: NSNotFound, length: 0)), [])
    }

    func testTypingInTheMiddleOfAnOpenDraftMovesTheCaretAndTheLinesBelow() throws {
        let (canvas, window) = host(blocks: [para("a", "First"), para("b", "Second")])
        let start = canvas.boxes[0].textStart
        canvas.setCaret(global: start + 5)
        let below = canvas.boxes[1].frame.minY, before = canvas.currentCaretRect()
        canvas.view.insertText(" and many more words that need another line of this narrow canvas, and then one more of them", replacementRange: NSRange(location: NSNotFound, length: 0))
        canvas.layoutSubtreeIfNeeded()
        let after = canvas.currentCaretRect()
        XCTAssertGreaterThan(after.minY, before.minY)
        XCTAssertGreaterThan(canvas.boxes[1].frame.minY, below)
        XCTAssertLessThan(after.maxY, canvas.boxes[1].frame.minY + 1)
        XCTAssertTrue(window.firstResponder === canvas.view)
        canvas.effectiveUndoManager?.undo()
        canvas.layoutSubtreeIfNeeded()
        XCTAssertEqual(canvas.boxes[1].frame.minY, below, accuracy: 0.01)
    }

    func testThePaintIsReadyForTheCanvas() { XCTAssertTrue(flow("Text").paint(at: .zero) is LoomContextPaint) }
}
