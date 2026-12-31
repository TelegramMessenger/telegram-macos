import Foundation
import XCTest
@testable import LoomCore
@testable import LoomUI

final class FieldCounterTests: InputRowTestCase {
    private func row(limit: Int = 13, emoji: Bool = false, counter: Bool = true) throws -> LoomView {
        try view("""
        state text = ""
        VStack { RichInputRow(text: $text, id: "note", limit: \(limit), counter: \(counter), emoji: \(emoji)) }
        """)
    }

    private func shown(_ view: LoomView, _ text: String) -> [String] {
        view.setAndUpdate("text", .string(text))
        guard let label = view.element(id: "note.counter") else { return [] }
        return [label.style.text, label.style.foreground == ColorRef(.string("red")) ? "red" : "secondary"]
    }

    func testTheCounterFollowsTheLimitTheLinesAndTheUTF16Length() throws {
        let v = try row()
        for text in ["abcdefgh", "abcdefghijklm", "abcde\nf", "abcde\nfghijkl"] { XCTAssertEqual(shown(v, text), [], text) }
        for (text, left, ink) in [("abcde\nfg", "5", "secondary"), ("abcde\nfghijklm", "-1", "red"), ("abcdefghijklmnop", "-3", "red"),
                                  ("abcdefe\u{301}\n🙂", "2", "secondary"), ("abcdef\u{e9}\n🙂", "3", "secondary"), ("👨‍👩‍👧‍👦🙂é\n", "-2", "red")] {
            XCTAssertEqual(shown(v, text), [left, ink], text)
        }
        let long = try row(limit: 120)
        XCTAssertEqual(shown(long, String(repeating: "a ", count: 20)), [])
        XCTAssertEqual(shown(long, String(repeating: "word ", count: 20)), ["20", "secondary"])
        for hidden in [try row(limit: 5), try row(limit: 0), try row(counter: false)] { XCTAssertEqual(shown(hidden, "abcdefghijklmnop"), []) }
    }

    func testTheCounterSitsAtTheFieldsCornerWithoutTakingWidthOrClicks() throws {
        for (emoji, over, wrapped) in [(false, 4, 4), (true, 0, 28)] {
            let v = try row(emoji: emoji), field = try XCTUnwrap(fields(v).first), empty = v.rect(of: field)
            for (text, inset) in [("abcdefghijklmnop", over), ("abcde\nfghijklm", wrapped)] {
                XCTAssertEqual(shown(v, text).count, 2, "\(emoji) \(text)")
                let element = try XCTUnwrap(v.element(id: "note.counter")), label = v.rect(of: element), input = v.rect(of: field)
                XCTAssertEqual(label.maxX, input.maxX + CGFloat(inset), accuracy: 0.5, "\(emoji) \(text)")
                XCTAssertEqual(label.maxY, input.maxY, accuracy: 0.5, "\(emoji) \(text)")
                XCTAssertEqual(element.style.accessibilityRole, "none")
                XCTAssertFalse(v.takesClick(at: CGPoint(x: label.midX, y: label.midY)))
            }
            XCTAssertEqual(v.rect(of: field).width, empty.width)
        }
    }
}
