import XCTest
import InputDataUI
import LoomCore
import ThemeTestSupport
@testable import LoomUI; import PlatformServices; import LoomSignalBridge
@testable import ChatUI

final class ChatAvatarMenuRulesTests: XCTestCase {
    override func setUp() { super.setUp(); UITestBootstrap.install(); applyMacEnglishStrings() }

    func testRestrictComesOnlyFromTheModerationRule() {
        var facts: [String: Value] = [:]
        for name in ["hasStories", "hasMessage", "peerIsChannel", "peerHasUsername", "chatIsGroup", "chatMonoForum", "log"] { facts[name] = .bool(false) }
        facts["chatIsSupergroup"] = .bool(true)
        facts["historyMode"] = .bool(true)
        facts["admin"] = .record(["broadcast": .bool(false), "isSelf": .bool(false), "canEditRank": .bool(false), "canManageRanks": .bool(false), "canBan": .bool(true), "canAddAdmins": .bool(false)])
        let items = LoomMenuHost.items("chat.avatar.menu", bundle: LoomChatRows.bundle, data: .record(LoomRecord(facts)), custom: { _ in [ContextMenuItem("moderation rule")] }, pick: { _ in })
        let titles = items.filter { !$0.isSeparatorItem }.map(\.title)
        XCTAssertEqual(titles.last, "moderation rule")
        XCTAssertFalse(titles.contains("Restrict"))
    }
}
