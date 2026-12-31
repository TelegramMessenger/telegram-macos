import PlatformServices; import TelegramCore
import XCTest
@testable import ChatListRules

final class ChatListFolderStripTextTests: XCTestCase {
    private let text = ChatListFolderStripText()
    private func folder(_ title: String) -> ChatListFilter {
        .filter(id: 1, title: ChatFolderTitle(text: title, entities: [], enableAnimations: false), emoticon: nil, data: ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: nil))
    }

    func testARevisionChangesOnlyWithTheFolder() {
        let work = text.badgeFilterRevision(folder("Work"), id: "1")
        XCTAssertEqual(text.badgeFilterRevision(folder("Work"), id: "1"), work)
        let other = text.badgeFilterRevision(folder("Work"), id: "2")
        XCTAssertNotEqual(other, work)
        let renamed = text.badgeFilterRevision(folder("Home"), id: "1")
        XCTAssertFalse([work, other].contains(renamed))
        text.retain(titles: ["2"])
        XCTAssertEqual(text.badgeFilterRevision(folder("Work"), id: "2"), other)
        XCTAssertFalse([work, other, renamed].contains(text.badgeFilterRevision(folder("Home"), id: "1")))
    }

    func testAppearanceRevisionFollowsTheColors() {
        let red = PlatformColor(red: 1, green: 0, blue: 0, alpha: 1), blue = PlatformColor(red: 0, green: 0, blue: 1, alpha: 1)
        let first = text.appearanceRevision(colors: [red, blue], family: "system")
        XCTAssertEqual(text.appearanceRevision(colors: [red, blue], family: "system"), first)
        let swapped = text.appearanceRevision(colors: [blue, red], family: "system")
        XCTAssertNotEqual(swapped, first)
        XCTAssertNotEqual(text.appearanceRevision(colors: [blue, red], family: "serif"), swapped)
    }
}
