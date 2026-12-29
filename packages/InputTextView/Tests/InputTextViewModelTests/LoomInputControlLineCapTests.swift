import Foundation
import LoomCore
import LoomUI
import XCTest
@testable import InputTextView

final class LoomInputControlLineCapTests: XCTestCase {
    private func element(_ text: String, lines: Int?) throws -> Element {
        var props: [Prop] = [Prop(.text, .constant(.string(text)))]
        if let lines { props.append(Prop(.lineLimit, .constant(.int(lines)))) }
        return try XCTUnwrap(LoomRustSession(document: Document(nodes: [Node(kind: .textField, props: props)])).root)
    }

    func testALineLimitCapsTheMeasuredHeightAndAFieldWithoutOneKeepsGrowing() throws {
        let text = (1...12).map { "line \($0)" }.joined(separator: "\n")
        let unlimited = try XCTUnwrap(LoomInputControl.measure(try element(text, lines: nil), maxWidth: 240)).height
        let three = try XCTUnwrap(LoomInputControl.measure(try element(text, lines: 3), maxWidth: 240)).height
        let one = try XCTUnwrap(LoomInputControl.measure(try element("one", lines: 3), maxWidth: 240)).height
        XCTAssertGreaterThan(unlimited, three * 3)
        XCTAssertEqual(three, LoomInputControl.lineCap(try element(text, lines: 3).style, font: .normal(.text)))
        XCTAssertLessThan(one, three)
        XCTAssertEqual(try XCTUnwrap(LoomInputControl.measure(try element(text, lines: 1), maxWidth: 240)).height, unlimited)
    }
}
