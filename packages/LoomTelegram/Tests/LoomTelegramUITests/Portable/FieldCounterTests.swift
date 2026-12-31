import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class FieldCounterTests: InputRowTestCase {
    private func row(limit: Int = 13, emoji: Bool = false, counter: Bool = true) throws -> LoomView {
        try view("""
        state text = ""
        VStack { RichInputRow(text: $text, id: "note", limit: \(limit), counter: \(counter), emoji: \(emoji)) }
        """)
    }

    private func counter(_ view: LoomView) -> Element? { view.element(id: "note.counter") }

    private func counters(_ view: LoomView) -> [Element] {
        var out: [Element] = []
        view.runtime.root.forEachDescendant { if $0.style.id == "note.counter" { out.append($0) } }
        return out
    }

    private func shown(_ view: LoomView, _ text: String) -> (String, ColorRef?)? {
        view.setAndUpdate("text", .string(text))
        return counter(view).map { ($0.style.text, $0.style.foreground) }
    }

    func testAWrappedDraftCountsFromTwiceTheIntegerThirdAndOmitsZero() throws {
        let v = try row()
        XCTAssertNil(shown(v, "abcde\nf"))
        XCTAssertEqual(shown(v, "abcde\nfg")?.0, "5")
        XCTAssertEqual(shown(v, "abcde\nfg")?.1, ColorRef(.string("secondary")))
        XCTAssertNil(shown(v, "abcde\nfghijkl"))
        XCTAssertEqual(shown(v, "abcde\nfghijklm")?.0, "-1")
        XCTAssertEqual(shown(v, "abcde\nfghijklm")?.1, ColorRef(.string("red")))
    }

    func testASingleLineDraftOnlyCountsOverTheLimit() throws {
        let v = try row()
        XCTAssertNil(shown(v, "abcdefgh"))
        XCTAssertNil(shown(v, "abcdefghijklm"))
        XCTAssertEqual(shown(v, "abcdefghijklmnop")?.0, "-3")
    }

    func testADraftThatWrapsWithoutALineBreakCounts() throws {
        let v = try row(limit: 120)
        XCTAssertNil(shown(v, String(repeating: "a ", count: 20)))
        XCTAssertEqual(shown(v, String(repeating: "word ", count: 20))?.0, "20")
    }

    func testTheNumberIsTheUTF16LengthOfTheValue() throws {
        let v = try row()
        XCTAssertEqual(shown(v, "abcdefe\u{301}\n🙂")?.0, "2")
        XCTAssertEqual(shown(v, "abcdef\u{e9}\n🙂")?.0, "3")
        XCTAssertEqual(shown(v, "👨‍👩‍👧‍👦🙂é\n")?.0, "-2")
    }

    func testSmallLimitsAndFieldsWithoutACounterShowNone() throws {
        XCTAssertNil(shown(try row(limit: 5), "abcdefg"))
        XCTAssertNil(shown(try row(limit: 0), "abcdefg"))
        XCTAssertNil(shown(try row(counter: false), "abcdefghijklmnop"))
    }

    func testTheCounterSitsAtTheBottomTrailingCornerOfTheField() throws {
        for (emoji, over, wrapped) in [(false, 4, 4), (true, 0, 28)] {
            let v = try row(emoji: emoji)
            let field = try XCTUnwrap(fields(v).first)
            for (text, inset) in [("abcdefghijklmnop", over), ("abcde\nfghijklm", wrapped)] {
                v.setAndUpdate("text", .string(text))
                XCTAssertEqual(counters(v).count, 1, "\(emoji) \(text)")
                let label = v.rect(of: try XCTUnwrap(counter(v))), input = v.rect(of: field)
                XCTAssertEqual(label.maxX, input.maxX + CGFloat(inset), accuracy: 0.5, "\(emoji) \(text)")
                XCTAssertEqual(label.maxY, input.maxY, accuracy: 0.5, "\(emoji) \(text)")
            }
        }
    }

    func testTheCounterNeitherTakesTheFieldsWidthNorClicks() throws {
        let v = try row()
        let field = try XCTUnwrap(fields(v).first)
        let empty = v.rect(of: field)
        v.setAndUpdate("text", .string("abcdefghijklmnop"))
        XCTAssertEqual(v.rect(of: field), empty)
        let label = try XCTUnwrap(counter(v))
        XCTAssertEqual(label.style.accessibilityRole, "none")
        XCTAssertFalse(v.takesClick(at: CGPoint(x: v.rect(of: label).midX, y: v.rect(of: label).midY)))
    }
}
