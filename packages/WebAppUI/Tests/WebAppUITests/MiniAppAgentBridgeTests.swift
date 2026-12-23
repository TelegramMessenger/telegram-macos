import InputDataUI
import LoomAppKit
import XCTest
@testable import WebAppUI

final class MiniAppAgentBridgeTests: WebPageTestCase {
    private final class Page: MiniAppAgentPage {
        let view: HeadlessWebView
        init(_ view: HeadlessWebView) { self.view = view }
        var agentWebView: PlatformWebView? { view.isClosed ? nil : view }
        func agentInfo(id: Int) -> MiniAppAgentInfo { MiniAppAgentInfo(id: id, kind: "website", title: "Page", url: "", bot: nil, mainButton: nil, secondaryButton: nil, hasBackButton: false, hasSettings: false, isFront: MiniAppAgentBridge.isFront(agentHost)) }
        func agentPress(_ control: MiniAppAgentControl) -> Bool { control == .reload }
    }

    private final class FrontWindow: Window {
        var isKey = false, isMain = false
        override var isVisible: Bool { true }
        override var isKeyWindow: Bool { isKey }
        override var isMainWindow: Bool { isMain }
    }

    private func makePage() throws -> (page: Page, id: Int) {
        _ = webViews.makeView(PlatformWebViewSetup(messageName: "test")) { _ in }
        let page = Page(view)
        MiniAppAgentBridge.register(page)
        return (page, try XCTUnwrap(MiniAppAgentBridge.list().last?.id))
    }

    func testAScriptRunsApartFromThePageUnlessItIsAskedToBeInside() throws {
        let (page, id) = try makePage()
        var answers: [(value: Any?, error: String?)] = []
        func evaluate(_ body: String, pageWorld: Bool) { MiniAppAgentBridge.evaluate(id, body: body, arguments: [:], pageWorld: pageWorld) { answers.append(($0, $1)) } }
        view.callResult = .success("[1]")
        evaluate("a", pageWorld: false)
        view.callResult = .failure(PlatformWebScriptError("ReferenceError"))
        evaluate("b", pageWorld: true)
        XCTAssertEqual(view.actions, [.call("a", isolated: true), .call("b", isolated: false)])
        page.view.close()
        evaluate("c", pageWorld: true)
        XCTAssertEqual(answers.map { $0.value as? String }, ["[1]", nil, nil])
        XCTAssertEqual(answers.map(\.error), [nil, "ReferenceError", "That mini app is closed."])
        XCTAssertTrue(MiniAppAgentBridge.press(id, control: .reload))
        XCTAssertFalse(MiniAppAgentBridge.press(id + 1, control: .reload))
    }

    func testOnlyAPageThatCanBeSeenIsShown() throws {
        let (page, id) = try makePage(), other = FrontWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        other.isReleasedWhenClosed = false
        XCTAssertNil(MiniAppAgentBridge.shown(in: window))
        page.view.host = window.contentView
        XCTAssertEqual(MiniAppAgentBridge.shown(in: window)?.info.id, id)
        XCTAssertTrue(MiniAppAgentBridge.shown(in: window)?.host === window.contentView)
        XCTAssertNil(MiniAppAgentBridge.shown(in: other))
        window.contentView?.isHidden = true
        XCTAssertNil(MiniAppAgentBridge.shown(in: window))
    }

    func testAPageIsInFrontOfAnotherAppWindowOnlyAsTheMainOne() throws {
        let (page, _) = try makePage(), front = FrontWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        front.isReleasedWhenClosed = false
        XCTAssertFalse(MiniAppAgentBridge.isFront(page.agentHost))
        page.view.host = front.contentView
        XCTAssertTrue(MiniAppAgentBridge.isFront(page.agentHost))
        windows.update(self) { $0.isKey = true }
        for (isKey, isMain) in [(false, false), (true, false), (false, true)] {
            (front.isKey, front.isMain) = (isKey, isMain)
            XCTAssertEqual(MiniAppAgentBridge.list().last?.isFront, isKey || isMain)
        }
    }
}
