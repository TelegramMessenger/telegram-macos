import TelegramCore
import XCTest
@testable import TelegramEngineBackend

final class FolderEditorSaveTests: XCTestCase {
    private func folder(_ id: Int32, _ title: String) -> ChatListFilter {
        .filter(id: id, title: ChatFolderTitle(text: title, entities: [], enableAnimations: true), emoticon: nil, data: ChatListFilterData(
            isShared: false, hasSharedLinks: false, categories: .groups, excludeMuted: false, excludeRead: false,
            excludeArchived: false, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: nil
        ))
    }

    func testUnchangedFolderKeepsTheStoredFolders() {
        let opened = folder(2, "Work"), changedElsewhere = folder(2, "Team"), other = folder(3, "News")
        XCTAssertEqual(FolderEditorSession.storing(opened, replacing: opened, in: [changedElsewhere, other]), [changedElsewhere, other])
        XCTAssertEqual(FolderEditorSession.storing(opened, replacing: opened, in: [other]), [other])
    }

    func testEditedAndNewFoldersAreStored() {
        let opened = folder(2, "Work"), edited = folder(2, "Office"), other = folder(3, "News")
        XCTAssertEqual(FolderEditorSession.storing(edited, replacing: opened, in: [opened, other]), [edited, other])
        XCTAssertEqual(FolderEditorSession.storing(opened, replacing: nil, in: [other]), [other, opened])
    }
}
