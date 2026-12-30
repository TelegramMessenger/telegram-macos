@testable import InAppSettings
import TelegramCore
import XCTest

final class AccountChatChoicesTests: XCTestCase {
    private let channel = EnginePeer.Id(18_492_360), work = EnginePeer.Id(18_492_361), home = EnginePeer.Id(18_492_362)

    private func preferences(_ account: EnginePeer.Id, _ legacy: [String: Any] = [:]) -> AccountPreferences {
        let id = account == work ? Int64(1) : 2
        return AccountPreferences(id, store: SettingsTable(SettingsMigration.account(legacy, record: id, peer: account.toInt64(), records: [1, 2])))
    }

    func testWhatOneAccountChoseAboutAChatLeavesTheOtherAsItWas() {
        let a = preferences(work), b = preferences(home), request = [EnginePeer.Id(1)]
        a.toggleChannelMessagesMuted(channel)
        a.setMonoforumState(channel, state: .horizontal)
        a.dismissPendingRequests(request, for: channel)
        XCTAssertTrue(a.isChannelMessagesMuted(channel))
        XCTAssertFalse(b.isChannelMessagesMuted(channel))
        XCTAssertEqual(a.monoforumState(channel), .horizontal)
        XCTAssertNotEqual(b.monoforumState(channel), .horizontal)
        XCTAssertFalse(a.canBeShownPendingRequests(request, for: channel))
        XCTAssertTrue(b.canBeShownPendingRequests(request, for: channel))
    }

    func testAChoiceStoredBeforeGoesToOneAccountAndItsOldKeyGoes() {
        let key = "\(channel)_m_muted", old = [key: true], other = preferences(home, old)
        XCTAssertTrue(preferences(work, old).isChannelMessagesMuted(channel))
        XCTAssertNil(other.store.value(key, as: Bool.self))
        XCTAssertFalse(other.isChannelMessagesMuted(channel))
        let scoped: [String: Any] = [key: true, "\(key)_\(work.toInt64())": false, "\(channel)_monoforum_state_\(home.toInt64())": 2, "pendingRequests2_\(channel)_\(home.toInt64())": [1]]
        let a = preferences(work, scoped), b = preferences(home, scoped)
        XCTAssertFalse(a.isChannelMessagesMuted(channel))
        XCTAssertEqual(b.monoforumState(channel), .sidebar)
        XCTAssertNotEqual(a.monoforumState(channel), .sidebar)
        XCTAssertFalse(b.canBeShownPendingRequests([EnginePeer.Id(1)], for: channel))
        XCTAssertTrue(a.canBeShownPendingRequests([EnginePeer.Id(1)], for: channel))
    }
}
