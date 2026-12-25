import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class SegmentsTests: XCTestCase {
    func view(_ source: String, width: CGFloat = 640) throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        let view = LoomView(document: doc, frame: CGRect(x: 0, y: 0, width: width, height: 300))
        view.updateNow()
        return view
    }

    func testSlotWidthsFollowFilledGlassSegmentView() {
        XCTAssertEqual(LoomSegmentsGeometry.slotWidths(itemWidths: [94, 94, 99], availableWidth: 294, paddingAllowance: 6), [98, 97, 99])
        XCTAssertEqual(LoomSegmentsGeometry.slotWidths(itemWidths: [90, 90, 90], availableWidth: 294, paddingAllowance: 6), [98, 98, 98])
        XCTAssertEqual(LoomSegmentsGeometry.slotWidths(itemWidths: [200, 40, 60], availableWidth: 294, paddingAllowance: 6), [198, 38, 58])
        XCTAssertEqual(LoomSegmentsGeometry.slotWidths(itemWidths: [150, 40, 60], availableWidth: 294, paddingAllowance: 6), [150, 72, 72])
        XCTAssertNil(LoomSegmentsGeometry.slotWidths(itemWidths: [150, 100, 60], availableWidth: 294, paddingAllowance: 6))
        XCTAssertEqual(LoomSegmentsGeometry.slotWidths(itemWidths: [], availableWidth: 294, paddingAllowance: 6), [])
        let slots = [CGRect(x: 3, y: 3, width: 98, height: 34), CGRect(x: 101, y: 3, width: 98, height: 34), CGRect(x: 199, y: 3, width: 98, height: 34)]
        XCTAssertEqual(LoomSegmentsGeometry.selectionFrame(at: 1.5, slots: slots), CGRect(x: 150, y: 3, width: 98, height: 34))
        XCTAssertEqual(LoomSegmentsGeometry.position(forCenterX: 101, slots: slots), 0.5)
        XCTAssertEqual(LoomSegmentsGeometry.position(forCenterX: 400, slots: slots), 2)
    }

    func testSegmentRowStacksLikeLockdownRuleRowItem() throws {
        let source = """
        state sel = 1
        VStack(spacing: 0) { SegmentRow(title: "Bot chats", subtitle: "Opening private chats with bots", titles: ["Allow", "Ask", "Never"], selected: sel, id: "bots") }
        """
        for (width, stacked) in [(640.0, false), (420.0, true), (434.0, false), (433.0, true)] {
            let v = try view(source, width: CGFloat(width))
            let row = try XCTUnwrap(v.element(id: "bots"))
            XCTAssertEqual(row.fitsChoice, stacked ? 1 : 0, "width \(width)")
        }
    }

    func testPixelCenterCentresOnDevicePixels() throws {
        let v = try view("""
        VStack { HStack { Rect().frame(width: 10, height: 37); Rect().frame(width: 10, height: 30).id("a") }.pixelCenter(); HStack { Rect().frame(width: 10, height: 37); Rect().frame(width: 10, height: 30).id("b") } }
        """)
        XCTAssertEqual(v.element(id: "a")?.frame.minY, 3.5)
        XCTAssertEqual(v.element(id: "b")?.frame.minY, 3)
    }

    func testPixelCenterRoundMatchesCenterY() throws {
        let v = try view("""
        VStack {
            HStack { Rect().frame(width: 10, height: 56.5); Rect().frame(width: 10, height: 19).id("a") }.pixelCenter("round")
            HStack { Rect().frame(width: 10, height: 56.5); Rect().frame(width: 10, height: 19).id("b") }.pixelCenter()
            HStack { Rect().frame(width: 10, height: 37); Rect().frame(width: 10, height: 30).id("c") }.pixelCenter("round")
        }
        """)
        let top = { (id: String) in v.element(id: id)?.frame.minY ?? -1 }
        XCTAssertEqual(top("a"), 19)
        XCTAssertEqual(top("b"), 18.5)
        XCTAssertEqual(top("c"), 4)
    }
}
