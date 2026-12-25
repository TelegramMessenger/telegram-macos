import FeatureNavigation
import PlatformServices
import Postbox
import TelegramCore
import XCTest
@testable import WebAppUI

func webPageTestBot() -> TelegramUser {
    TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(.random(in: 1_000_000_000 ... 2_000_000_000))), accessHash: nil, firstName: "Shop", lastName: nil, username: "shop_bot", phone: nil, photo: [], botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}

final class WebPageSetupTests: XCTestCase {
    func testTheStoreOfAPageFollowsItsAccountAndHiddenChats() {
        let id = UUID()
        for (isDefault, profile, expected) in [(true, id, PlatformWebStore.shared), (true, nil, .shared), (false, id, .profile(id)), (false, nil, .shared)] as [(Bool, UUID?, PlatformWebStore)] {
            let account = PlatformWebStore.account(isDefault: isDefault, profile: profile)
            XCTAssertEqual(account, expected)
            for (isPrivateSpace, isHiddenBot) in [(false, false), (true, false), (false, true), (true, true)] {
                let store = PlatformWebStore.miniApp(account: account, isPrivateSpace: isPrivateSpace, isHiddenBot: isHiddenBot)
                XCTAssertEqual(store, isPrivateSpace || isHiddenBot ? .ephemeral : expected, "\(isDefault) \(isPrivateSpace) \(isHiddenBot)")
            }
        }
    }

    func testATabTakesTheStoreOfItsAccountAndItsBot() throws {
        guard #available(macOS 14.0, *) else { throw XCTSkip("Separate stores need macOS 14") }
        let defaults = UserDefaults.standard, id = Int64.random(in: 1 ... .max), profile = UUID(), key = "_default_account_id", previous = defaults.object(forKey: key)
        defaults.set(profile.uuidString, forKey: "_uuid_\(id)")
        defer { defaults.removeObject(forKey: "_uuid_\(id)"); defaults.set(previous, forKey: key) }
        let bot = EnginePeer(webPageTestBot()), app = BrowserTabData.Data.mainapp(bot: bot, source: .generic), site = BrowserTabData.Data.tonsite(url: "tonsite://one.ton")
        for (current, expected) in [(id, PlatformWebStore.shared), (id - 1, .profile(profile))] {
            defaults.set(current, forKey: key)
            XCTAssertEqual(PlatformWebStore.tab(site, account: id, visibility: .unfiltered), expected)
            XCTAssertEqual(PlatformWebStore.tab(app, account: id, visibility: .unfiltered), expected)
            XCTAssertEqual(PlatformWebStore.tab(app, account: id, visibility: .init(hiddenPeerIds: [bot.id], privatePeerIds: nil)), .ephemeral)
            XCTAssertEqual(PlatformWebStore.tab(app, account: id, visibility: .init(hiddenPeerIds: [], privatePeerIds: [bot.id])), .ephemeral)
        }
    }
}
