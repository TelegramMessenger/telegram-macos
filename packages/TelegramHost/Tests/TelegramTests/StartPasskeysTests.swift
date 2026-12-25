#if os(Linux)
import Foundation
@testable import PlatformLinux
import PlatformServices
@testable import SecurityKeyFixtures
@testable import TelegramStart
import XCTest

final class StartPasskeysTests: XCTestCase {
    private let notices = NSLock()
    private var shown: [LinuxPasskeyText?] = []

    func testTheServicesTheProgramInstallsHavePasskeys() {
        XCTAssertNotNil(StartServices.options().passkeys)
    }

    func testEveryNoticeIsTheAppsOwnTextAndNeverAMissingKey() {
        let all: [LinuxPasskeyText] = [
            .title, .insertKey, .touchKey, .touchChosenKey, .scanFinger, .wrongFinger, .enterPIN(relyingParty: "telegram.org"), .pinLabel, .wrongPIN(triesLeft: 3), .unusualPIN(minimum: 4),
            .chooseAccount(name: "Ann"), .logIn, .otherAccount, .noAccess, .noPINProgram, .noPasskey(relyingParty: "telegram.org"), .keyFull, .pinBlocked, .pinPaused, .pinMissing, .pinExpired,
            .timedOut, .failed,
        ]
        for notice in all {
            XCTAssertEqual(StartPasskeys.text(notice), notice.english, "\(notice)")
        }
    }

    func testAKeyWithoutAPasskeyForTheSiteIsSaidInTheAppsWords() throws {
        let key = SimulatedSecurityKey()
        key.passkeys = []
        let devices = SecurityKeyDevices(names: { ["hidraw0"] }, connect: { _ in key.connectBySocket() })
        let passkeys = LinuxPasskeys(devices: devices, dialog: ScriptedDialog(), limits: SecurityKeyCeremony.Limits(step: 10, total: 20, silence: 3, rescan: 0.05), text: StartPasskeys.text,
                                     show: { [self] notice in notices.withLock { shown.append(notice) } }, parentWindow: { _ in nil }, deliver: { $0() })
        let done = expectation(description: "answer")
        var answer: PlatformPasskeyAssertion?
        passkeys.assert(relyingParty: "telegram.org", challenge: Data([1, 2, 3]), anchor: nil) {
            answer = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 20)
        XCTAssertNil(answer)
        let said = notices.withLock { shown.compactMap { $0 }.filter { $0 != .touchKey }.map(StartPasskeys.text) }
        XCTAssertEqual(said, ["This security key has no passkey for telegram.org."])
    }
}
#endif
