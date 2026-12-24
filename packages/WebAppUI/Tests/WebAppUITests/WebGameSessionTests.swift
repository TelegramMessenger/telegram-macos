@testable import LoomAppKit
import LoomCore
import MiniAppSecurity
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import WebAppUI

final class WebGameSessionTests: WebPageTestCase {
    private var events: [String] = []
    private let game = TelegramMediaGame(gameId: 1, accessHash: 2, name: "lumberjack", title: "Lumberjack", description: "", image: nil, file: nil)

    private func makePage() -> WebGameSession {
        let page = WebGameSession(context: context, gameUrl: "https://game.example/play?x=1", browser: link(), webViews: webViews)
        page.show { [unowned self] in events.append($0.text) }
        return page
    }

    func testTheGameLoadsOnceFromTheCacheWithATimeLimitWhenItIsKnown() {
        let page = makePage()
        XCTAssertEqual(view.actions, [])
        page.start(with: game, peer: nil)
        page.show { _ in }
        XCTAssertEqual(webViews.views.count, 1)
        XCTAssertEqual(view.actions, [.load(PlatformWebRequest(URL(string: "https://game.example/play?x=1")!, prefersCache: true, timeout: 15))])
        XCTAssertEqual(view.setup.messageName, "performAction")
        XCTAssertEqual(view.setup.scripts, [PlatformWebScript(WebAppBridgeSecurity.eventProxySource)])
        XCTAssertFalse(view.setup.isLockedDown)
        page.reloadPage()
        XCTAssertEqual(view.actions.last, .reload)
    }

    func testLockdownHardensTheViewAndKeepsItsDataPrivate() {
        lockdown([.advancedWebFeatures: .never])
        let page = makePage()
        XCTAssertTrue(view.setup.isLockedDown)
        XCTAssertEqual(view.setup.store, .ephemeral)
        withExtendedLifetime(page) {}
    }

    func testOnlyNamedMessagesOfTheMainFrameReachTheDocument() {
        let page = makePage()
        view.send(message("share_score", from: "https://game.example"))
        view.send(message("share_score", from: "https://game.example", isMainFrame: false))
        for body in [nil, "share_score", ["eventData": "{}"], ["eventName": 7]] as [Any?] { view.send(.message(PlatformWebMessage(body: body, isMainFrame: true, origin: nil))) }
        XCTAssertEqual(events, ["share_score"])
        lockdown([.miniApps: .never])
        view.send(message("share_score", from: "https://game.example"))
        XCTAssertEqual(events, ["share_score"])
        withExtendedLifetime(page) {}
    }

    func testNavigationFollowsTheMiniAppAndLinkRules() {
        let page = makePage()
        XCTAssertEqual(decide(request("https://other.example", isLink: true)), true)
        lockdown([.links: .ask])
        XCTAssertEqual(decide(request("https://other.example", isLink: true)), true)
        lockdown([.links: .never])
        XCTAssertEqual(decide(request("https://other.example")), true)
        XCTAssertEqual(decide(request("https://other.example", isLink: true)), false)
        view.send(.window(window))
        XCTAssertEqual(decide(request("https://other.example", isLink: true)), false)
        lockdown([.miniApps: .never])
        XCTAssertEqual(decide(request("https://game.example/next")), false)
        XCTAssertEqual(decide(request("https://game.example/frame", target: .subframe)), false)
        withExtendedLifetime(page) {}
    }

    func testEscapeBelongsToTheWindowThePageIsIn() throws {
        let page = makePage(), other = Window(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        other.isReleasedWhenClosed = false
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: KeyboardKey.Escape.rawValue))
        func escape(_ window: Window) -> KeyHandlerResult { window.routeKeyDown(key, isKeyWindow: { true }) }
        view.host = window.contentView
        view.send(.window(window)); view.send(.window(window))
        XCTAssertEqual(escape(window), .invoked)
        XCTAssertEqual(window.contentView?.isHidden, false)
        view.send(.window(other))
        XCTAssertEqual(escape(window), .invokeNext)
        XCTAssertEqual(escape(other), .invoked)
        view.send(.window(nil))
        XCTAssertEqual(window.contentView?.isHidden, true)
        XCTAssertEqual(escape(other), .invokeNext)
        XCTAssertEqual(events, ["escape", "escape"])
        withExtendedLifetime(page) {}
    }

    func testClosingTheTabEndsThePageAndReleasesItsSource() {
        var released = 0
        weak var weakPage: WebGameSession?
        autoreleasepool {
            let page = makePage()
            page.releaseSource = { released += 1 }
            page.start(with: game, peer: nil)
            weakPage = page
        }
        XCTAssertNil(weakPage)
        XCTAssertEqual(released, 1)
        XCTAssertEqual(view.actions.last, .close)
        XCTAssertFalse(view.send(message("share_score", from: "https://game.example")))
        XCTAssertEqual(decide(request("https://game.example")), false)
        XCTAssertEqual(events, [])
    }
}
