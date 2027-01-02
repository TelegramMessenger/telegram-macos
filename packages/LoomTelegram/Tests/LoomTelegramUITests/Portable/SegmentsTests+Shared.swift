import XCTest
@testable import LoomCore
@testable import LoomUI

final class SegmentsTests: XCTestCase {
    func view(_ source: String, width: CGFloat = 640) throws -> any LoomPageView {
        let v = try drawnTestView(source, width)
        _ = v.layoutPage(in: v.bounds.size)
        return v
    }

    func testSegmentRowStacksLikeLockdownRuleRowItem() throws {
        let source = """
        state sel = 1
        VStack(spacing: 0) { SegmentRow(title: "Bot chats", subtitle: "Opening private chats with bots", titles: ["Allow", "Ask", "Never"], selected: sel, id: "bots") }
        """
        for (width, stacked) in [(640.0, false), (420.0, true), (434.0, false), (433.0, true)] {
            let v = try view(source, width: CGFloat(width))
            let row = try XCTUnwrap(v.element(withId: "bots"))
            XCTAssertEqual(row.fitsChoice, stacked ? 1 : 0, "width \(width)")
        }
    }
}
