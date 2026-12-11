import LoomCore
import XCTest
import Postbox
import TelegramCore
import TelegramContext
@testable import SettingsUI

final class SettingsRootActionTests: XCTestCase {
    private func user() -> TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42)), accessHash: nil, firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func source(premium: Bool = true, dictator: Value? = ["installed": true], wallet: Bool = true, user: TelegramUser? = nil, isPremium: Bool = false, protectsAccount: Bool = false, addAccountTargets: [AccountWithInfo]? = nil, proxyStatus: (enabled: Bool, online: Bool)? = nil, update: Value? = nil, passport: TelegramUser? = nil, stars: StarsAmount? = nil, ton: StarsAmount? = nil) -> SettingsRootSource {
        SettingsRootSource(
            user: user,
            story: nil,
            peer: user,
            isPremium: isPremium,
            twoStep: nil,
            protectsAccount: protectsAccount,
            accounts: [],
            addAccountTargets: addAccountTargets,
            showsWallet: wallet,
            walletBalance: nil,
            bots: [],
            proxyStatus: proxyStatus,
            notificationsDenied: false,
            privacy: nil,
            lockdown: false,
            sessions: 3,
            language: "English",
            update: update,
            passport: passport,
            showsPremium: premium,
            stars: stars,
            ton: ton,
            dictator: dictator
        )
    }

    func testEveryRowIdDispatchesItsOwnAction() {
        let ids = ["stories", "general", "data", "sessions", "appearance", "stickers", "filters", "premium", "business", "gift", "faq", "ask", "dictator", "wallet", "about"]
        let source = source()
        for id in ids {
            XCTAssertEqual(SettingsRootAction.resolve(id, source: source)?.name, id, id)
        }
    }

    func testRowsWithoutSourceDataDispatchNothing() {
        let source = source()
        for id in ["info", "setStatus", "setProfileColor", "set2Fa", "addAccount", "proxy", "update", "passport", "stars", "ton", "account:42", "bot:7", "unknown", ""] {
            XCTAssertNil(SettingsRootAction.resolve(id, source: source), id)
        }
    }

    func testPremiumRowsFollowPremiumAvailability() {
        let blocked = source(premium: false)
        for id in ["premium", "business", "gift"] {
            XCTAssertNil(SettingsRootAction.resolve(id, source: blocked), id)
        }
    }

    func testOptionalRowsFollowTheirSourceData() {
        let hidden = source(dictator: nil, wallet: false)
        XCTAssertNil(SettingsRootAction.resolve("dictator", source: hidden))
        XCTAssertNil(SettingsRootAction.resolve("wallet", source: hidden))
    }

    func testDataBackedRowsResolveToTheirActions() {
        let user = user()
        let source = source(user: user, isPremium: true, protectsAccount: true, addAccountTargets: [], proxyStatus: (true, true), update: ["status": "version", "displayVersion": "1", "buildVersion": "0"], passport: user, stars: StarsAmount(value: 5, nanos: 0), ton: StarsAmount(value: 1, nanos: 0))
        for id in ["info", "setStatus", "setProfileColor", "set2Fa", "addAccount", "proxy", "update", "passport", "stars", "ton"] {
            let expected = id == "info" ? "editAccount" : id
            XCTAssertEqual(SettingsRootAction.resolve(id, source: source)?.name, expected, id)
        }
    }

    func testStatusRowNeedsAPremiumUser() {
        let user = user()
        XCTAssertNil(SettingsRootAction.resolve("setStatus", source: source(user: user, isPremium: false)))
        XCTAssertEqual(SettingsRootAction.resolve("setProfileColor", source: source(user: user, isPremium: false))?.name, "setProfileColor")
    }

    func testPassportCarriesItsPeer() {
        let user = user()
        guard case let .passport(peer)? = SettingsRootAction.resolve("passport", source: source(passport: user)) else {
            return XCTFail("passport did not resolve")
        }
        XCTAssertEqual(peer.id, user.id)
    }
}
