import XCTest
import TelegramCore
import LockdownMode
@testable import WebAppUI

final class BrowserLockdownPolicyTests: XCTestCase {
    func testMiniAppEntryPointsAndGamesShareTheirRule() {
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(100))
        let bot = EnginePeer(TelegramUser(id: peerId, accessHash: nil, firstName: "Bot", lastName: nil, username: nil, phone: nil, photo: [], botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
        let tabs: [BrowserTabData.Data] = [
            .mainapp(bot: bot, source: .generic),
            .simple(bot: bot, url: nil, buttonText: "", source: .generic),
            .webapp(bot: bot, peerId: peerId, buttonText: "", url: nil, payload: nil, threadId: nil, replyTo: nil, fromMenu: false),
            .straight(bot: bot, peerId: peerId, title: "", result: RequestWebViewResult(flags: [], queryId: nil, url: "https://example.com", keepAliveSignal: nil)),
            .game(url: "https://example.com/game", peerId: peerId, messageId: EngineMessage.Id(peerId: peerId, namespace: 0, id: 1))
        ]
        XCTAssertTrue(tabs.allSatisfy { $0.lockdownCategory == .miniApps && $0.lockdownScope == .baseline })
        XCTAssertEqual(BrowserTabData.Data.tonsite(url: "tonsite://example").lockdownCategory, .links)
        XCTAssertEqual(BrowserTabData.Data.tonsite(url: "tonsite://example").lockdownScope, .extended)
        let page = TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: 1), content: .Pending(0, nil))
        XCTAssertEqual(BrowserTabData.Data.instantView(url: "https://example.com", webPage: page, anchor: nil).lockdownCategory, .links)
        XCTAssertEqual(BrowserTabData.Data.instantView(url: "https://example.com", webPage: page, anchor: nil).lockdownScope, .extended)
    }
}
