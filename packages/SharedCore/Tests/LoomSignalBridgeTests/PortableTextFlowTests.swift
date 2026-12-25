import Foundation
import LoomCore
import LoomUI
import PlatformServices
import XCTest
@testable import LoomSignalBridge

final class PortableTextFlowTests: XCTestCase {
    func testMakeFlowMeasuresEditsHidesAndPaints() throws {
        _ = PortableWindow(size: .zero)
        let text = NSAttributedString(string: "Hello\nWorld", attributes: [.font: LoomFont.systemFont(ofSize: 14)])
        let flow = try XCTUnwrap(Platform.textEditors?.makeFlow(text, width: 320))
        var edits = 0
        flow.onEdit = { edits += 1 }
        XCTAssertGreaterThan(flow.height, 0)
        XCTAssertEqual(flow.segments(in: NSRange(location: 0, length: 5)).count, 1)
        XCTAssertEqual(flow.segments(in: NSRange(location: 5, length: 0)).count, 1)
        XCTAssertEqual(flow.segments(in: NSRange(location: flow.text.length, length: 0)).count, 1)
        var lines: [PlatformTextFlowLine] = []
        flow.visitLines { line in
            lines.append(line)
            return true
        }
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].paragraphStart, 0)
        XCTAssertEqual(lines[1].paragraphStart, 6)
        flow.hide([NSRange(location: 0, length: 5)])
        XCTAssertNotNil(flow.paint(at: .zero) as? LoomContextPaint)
        flow.text.replaceCharacters(in: NSRange(location: 6, length: 5), with: "Swift")
        XCTAssertEqual(edits, 1)
        XCTAssertEqual(flow.text.string, "Hello\nSwift")
        flow.hide([])
    }
}
