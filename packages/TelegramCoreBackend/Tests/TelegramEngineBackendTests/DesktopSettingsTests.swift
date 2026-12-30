import AccountTestSupport
import Foundation
import InAppSettings
import TelegramCore
import XCTest

final class DesktopSettingsTests: XCTestCase {
    func testTwoAccountsShareArchiveAndPerksButMustRepeatAgeAndPaymentChecks() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try OfflineAccount.open(at: folder.path), manager = first.manager, peer = EnginePeer.Id(123)
        let second = try OfflineAccount.open(at: folder.path, manager: manager, ownId: EnginePeer.Id(42))
        let legacy: [String: Any] = ["kArchiveIsHidden": 2, "dismissedPerks": ["stories"], "kAgeVerification2": 123.5, "\(peer)_confirm_paid_5_4": true]
        DesktopSettingsBackend.open(manager, in: folder) { legacy }
        for account in [first.account, second.account] {
            DesktopSettingsBackend.open(TelegramEngine(account: account)) { legacy }
            let prefs = AccountPreferences(account.id.int64)
            XCTAssertEqual(prefs.archiveStatus, .hidden(true))
            XCTAssertFalse(prefs.premiumPerks.contains("stories"))
            XCTAssertNil(prefs.lastAgeVerification)
            XCTAssertFalse(prefs.needConfirmPaid(peer, price: 5))
            prefs.archiveStatus = .normal
            DesktopSettingsBackend.removeAccount(account.id.int64)
            DesktopSettingsBackend.open(manager, in: folder) { XCTFail("Repeated migration"); return legacy }
        }
    }

    func testRestartKeepsLastWriteAndLogoutDoesNotRestoreOldBotGrants() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = try OfflineAccount.open(at: folder.path), id = old.account.id.int64, bot = EnginePeer.Id(123)
        let manager = old.manager, engine = TelegramEngine(account: old.account)
        _ = try OfflineAccount.first(manager.transaction { $0.createRecord([.loggedOut(LoggedOutAccountAttribute())]) })
        let captureKey = "wk2_bot_access_1_\(old.account.peerId.toInt64())_\(bot.toInt64())"
        let legacy: [String: Any] = ["kPlayingVideoRate": 1.25, captureKey: true, "kArchiveIsHidden": 1, "dismissedPerks": ["stories"], "kAgeVerification2": 123.5, "\(bot)_confirm_paid_5_4": true]
        DesktopSettingsBackend.open(manager, in: folder) { legacy }
        DesktopSettingsBackend.open(engine) { legacy }
        let preferences = AccountPreferences(id)
        XCTAssertEqual(preferences.archiveStatus, .collapsed)
        XCTAssertFalse(preferences.premiumPerks.contains("stories"))
        XCTAssertEqual(preferences.lastAgeVerification, 123.5)
        XCTAssertTrue(preferences.needConfirmPaid(bot, price: 5))
        preferences.toggleChannelMessagesMuted(bot)
        XCTAssertTrue(preferences.isChannelMessagesMuted(bot))
        XCTAssertTrue(preferences.botAccessTo(1, peerId: bot, accountId: old.account.peerId))
        XCTAssertEqual(DeviceSettings.playingVideoRate, 1.25)
        for rate in [2.0, 0.5, 1.75] { DeviceSettings.setPlayingVideoRate(rate); XCTAssertEqual(DeviceSettings.playingVideoRate, rate) }
        DesktopSettingsBackend.open(manager, in: folder) { XCTFail("Reimported device defaults"); return legacy }
        XCTAssertEqual(DeviceSettings.playingVideoRate, 1.75)
        DesktopSettingsBackend.close(id)
        XCTAssertFalse(preferences.botAccessTo(1, peerId: bot, accountId: old.account.peerId))
        DesktopSettingsBackend.open(engine) { XCTFail("Reimported account defaults"); return legacy }
        XCTAssertTrue(AccountPreferences(id).botAccessTo(1, peerId: bot, accountId: old.account.peerId))
        XCTAssertTrue(AccountPreferences(id).isChannelMessagesMuted(bot))
        DesktopSettingsBackend.removeAccount(id)
        DesktopSettingsBackend.flush()
        _ = try OfflineAccount.first(manager.transaction { $0.updateRecord(old.account.id) { _ in nil } })
        let new = try OfflineAccount.open(at: folder.path, manager: manager)
        DesktopSettingsBackend.open(TelegramEngine(account: new.account)) { XCTFail("Imported a deleted account's grants"); return legacy }
        defer { DesktopSettingsBackend.close(new.account.id.int64) }
        let fresh = AccountPreferences(new.account.id.int64)
        XCTAssertFalse(fresh.isChannelMessagesMuted(bot))
        XCTAssertFalse(fresh.botAccessTo(1, peerId: bot, accountId: new.account.peerId))
        XCTAssertEqual(fresh.archiveStatus, .normal)
        XCTAssertTrue(fresh.premiumPerks.contains("stories"))
        XCTAssertNil(fresh.lastAgeVerification)
        XCTAssertFalse(fresh.needConfirmPaid(bot, price: 5))
    }
}
