import Foundation
import LoomCore
import LoomUI
import XCTest
@testable import InputView

final class InputScrollTests: XCTestCase {
    private let size = CGSize(width: 300, height: 80)

    private func field(_ text: String) -> (input: ChatInputTextView, window: AnyObject) {
        prepareEditors()
        let input = ChatInputTextView(frame: CGRect(origin: .zero, size: size)), window = hosted(input, size: size)
        input.attributedText = NSAttributedString(string: text, attributes: [.font: LoomFont.systemFont(ofSize: 14)])
        layout(input)
        focus(input, in: window)
        return (input, window)
    }

    private func layout(_ input: ChatInputTextView) {
        input.updateLayout(size: size, textHeight: input.textHeightForWidth(size.width))
    }

    private func caret(_ input: ChatInputTextView, at index: Int) -> CGRect {
        input.containerView.convert(input.textView.caretRect(at: index), from: input.textView.surface as? any LoomPageView)
    }

    func testTheCaretStaysInSightWhileTypingAtTheEndAndMovingToTheStart() {
        let (input, window) = field((1 ... 20).map { "line \($0)" }.joined(separator: "\n"))
        defer { withExtendedLifetime(window) {} }
        input.selectedRange = NSRange(location: input.textView.string.utf16.count, length: 0)
        for _ in 0 ..< 3 {
            input.textView.insertText("\nmore", replacementRange: input.selectedRange)
            layout(input)
            input.scrollToCursor()
            let end = caret(input, at: input.textView.string.utf16.count)
            XCTAssertTrue(input.shownRect.contains(CGPoint(x: end.minX, y: end.midY)), "\(end) \(input.shownRect)")
        }
        XCTAssertGreaterThan(input.shownRect.minY, 200)
        input.reveal(input.selectedRange)
        XCTAssertEqual(input.shownRect.maxY, input.containerView.frame.height, accuracy: 0.5)
        input.reveal(NSRange(location: 0, length: 0))
        XCTAssertLessThanOrEqual(input.shownRect.minY, 5)
    }

    func testUndoLeavesTheTextInPlaceAndBringsTheCaretIntoSight() {
        let (input, window) = field((1 ... 20).map { "line \($0)" }.joined(separator: "\n"))
        defer { withExtendedLifetime(window) {} }
        input.selectedRange = NSRange(location: 60, length: 4)
        let shown = input.shownRect
        XCTAssertGreaterThan(shown.minY, 0)
        let replace = { input.replaceContent(NSAttributedString(string: input.attributedText.string.uppercased()), selectedRange: input.selectedRange) }
        for step in [replace, input.textView.undo, input.textView.redo] {
            step()
            XCTAssertEqual(input.shownRect, shown)
        }
        input.textView.insertText(String(repeating: "\nmore", count: 9), replacementRange: input.selectedRange)
        for step in [input.textView.undo, input.textView.redo] {
            step()
            let place = caret(input, at: NSMaxRange(input.selectedRange))
            XCTAssertTrue(input.shownRect.contains(CGPoint(x: place.minX, y: place.midY)), "\(place) \(input.shownRect)")
        }
    }

    func testAShorterTextScrollsBackAndAShortOneStaysAtTheTop() {
        let (input, window) = field(String(repeating: "line\n", count: 30))
        defer { withExtendedLifetime(window) {} }
        input.selectedRange = NSRange(location: input.textView.string.utf16.count, length: 0)
        input.scrollToCursor()
        let bottom = input.shownRect.minY
        XCTAssertEqual(input.shownRect.maxY, input.containerView.frame.height, accuracy: 0.5)
        input.attributedText = NSAttributedString(string: String(repeating: "line\n", count: 10))
        layout(input)
        XCTAssertLessThan(input.shownRect.minY, bottom)
        XCTAssertLessThanOrEqual(input.shownRect.maxY, input.containerView.frame.height + 0.5)
        input.attributedText = NSAttributedString(string: "line")
        layout(input)
        XCTAssertEqual(input.shownRect.minY, 0)
        XCTAssertEqual(input.containerView.frame.height, size.height)
    }

    func testDraggingPastTheEdgeGoesOnSelectingAndScrollsBothWays() {
        prepareEditors()
        let window = EditorWindow(size), input = ChatInputTextView(frame: CGRect(origin: .zero, size: size))
        defer { window.close() }
        window.add(input.scrollView)
        input.attributedText = NSAttributedString(string: (1 ... 30).map { "line \($0)" }.joined(separator: "\n"), attributes: [.font: LoomFont.systemFont(ofSize: 14)])
        layout(input)
        XCTAssertTrue(window.focus(input.editorResponder))
        input.reveal(NSRange(location: 0, length: 0))
        let end = input.textView.string.utf16.count, bottom = input.containerView.frame.height
        func drag(from index: Int, by distance: CGFloat, until isDone: () -> Bool) {
            let start = input.textView.caretRect(at: index), point = CGPoint(x: start.minX, y: start.midY), past = CGPoint(x: point.x, y: point.y + distance)
            window.send(.mouseDown, to: input.textView, at: point)
            window.send(.mouseDragged, to: input.textView, at: past)
            let limit = Date(timeIntervalSinceNow: 10)
            while !isDone(), Date() < limit { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
            window.send(.mouseUp, to: input.textView, at: past)
        }
        drag(from: 3, by: 120) { input.shownRect.maxY > bottom - 1 }
        XCTAssertEqual(input.shownRect.maxY, bottom, accuracy: 1)
        XCTAssertEqual(input.selectedRange.location, 3)
        XCTAssertGreaterThan(NSMaxRange(input.selectedRange), end - 8)
        let offset = input.shownRect.minY
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        XCTAssertEqual(input.shownRect.minY, offset)
        drag(from: end, by: -120) { input.shownRect.minY < 1 }
        XCTAssertLessThan(input.shownRect.minY, 1)
        XCTAssertEqual(NSMaxRange(input.selectedRange), end)
        XCTAssertLessThan(input.selectedRange.location, 8)
    }
}
