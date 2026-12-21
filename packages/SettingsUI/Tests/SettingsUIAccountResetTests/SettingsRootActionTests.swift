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

    private func source(premium: Bool = true, dictator: Value? = ["installed": true], wallet: Bool = true, user: TelegramUser? = nil, isPremium: Bool = false, twoStep: TwoStepVeriticationAccessConfiguration? = nil, passwordSetupRequested: Bool = false, support: Bool = false, proxy: (servers: Int, enabled: Bool, status: String) = (0, false, "connecting"), update: Value? = nil, passport: Bool = false, stars: StarsAmount? = nil, ton: StarsAmount? = nil, starsBlocked: Bool = false) -> SettingsRootSource {
        SettingsRootSource(
            user: user,
            story: nil,
            peer: user,
            isPremium: isPremium,
            twoStep: twoStep,
            passwordSetupRequested: passwordSetupRequested,
            accountPicker: SettingsRootAccountPicker(accounts: [], current: AccountRecordId(rawValue: 42), support: support,
                                                     hiddenChatsPrivate: false, premiumBlocked: !premium),
            walletInstalled: wallet,
            walletAvailable: wallet,
            walletBalance: nil,
            attachedBots: [],
            testingEnvironment: false,
            proxy: proxy,
            notifications: .authorized,
            privacy: nil,
            lockdown: false,
            sessions: 3,
            language: "English",
            update: update,
            hasPassport: passport,
            starsBlocked: starsBlocked,
            stars: stars,
            ton: ton,
            dictator: dictator
        )
    }

    private func actionName(_ action: SettingsRootAction?) -> String? {
        action.map { Mirror(reflecting: $0).children.first?.label ?? String(describing: $0) }
    }

    func testEveryRowIdDispatchesItsOwnAction() {
        let source = source()
        guard case .profile(inSettings: true)? = SettingsRootAction.resolve("myAccount", source: source) else { return XCTFail("My Account must push peer info in Settings") }
        guard case .profile(inSettings: false)? = SettingsRootAction.resolve("stories", source: source) else { return XCTFail("My Profile must keep root navigation") }
        for id in ["filters", "premium", "business", "gift", "dictator"] {
            XCTAssertEqual(actionName(SettingsRootAction.resolve(id, source: source)), id, id)
        }
    }

    func testRowsTheDocumentHandlesHaveNoAction() {
        let source = source()
        for id in ["about", "wallet", "appearance"] {
            XCTAssertNil(SettingsRootAction.resolve(id, source: source), id)
        }
    }

    func testRowsWithoutSourceDataDispatchNothing() {
        let source = source()
        for id in ["info", "setStatus", "setProfileColor", "set2Fa", "showAccountLimit", "proxy", "update", "passport", "stars", "ton", "account:42", "accountWindow:42", "accountLogout:42", "bot:7", "faq", "ask", "unknown", ""] {
            XCTAssertNil(SettingsRootAction.resolve(id, source: source), id)
        }
    }

    func testPremiumRowsFollowPremiumAvailability() {
        let blocked = source(premium: false)
        for id in ["premium", "business", "gift"] {
            XCTAssertNil(SettingsRootAction.resolve(id, source: blocked), id)
        }
    }

    func testGatesStayInSwiftWhateverTheDocumentShows() {
        let balance = StarsAmount(value: 5, nanos: 0)
        XCTAssertNil(SettingsRootAction.resolve("stars", source: source(stars: balance, starsBlocked: true)))
        XCTAssertNil(SettingsRootAction.resolve("stars", source: source(premium: false, stars: balance)))
        XCTAssertNil(SettingsRootAction.resolve("ton", source: source(premium: false, ton: balance)))
        XCTAssertNil(SettingsRootAction.resolve("update", source: source(support: true, update: ["status": "version"])))
    }

    func testOptionalRowsFollowTheirSourceData() {
        let hidden = source(dictator: nil, wallet: false)
        XCTAssertNil(SettingsRootAction.resolve("dictator", source: hidden))
    }

    func testDataBackedRowsResolveToTheirActions() {
        let user = user()
        let source = source(user: user, isPremium: true, twoStep: .notSet(pendingEmail: nil), passwordSetupRequested: true, proxy: (1, true, "online"), update: ["status": "version", "displayVersion": "1", "buildVersion": "0"], passport: true, stars: StarsAmount(value: 5, nanos: 0), ton: StarsAmount(value: 1, nanos: 0))
        for id in ["info", "setStatus", "setProfileColor", "set2Fa", "addAccount", "proxy", "update", "stars", "ton"] {
            let expected = id == "info" ? "editAccount" : id
            XCTAssertEqual(actionName(SettingsRootAction.resolve(id, source: source)), expected, id)
        }
        XCTAssertNil(SettingsRootAction.resolve("passport", source: source))
    }

    func testStatusRowNeedsAPremiumUser() {
        let user = user()
        XCTAssertNil(SettingsRootAction.resolve("setStatus", source: source(user: user, isPremium: false)))
        XCTAssertEqual(actionName(SettingsRootAction.resolve("setProfileColor", source: source(user: user, isPremium: false))), "setProfileColor")
    }

    func testProtectAccountRequiresUnconfiguredTwoStepAndServerFlag() {
        let noPassword = TwoStepVeriticationAccessConfiguration.notSet(pendingEmail: nil)
        let hasPassword = TwoStepVeriticationAccessConfiguration.set(hint: "", hasRecoveryEmail: false, hasSecureValues: false, pendingResetTimestamp: nil)
        XCTAssertNil(SettingsRootAction.resolve("set2Fa", source: source(twoStep: noPassword)))
        XCTAssertEqual(actionName(SettingsRootAction.resolve("set2Fa", source: source(twoStep: noPassword, passwordSetupRequested: true))), "set2Fa")
        XCTAssertNil(SettingsRootAction.resolve("set2Fa", source: source(passwordSetupRequested: true)))
        XCTAssertNil(SettingsRootAction.resolve("set2Fa", source: source(twoStep: hasPassword, passwordSetupRequested: true)))
    }

    func testAccountCreationActionsRecheckAccountAvailability() {
        XCTAssertEqual(actionName(SettingsRootAction.resolve("beginAddingAccount", source: source())), "addAccount")
        XCTAssertNil(SettingsRootAction.resolve("showAccountLimit", source: source()))
        for id in ["addAccount", "beginAddingAccount", "showAccountLimit"] {
            XCTAssertNil(SettingsRootAction.resolve(id, source: source(support: true)))
        }
    }
}
