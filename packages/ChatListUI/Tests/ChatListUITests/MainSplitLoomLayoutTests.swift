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
        XCTAssertFalse(layout.listTrails)
        XCTAssertFalse(layout.foldersTrail)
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
        XCTAssertFalse(layout.listTrails)
        XCTAssertFalse(layout.foldersTrail)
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
        XCTAssertTrue(layout.listTrails)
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

        XCTAssertFalse(MainSplitLoomLayout.current.foldersTrail)
        let changed = expectation(description: "folder layout updates")
        let observation = MainSplitLoomLayout.observe { layout in
            XCTAssertFalse(layout.listTrails)
            XCTAssertTrue(layout.foldersTrail)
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
        XCTAssertTrue(MainSplitLoomLayout.current.foldersTrail)
    }
    #endif
}
