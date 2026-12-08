import Foundation
import InputDataUI
import LoomCompiler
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

    func testUserOverrideProvidesMetadataWithoutRunningItsHandler() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let previous = MainSplitLoomLayout.overrides
        let compile = LoomCompilation.compile
        LoomCompilation.compile = { source, prelude, libraries, trust in
            (try Document(data: LoomCompiler.compile(source, prelude: prelude, libraries: libraries, trust: trust).encoded()), [:])
        }
        defer {
            MainSplitLoomLayout.overrides = previous
            LoomCompilation.compile = compile
            try? FileManager.default.removeItem(at: directory)
        }

        let override = """
        meta layout = "trailing"
        meta foldersWidth = 104.5
        on resolveMainSplit(metadata) {
            emit("mainSplitLayout", ["layout": "leading", "foldersWidth": 200])
        }
        Spacer().fillWidth().fillHeight()
        """
        try override.write(to: directory.appendingPathComponent("main.split.loom"), atomically: true, encoding: .utf8)
        MainSplitLoomLayout.overrides = { LoomScreenResolver(directory: directory, prelude: nil) }

        let layout = MainSplitLoomLayout.current
        XCTAssertEqual(layout.sidebarSide, .trailing)
        XCTAssertEqual(layout.foldersWidth, 105)
        XCTAssertEqual(layout.foldersCollapsedWidth, 105)
    }

    func testLayoutResolutionIsIndependentOfTheActionDebugger() {
        let diagnostics = LoomDiagnostics()
        let debugger = LoomActionDebugger()
        debugger.step()
        diagnostics.actionDebugger = debugger
        let document = Document(meta: LoomRecord(["foldersWidth": 104]))

        let layout = diagnostics.withRecording { MainSplitLoomLayout(document: document) }
        XCTAssertEqual(layout.foldersWidth, 104)
        XCTAssertNil(debugger.pausedAction)
    }

    func testAutomaticSidebarInsetsPreserveTheEdgeToEdgeLayout() {
        let auto = Document(meta: LoomRecord([
            "sidebarInsetTop": "auto", "sidebarInsetBottom": "auto",
            "sidebarInsetLeading": "auto", "sidebarInsetTrailing": "auto"
        ]))
        for layout in [MainSplitLoomLayout(document: nil), MainSplitLoomLayout(document: auto)] {
            for rtl in [false, true] {
                XCTAssertTrue(NSEdgeInsetsEqual(layout.sidebarInsets(single: false, folders: false, rtl: rtl), NSEdgeInsets()))
                XCTAssertTrue(NSEdgeInsetsEqual(layout.sidebarInsets(single: false, folders: true, rtl: rtl), NSEdgeInsets()))
                XCTAssertTrue(NSEdgeInsetsEqual(layout.sidebarInsets(single: true, folders: false, rtl: rtl), NSEdgeInsets()))
                XCTAssertTrue(NSEdgeInsetsEqual(layout.sidebarInsets(single: true, folders: true, rtl: rtl), NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)))
            }
        }
    }

    func testCustomSidebarInsetsRespectLayoutDirectionAndAcceptZero() {
        let custom = MainSplitLoomLayout(document: Document(meta: LoomRecord([
            "sidebarInsetTop": -4, "sidebarInsetLeading": 2, "sidebarInsetBottom": 0, "sidebarInsetTrailing": 6
        ])))
        XCTAssertTrue(NSEdgeInsetsEqual(custom.sidebarInsets(single: false, folders: false, rtl: false), NSEdgeInsets(top: 0, left: 2, bottom: 0, right: 6)))
        XCTAssertTrue(NSEdgeInsetsEqual(custom.sidebarInsets(single: false, folders: false, rtl: true), NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 2)))
        XCTAssertTrue(NSEdgeInsetsEqual(custom.sidebarInsets(single: true, folders: true, rtl: false), NSEdgeInsets(top: 8, left: 2, bottom: 0, right: 6)))
    }

    func testCollapsedSearchReclaimsTheWholeRowAndFocusRestoresIt() {
        let layout = SidebarSearchLayout(meta: LoomRecord([
            "searchMode": "pull", "searchInsetTop": 4, "searchInsetBottom": 6,
            "searchInsetLeading": 8, "searchInsetTrailing": 12, "searchHeight": 34,
            "searchWidth": 100, "searchMinWidth": 120, "searchCornerRadius": 9
        ]))
        XCTAssertEqual(layout.rowHeight(fraction: 0), 0)
        XCTAssertEqual(layout.rowHeight(fraction: 0.5), 22)
        XCTAssertEqual(layout.fraction(focused: true, pull: 0), 1)
        XCTAssertEqual(layout.fraction(focused: false, pull: 0.5), 0.5)
        XCTAssertEqual(layout.frame(width: 310, y: 50, leadingReserve: 0, trailingReserve: 0, fraction: 1), CGRect(x: 8, y: 54, width: 120, height: 34))
        XCTAssertEqual(layout.frame(width: 90, y: 50, leadingReserve: 20, trailingReserve: 25, fraction: 1).width, 45)
        XCTAssertEqual(layout.cornerRadius, 9)
        let hidden = SidebarSearchLayout(meta: LoomRecord(["searchMode": "hidden"]))
        XCTAssertEqual(hidden.fraction(focused: false, pull: 1), 0)
        XCTAssertEqual(hidden.fraction(focused: true, pull: 0), 1)
        let baseline = SidebarSearchLayout(meta: LoomRecord())
        XCTAssertEqual(baseline.fraction(focused: false, pull: 0), 1)
        XCTAssertEqual(baseline.rowHeight(fraction: 1), 40)
        XCTAssertEqual(baseline.frame(width: 300, y: 50, leadingReserve: 0, trailingReserve: 0, fraction: 1), CGRect(x: 10, y: 50, width: 280, height: 30))
    }

    func testTitleAlignmentUsesAvailableHeaderSpaceAndOffsets() {
        let frame = CGRect(x: 137, y: 13, width: 45, height: 20)
        let baseline = SidebarHeaderLayout(meta: LoomRecord())
        XCTAssertEqual(baseline.titleFrame(frame, leading: 80, trailing: 300), frame)
        for (alignment, x) in [("leading", 84), ("center", 171.5), ("trailing", 259)] {
            let layout = SidebarHeaderLayout(meta: LoomRecord(["titleAlignment": .string(alignment), "titleOffsetX": 4, "titleOffsetY": -2]))
            XCTAssertEqual(layout.titleFrame(frame, leading: 80, trailing: 300), CGRect(x: x, y: 11, width: 45, height: 20))
        }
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
