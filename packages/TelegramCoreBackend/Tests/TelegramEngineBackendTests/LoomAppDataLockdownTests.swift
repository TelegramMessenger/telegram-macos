import TelegramCore
import XCTest
@testable import TelegramEngineBackend

final class LoomAppDataLockdownTests: XCTestCase {
    func testPreviousPrivacyIsKeptPerAccount() {
        let first = EnginePeer.Id(7001), second = EnginePeer.Id(7002)
        defer {
            LockdownPreviousPrivacy.clear(account: first)
            LockdownPreviousPrivacy.clear(account: second)
        }
        LockdownPreviousPrivacy(callsEveryone: true, invitesEveryone: true, nonContactChats: .everybody).save(account: first)
        XCTAssertNil(LockdownPreviousPrivacy.load(account: second))
        LockdownPreviousPrivacy(callsEveryone: false, invitesEveryone: false, nonContactChats: .requirePremium).save(account: second)
        XCTAssertEqual(LockdownPreviousPrivacy.load(account: first)?.callsEveryone, true)
        LockdownPreviousPrivacy.clear(account: second)
        XCTAssertEqual(LockdownPreviousPrivacy.load(account: first)?.nonContactChats, .everybody)
    }
}
