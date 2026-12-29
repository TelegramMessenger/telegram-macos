import Foundation
import InAppSettings
import TelegramCore
import XCTest

final class AccountChatChoicesTests: XCTestCase {
    private let channel = EnginePeer.Id(18_492_360), work = EnginePeer.Id(18_492_361), home = EnginePeer.Id(18_492_362)

    private var keys: [String] {
        ["\(channel)_m_muted", "\(channel)_monoforum_state", "pendingRequests2_\(channel)"].flatMap { name in
            [name, "\(name)_\(work.toInt64())", "\(name)_\(home.toInt64())"]
        }
    }

    override func setUp() {
        super.setUp()
        for key in keys { UserDefaults.standard.removeObject(forKey: key) }
        addTeardownBlock { [keys] in for key in keys { UserDefaults.standard.removeObject(forKey: key) } }
    }

    func testWhatOneAccountChoseAboutAChatLeavesTheOtherAsItWas() {
        FastSettings.toggleChannelMessagesMuted(channel, account: work)
        FastSettings.setMonoforumState(channel, account: work, state: .horizontal)
        FastSettings.dismissPendingRequests([EnginePeer.Id(1)], for: channel, account: work)

        XCTAssertTrue(FastSettings.isChannelMessagesMuted(channel, account: work))
        XCTAssertFalse(FastSettings.isChannelMessagesMuted(channel, account: home))
        XCTAssertEqual(FastSettings.monoforumState(channel, account: work), .horizontal)
        XCTAssertNotEqual(FastSettings.monoforumState(channel, account: home), .horizontal)
        XCTAssertFalse(FastSettings.canBeShownPendingRequests([EnginePeer.Id(1)], for: channel, account: work))
        XCTAssertTrue(FastSettings.canBeShownPendingRequests([EnginePeer.Id(1)], for: channel, account: home))
    }

    func testAChoiceStoredBeforeGoesToOneAccountAndItsOldKeyGoes() {
        UserDefaults.standard.set(true, forKey: "\(channel)_m_muted")

        XCTAssertTrue(FastSettings.isChannelMessagesMuted(channel, account: work))
        XCTAssertNil(UserDefaults.standard.object(forKey: "\(channel)_m_muted"))
        XCTAssertFalse(FastSettings.isChannelMessagesMuted(channel, account: home))
    }
}
