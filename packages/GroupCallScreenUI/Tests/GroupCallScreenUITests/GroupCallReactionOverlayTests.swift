import Foundation
import LoomCompiler
import LoomCore
import XCTest
@testable import FeatureNavigation
@testable import LoomUI

final class GroupCallReactionOverlayTests: XCTestCase {
    private var finish: (() -> Void)?

    func testACustomReactionBurstsOverTheFaceUntilItHasFinished() throws {
        let app = try page(), view = try XCTUnwrap(app.platformView), burstApp = try open("Rect()"), burst = try XCTUnwrap(burstApp.platformView)
        view.overlayEffects = { [weak view] _, _ in
            view.flatMap { SlotOverlay(over: $0) { finish in
                self.finish = finish
                return LoomViewSlot(burst, owner: burstApp)
            } }
        }
        XCTAssertTrue(app.handle("react"))
        XCTAssertTrue(burst.superview === view)
        XCTAssertEqual(burst.frame, CGRect(x: 60, y: 70, width: 80, height: 80))
        XCTAssertEqual((view as? any LoomOverlayEffectHost)?.overlayEffectCount, 1)
        XCTAssertEqual(app.value(of: "done"), .int(0))
        try XCTUnwrap(finish)()
        wait { app.value(of: "done") == .int(1) }
        XCTAssertEqual(app.value(of: "done"), .int(1))
        XCTAssertEqual((view as? any LoomOverlayEffectHost)?.overlayEffectCount, 0)
        XCTAssertNil(burst.superview)
    }

    func testAReactionThatCannotBurstEndsAtOnce() throws {
        let app = try page(), view = try XCTUnwrap(app.platformView)
        view.overlayEffects = { [weak view] _, _ in view.flatMap { SlotOverlay(over: $0) { _ in nil } } }
        XCTAssertTrue(app.handle("react"))
        XCTAssertEqual((view as? any LoomOverlayEffectHost)?.overlayEffectCount, 0)
        wait { app.value(of: "done") == .int(1) }
        XCTAssertEqual(app.value(of: "done"), .int(1))
    }

    private func page() throws -> LoomApplicationPage {
        try open("""
        import effects
        state done = 0
        on react() { effects.play("effect:7", "face", ["size": 80, "duration": 60, "then": "finished"]) }
        on finished() { done += 1 }
        ZStack(alignment: .topLeading) { Rect().frame(width: 40, height: 40).offset(x: 80, y: 90).id("face") }.frame(width: 300, height: 300, alignment: .topLeading)
        """)
    }

    private func open(_ source: String) throws -> LoomApplicationPage {
        let app = LoomApplicationPage(id: "groupcall.overlay", document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), initialState: [:], frame: CGRect(x: 0, y: 0, width: 300, height: 300), trust: .app)
        app.startSources(); app.platformView?.updateNow()
        return app
    }

    private func wait(until done: () -> Bool) {
        let end = Date().addingTimeInterval(5)
        while !done(), Date() < end { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    }
}
