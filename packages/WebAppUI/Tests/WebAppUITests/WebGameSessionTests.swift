import LoomCore
import MiniAppSecurity
import PlatformServices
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

    func testAGameWithoutAPictureShowsTheErrorAndKeepsItsName() {
        let page = makePage()
        var states: [WebpageModalState] = []
        let updates = page.externalState.start(next: { states.append($0) })
        page.start(with: game, peer: nil)
        for (host, error) in [(window.contentView, nil), (nil, .generic)] as [(PlatformHost?, RequestWebViewError?)] {
            view.host = host
            view.send(.failed(.other, isCommitted: false))
            XCTAssertEqual(states.last?.error, error)
        }
        XCTAssertEqual(states.map(\.title), ["Lumberjack", "Lumberjack"])
        updates.dispose()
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
        let page = makePage(), other = TestWindow.make(.zero)
        view.host = window.contentView
        view.send(.window(window)); view.send(.window(window))
        XCTAssertEqual(try window.pressEscape(), .invoked)
        XCTAssertEqual(window.contentView?.isHidden, false)
        view.send(.window(other))
        XCTAssertEqual(try window.pressEscape(), .invokeNext)
        XCTAssertEqual(try other.pressEscape(), .invoked)
        view.send(.window(nil))
        XCTAssertEqual(window.contentView?.isHidden, true)
        XCTAssertEqual(try other.pressEscape(), .invokeNext)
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
