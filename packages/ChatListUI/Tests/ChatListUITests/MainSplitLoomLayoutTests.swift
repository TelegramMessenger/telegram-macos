import InputDataUI
import LoomCore
import LoomUI
import XCTest
@testable import ChatListUI

final class MainSplitLoomLayoutTests: XCTestCase {
    func testBundledFolderDefaults() {
        let layout = MainSplitLoomLayout.current
        XCTAssertEqual(layout.sidebarSide, .leading)
        XCTAssertEqual(layout.foldersSide, .leading)
        XCTAssertEqual(layout.foldersWidth, 90)
        XCTAssertEqual(layout.foldersCollapsedWidth, 90)
        XCTAssertTrue(layout.foldersUnderWindowButtons)
    }

    func testInvalidMetadataFallsBackToLeadingAndRegularWidth() {
        let document = Document(meta: LoomRecord([
            "layout": "unknown", "foldersSide": "unknown", "foldersWidth": 104,
            "foldersCollapsedWidth": -4, "foldersUnderWindowButtons": "false"
        ]))
        let layout = MainSplitLoomLayout(document: document)
        XCTAssertEqual(layout.sidebarSide, .leading)
        XCTAssertEqual(layout.foldersSide, .leading)
        XCTAssertEqual(layout.foldersWidth, 104)
        XCTAssertEqual(layout.foldersCollapsedWidth, 104)
        XCTAssertTrue(layout.foldersUnderWindowButtons)
    }

    #if DEBUG
    func testCheckoutRevisionUpdatesOpenSplitSettings() {
        let previous = LoomScreenSource.liveDocuments
        let previousResolver = LoomScreenSource.developmentResolver
        let revisions = LoomLiveRevisions()
        LoomScreenSource.liveDocuments = (revisions, { _, _ in })
        LoomScreenSource.developmentResolver = nil
        defer {
            LoomScreenSource.liveDocuments = previous
            LoomScreenSource.developmentResolver = previousResolver
        }

        XCTAssertEqual(MainSplitLoomLayout.current.foldersSide, .leading)
        let changed = expectation(description: "folder layout updates")
        let observation = MainSplitLoomLayout.observe { layout in
            XCTAssertEqual(layout.sidebarSide, .leading)
            XCTAssertEqual(layout.foldersSide, .trailing)
            XCTAssertEqual(layout.foldersWidth, 104)
            XCTAssertEqual(layout.foldersCollapsedWidth, 56)
            XCTAssertFalse(layout.foldersUnderWindowButtons)
            changed.fulfill()
        }
        revisions.publish(id: "main.split", document: Document(meta: LoomRecord([
            "layout": "leading", "foldersSide": "trailing", "foldersWidth": 104,
            "foldersCollapsedWidth": 56, "foldersUnderWindowButtons": false
        ])))
        withExtendedLifetime(observation) {
            wait(for: [changed], timeout: 3)
        }
        XCTAssertEqual(MainSplitLoomLayout.current.foldersSide, .trailing)
    }
    #endif
}
