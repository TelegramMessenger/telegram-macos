import Foundation
import LoomCompiler
import LoomCore
import XCTest
@testable import FeatureNavigation
@testable import LoomUI

final class GroupCallReactionOverlayTests: XCTestCase {
    private var finish: (() -> Void)?

    func testACustomReactionBurstsOverTheFaceUntilItHasFinished() throws {
        let page = try page(), burst = try view("Rect()")
        page.overlayEffects = { [weak page] _, _ in
            page.flatMap { SlotOverlay(over: $0) { finish in
                self.finish = finish
                return LoomViewSlot(burst)
            } }
        }
        XCTAssertTrue(page.handle("react"))
        XCTAssertTrue(burst.superview === page)
        XCTAssertEqual(burst.frame, CGRect(x: 60, y: 70, width: 80, height: 80))
        XCTAssertEqual(page.overlayEffectCount, 1)
        XCTAssertEqual(page.runtime.value(of: "done"), .int(0))
        try XCTUnwrap(finish)()
        wait { page.runtime.value(of: "done") == .int(1) }
        XCTAssertEqual(page.runtime.value(of: "done"), .int(1))
        XCTAssertEqual(page.overlayEffectCount, 0)
        XCTAssertNil(burst.superview)
    }

    func testAReactionThatCannotBurstEndsAtOnce() throws {
        let page = try page()
        page.overlayEffects = { [weak page] _, _ in page.flatMap { SlotOverlay(over: $0) { _ in nil } } }
        XCTAssertTrue(page.handle("react"))
        XCTAssertEqual(page.overlayEffectCount, 0)
        wait { page.runtime.value(of: "done") == .int(1) }
        XCTAssertEqual(page.runtime.value(of: "done"), .int(1))
    }

    private func page() throws -> LoomView {
        try view("""
        import effects
        state done = 0
        on react() { effects.play("effect:7", "face", ["size": 80, "duration": 60, "then": "finished"]) }
        on finished() { done += 1 }
        ZStack(alignment: .topLeading) { Rect().frame(width: 40, height: 40).offset(x: 80, y: 90).id("face") }.frame(width: 300, height: 300, alignment: .topLeading)
        """)
    }

    private func view(_ source: String) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(source), frame: CGRect(x: 0, y: 0, width: 300, height: 300), trust: .app)
        view.updateNow()
        return view
    }

    private func wait(until done: () -> Bool) {
        let end = Date().addingTimeInterval(5)
        while !done(), Date() < end { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    }
}
