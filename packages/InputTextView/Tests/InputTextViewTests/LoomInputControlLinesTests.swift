import XCTest
import AppKit
import LoomAppKit; import FoundationUtils; import Colors
import TGModernGrowingTextView
import LoomCore
import LoomUI
@testable import InputTextView

final class LoomInputControlLinesTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func element(_ text: String, lines: Int?) throws -> Element {
        var props: [Prop] = [Prop(.text, .constant(.string(text)))]
        if let lines { props.append(Prop(.lineLimit, .constant(.int(lines)))) }
        return try XCTUnwrap(LoomRuntime(document: Document(nodes: [Node(kind: .textField, props: props)])).root)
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

    func testALineLimitGivesTheTextViewAScrollableMaximumHeight() throws {
        let limited = try element("a\nb\nc\nd\ne\nf", lines: 4)
        let control = LoomInputControl(limited, changed: { _ in })
        control.update(limited, theme: .light, animated: false)
        let growing = try XCTUnwrap(control.view.subviews.compactMap { $0 as? TGModernGrowingTextView }.first)
        let cap = try XCTUnwrap(LoomInputControl.lineCap(limited.style, font: .normal(.text)))
        XCTAssertEqual(growing.max_height, Int32(max(34, cap + 2)))
        XCTAssertEqual(control.view.subviews.compactMap { $0 as? TGModernGrowingTextView }.count, 1)
        let plain = try element("a", lines: nil)
        let other = LoomInputControl(plain, changed: { _ in })
        other.update(plain, theme: .light, animated: false)
        XCTAssertEqual(other.view.subviews.compactMap { $0 as? TGModernGrowingTextView }.first?.max_height, 10000)
    }
}
