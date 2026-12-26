import TelegramCore
import XCTest
@testable import TelegramEngineBackend

final class FolderSharingLimitsTests: XCTestCase {
    private func folder(_ id: Int32, shared: Bool = false, links: Bool = false) -> ChatListFilter {
        .filter(id: id, title: ChatFolderTitle(text: "Folder \(id)", entities: [], enableAnimations: false), emoticon: nil, data: ChatListFilterData(isShared: shared, hasSharedLinks: links, categories: [],
            excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: nil))
    }

    func testFoldersAndLinksStopAtTheLimitOfTheAccount() {
        for (name, current, premium, folderLimit, linkLimit, folders, links) in [
            ("both full, free", folder(1), false, 1, 0, true, true), ("both full, Premium", folder(1), true, 1, 0, true, false), ("an own shared folder takes no new place", folder(1, shared: true, links: true), true, 1, 0, false, true),
            ("a joined folder takes one", folder(1, shared: true), false, 1, 0, true, true), ("room for both", folder(1), false, 2, 1, false, false),
        ] {
            let limits = folderSharingLimits([folder(9, shared: true)], current: current, links: nil, isPremium: premium, folderLimit: folderLimit, linkLimit: linkLimit)
            XCTAssertEqual(limits.limitFilters, folders, name)
            XCTAssertEqual(limits.limitInvites, links, name)
        }
    }
}
