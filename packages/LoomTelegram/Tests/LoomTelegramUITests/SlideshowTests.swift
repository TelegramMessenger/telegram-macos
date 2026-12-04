import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class SlideshowTests: XCTestCase {
    private func makeView() throws -> LoomView {
        let source = """
        state page = 1
        on next(id, p) { page = (p + 1) % 3 }
        on prev(id, p) { page = (p + 2) % 3 }
        VStack(alignment: .leading) { Slideshow(page: page, count: 3, width: 100, height: 60, id: "s") { if page == 0 { Rect().background(.accent).frame(width: 100, height: 60) } else if page == 1 { Rect().background(.red).frame(width: 100, height: 60).id("b") } else { Rect().background(.green).frame(width: 100, height: 60).id("c") } } Spacer() }.frame(width: 100, height: 100)
        """
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        view.updateNow()
        return view
    }

    private func scroll(_ view: LoomView, dx: Int32, dy: Int32 = 0, phase: Int64) {
        let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)!
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(dy))
        cg.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(dx))
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        view.scrollWheel(with: NSEvent(cgEvent: cg)!, at: CGPoint(x: 50, y: 30))
    }

    private func swipe(_ view: LoomView, dx: Int32) {
        scroll(view, dx: 0, phase: 1)
        for _ in 0..<4 { scroll(view, dx: dx / 4, phase: 2) }
        scroll(view, dx: 0, phase: 4)
    }

    func testAHorizontalSwipePastFiftyPointsMovesToTheNextOrPreviousSlide() throws {
        let view = try makeView()
        swipe(view, dx: -80)
        XCTAssertEqual(view.runtime.value(of: "page"), .int(2))
        swipe(view, dx: 80)
        XCTAssertEqual(view.runtime.value(of: "page"), .int(1))
        swipe(view, dx: 40)
        XCTAssertEqual(view.runtime.value(of: "page"), .int(1))
    }

    func testVoiceOverReadsThePageAndOffersPreviousAndNext() throws {
        let view = try makeView()
        var group: Element?
        view.runtime.root.forEachDescendant { e in if e.style.accessibilityRole == "group", e.style.onSwipe != nil { group = e } }
        let e = try XCTUnwrap(group)
        let actions = view.namedActions(for: e)
        XCTAssertEqual(actions.count, 2)
        XCTAssertTrue(actions[1].handler?() ?? false)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "page"), .int(2))
        XCTAssertTrue(actions[0].handler?() ?? false)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "page"), .int(1))
    }

    func testTheIncomingDotOfAWindowShiftMovesInWholeBackingPixelSteps() throws {
        let source = """
        state page = 5
        VStack(alignment: .leading) { PageDots(count: 10, page: page, width: 300, height: 60) Spacer() }.frame(width: 300, height: 100)
        """
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        view.updateNow()
        view.runtime.set("page", .int(6))
        view.updateNow()
        var stepped: [CAKeyframeAnimation] = []
        var smooth = 0
        view.runtime.root.forEachDescendant { e in
            guard let l = e.renderObject as? CALayer else { return }
            if let k = l.animation(forKey: "transform.x") as? CAKeyframeAnimation { stepped.append(k) }
            if l.animation(forKey: "transform") != nil { smooth += 1 }
        }
        XCTAssertEqual(stepped.count, 1)
        let k = try XCTUnwrap(stepped.first)
        XCTAssertEqual(k.calculationMode, .discrete)
        XCTAssertEqual(k.keyTimes?.count, (k.values?.count ?? 0) + 1)
        let values = (k.values as? [NSNumber])?.map { $0.doubleValue } ?? []
        XCTAssertEqual(values.first, 84)
        XCTAssertEqual(values.last, 72)
        XCTAssertGreaterThan(smooth, 0)
    }
}
