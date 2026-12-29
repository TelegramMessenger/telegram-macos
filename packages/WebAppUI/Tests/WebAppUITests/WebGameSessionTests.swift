import InputDataUI
import LoomCore; import LoomUI
import MiniAppSecurity
import PlatformServices
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import WebAppUI

final class WebGameSessionTests: WebPageTestCase {
    private var events: [String] = []
    private let game = TelegramMediaGame(gameId: 1, accessHash: 2, name: "lumberjack", title: "Lumberjack", description: "", image: nil, file: nil)

    private func makePage() -> WebGameSession {
        let page = WebGameSession(context: context, messageId: EngineMessage.Id(peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7)), namespace: Namespaces.Message.Cloud, id: 1), gameUrl: "https://game.example/play?x=1", browser: link(), webViews: webViews)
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

    func testTheScreenReadsTheGameOfItsMessageFromThePage() throws {
        let bot = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7))
        let id = EngineMessage.Id(peerId: bot, namespace: Namespaces.Message.Cloud, id: 1)
        try openAccount()
        let saved = expectation(description: "Game message stored")
        let write = context.account.postbox.transaction { [game] transaction in
            transaction.updatePeersInternal([TelegramUser(id: bot, accessHash: .personal(1), firstName: "Bot", lastName: nil, username: "gamebot", phone: nil, photo: [], botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)]) { $1 }
            _ = transaction.addMessages([.init(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: bot, text: "", attributes: [], media: [game])], location: .UpperHistoryBlock)
        }.start(completed: { saved.fulfill() })
        defer { write.dispose() }
        wait(for: [saved], timeout: 20)
        var seen: [String] = []
        libraries.implementAction("ui.share") { values, _ in seen.append(values.last?.text ?? "") }
        let usual = (LoomScreenConfiguration.missingScreen, LoomScreenConfiguration.missingLibrary)
        defer { (LoomScreenConfiguration.missingScreen, LoomScreenConfiguration.missingLibrary) = usual }
        (LoomScreenConfiguration.missingScreen, LoomScreenConfiguration.missingLibrary) = ({ seen.append($0) }, { seen.append($0.components(separatedBy: " ")[0]) })
        webViews.host = LoomHostView(frame: .zero)
        let tab = try XCTUnwrap(WebGamePage(context: context, messageId: id, gameUrl: "https://game.example/play?x=1", browser: link()))
        _ = (tab.controller as? LoomScreenController)?.view
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
        view.send(.window(window))
        tab.page.menuPick(.string("share_game"))
        view.send(message("share_score", from: "https://game.example"))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
        XCTAssertEqual(seen, ["\(context.meUrlPrefix)gamebot?game=lumberjack", "share.modal"])
    }

    func testClosingTheTabEndsThePageAndReleasesIt() {
        weak var weakPage: WebGameSession?
        autoreleasepool {
            let page = makePage()
            page.start(with: game, peer: nil)
            weakPage = page
        }
        XCTAssertNil(weakPage)
        XCTAssertEqual(view.actions.last, .close)
        XCTAssertFalse(view.send(message("share_score", from: "https://game.example")))
        XCTAssertEqual(decide(request("https://game.example")), false)
        XCTAssertEqual(events, [])
    }
}
