import Foundation
@testable import TelegramEngineBackend
import XCTest

final class LoomPasskeyDataTests: XCTestCase {
    private func read(_ domain: String) -> LoomAppDataAuthBackend.PasskeyChallengeData? {
        LoomAppDataAuthBackend.parsePasskeyData(#"{"publicKey":{"challenge":"-_8B","rpId":"\#(domain)"}}"#)
    }

    func testReadsTheChallengeForTelegram() {
        let data = read("telegram.org")
        XCTAssertEqual(data?.relyingPartyIdentifier, "telegram.org")
        XCTAssertEqual(data?.challengeData, Data([0xfb, 0xff, 0x01]))
    }

    func testDropsTheDataOfOtherDomains() {
        for domain in ["example.org", "web.telegram.org", "telegram.org.example", "Telegram.org", "telegram.org.", "telegram.org\\u0000", "telegr\u{430}m.org", ""] {
            XCTAssertNil(read(domain), domain)
        }
    }
}
