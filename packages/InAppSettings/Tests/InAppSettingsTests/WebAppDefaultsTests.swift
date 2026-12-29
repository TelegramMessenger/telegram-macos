import Foundation
import InAppSettings
import TelegramCore
import XCTest

final class WebAppDefaultsTests: XCTestCase {
    private let bot = EnginePeer.Id(18492355)
    private let account = EnginePeer.Id(18492356)
    private let otherAccount = EnginePeer.Id(18492357)

    private func removeKeys() {
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("\(bot)_kConfirmWebApp") || (key.hasPrefix("wk2_bot_access_") && key.hasSuffix("_\(bot.toInt64())")) {
            defaults.removeObject(forKey: key)
        }
    }

    override func setUp() {
        super.setUp()
        removeKeys()
    }

    override func tearDown() {
        removeKeys()
        super.tearDown()
    }

    func testLaunchConsentStaysWithTheAccountThatGaveIt() {
        FastSettings.markWebAppAsConfirmed(bot, accountId: account)
        XCTAssertFalse(FastSettings.shouldConfirmWebApp(bot, accountId: account))
        XCTAssertTrue(FastSettings.shouldConfirmWebApp(bot, accountId: otherAccount))
    }

    func testCaptureGrantStaysWithTheAccountThatGaveIt() {
        FastSettings.allowBotAccessTo(0, peerId: bot, accountId: account)
        XCTAssertTrue(FastSettings.botAccessTo(0, peerId: bot, accountId: account))
        XCTAssertFalse(FastSettings.botAccessTo(0, peerId: bot, accountId: otherAccount))
    }
}
