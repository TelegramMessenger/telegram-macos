import AppWiring
import FeatureNavigation
import Foundation
import InputDataUI
import XCTest
@testable import LoomUI
@testable import SettingsUI

final class MovingEffectsTests: WiringTestCase {
    private var root: SettingsRootLoom<WiredAccount>?

    override func tearDown() {
        root = nil
        super.tearDown()
    }

    func testAChosenStatusFliesToTheNameAndBurstsThere() throws {
        let page = try settings()
        try XCTUnwrap(root).presentStatusFlight(fileId: "7", origin: .list([.double(200), .double(200), .double(30), .double(30)]))
        let flight = try XCTUnwrap(newest(over: page))
        XCTAssertEqual((flight as! LoomView).overlayEffectCount, 1)
        XCTAssertNil(burst(in: flight))
        waitUntil("The emoji has to burst where it landed") { burst(in: flight) != nil }
        let place = try XCTUnwrap(burst(in: flight)).frame, name = page.rect(of: try XCTUnwrap(page.element(withId: "info-status")))
        XCTAssertEqual([place.midX, place.midY], [name.midX, name.midY])
    }

    func testAStatusWithoutAPlaceBurstsAtOnce() throws {
        let page = try settings()
        try XCTUnwrap(root).presentStatusFlight(fileId: "7", origin: .null)
        XCTAssertNotNil(burst(in: try XCTUnwrap(newest(over: page))))
    }

    func testACustomReactionInACallBurstsOverTheFace() throws {
        let context = try account()
        AppHooks.install { context }
        let page = try open("import effects\non react() { effects.play(\"effect:7\", \"face\", [\"size\": 80, \"duration\": 60]) }\nRect().frame(width: 40, height: 40).id(\"face\")", context)
        page.overlayEffects = { [weak page] _, size in page.flatMap { FeatureSceneEffectsHooks.reactionOverlay(7, size: size, over: $0, context: context) } }
        page.handleTaking("react")
        let place = try XCTUnwrap(burst(in: page)).frame, face = page.rect(of: try XCTUnwrap(page.element(withId: "face")))
        XCTAssertEqual([place.midX, place.midY, place.width], [face.midX, face.midY, 80])
    }

    private func open(_ source: String, _ context: WiredAccount, attach: (LoomScreenController) -> Void = { _ in }) throws -> any LoomPageView {
        let screen = try LoomScreenController(.screen(id: "test.effects", bundled: source), environment: environment)
        screen.account = context
        attach(screen)
        screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 400, height: 400))
        screens.append(screen)
        let page = try XCTUnwrap(screen.platformView)
        window.contentView?.addSubview(page)
        page.updateNow()
        return page
    }

    private func settings() throws -> any LoomPageView {
        let context = try account()
        AppHooks.install { context }
        let made = SettingsRootLoom(context: context, data: SettingsRootData(context: context))
        root = made
        return try open("VStack(alignment: .leading) { Rect().frame(width: 40, height: 20).id(\"info-status\") }.padding(top: 60, leading: 30)", context, attach: made.attach)
    }

    private func newest(over page: any LoomPageView) -> (any LoomPageView)? { (window.contentView?.subviews.last as? any LoomPageView).flatMap { $0 === page ? nil : $0 } }
    private func burst(in view: any LoomPageView) -> (any LoomPageView)? { view.subviews.compactMap { $0 as? any LoomPageView }.last }
}
