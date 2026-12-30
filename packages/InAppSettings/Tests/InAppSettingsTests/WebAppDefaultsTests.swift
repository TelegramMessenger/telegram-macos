@testable import InAppSettings
import TelegramCore
import XCTest

final class WebAppDefaultsTests: XCTestCase {
    private let bot = EnginePeer.Id(18492355)
    private let account = EnginePeer.Id(18492356)
    private let otherAccount = EnginePeer.Id(18492357)

    private let prefs = AccountPreferences(1, store: SettingsTable())
    private let other = AccountPreferences(2, store: SettingsTable())

    func testLaunchConsentStaysWithTheAccountThatGaveIt() {
        prefs.markWebAppAsConfirmed(bot, accountId: account)
        XCTAssertFalse(prefs.shouldConfirmWebApp(bot, accountId: account))
        XCTAssertTrue(prefs.shouldConfirmWebApp(bot, accountId: otherAccount))
        XCTAssertTrue(other.shouldConfirmWebApp(bot, accountId: otherAccount))
    }

    func testCaptureGrantStaysWithTheAccountThatGaveIt() {
        prefs.allowBotAccessTo(0, peerId: bot, accountId: account)
        XCTAssertTrue(prefs.botAccessTo(0, peerId: bot, accountId: account))
        XCTAssertFalse(prefs.botAccessTo(0, peerId: bot, accountId: otherAccount))
        XCTAssertFalse(other.botAccessTo(0, peerId: bot, accountId: otherAccount))
    }
}
