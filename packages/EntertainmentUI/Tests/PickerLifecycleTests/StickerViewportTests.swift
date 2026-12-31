import LoomCore
import PickerLifecycle
import XCTest

final class StickerViewportTests: XCTestCase {
    private func viewport() throws -> StickerViewport { StickerViewport(run: try PickerDocument.runner("stickers.viewport")) }

    func testATappedTabScrollsToItsHeaderOrAnchorsIt() throws {
        let viewport = try viewport()
        XCTAssertEqual(viewport.tabPlacement(measured: 0), .measured(offset: 0, animated: true))
        XCTAssertEqual(viewport.tabPlacement(measured: -8.25), .measured(offset: -8.25, animated: true))
        XCTAssertEqual(viewport.tabPlacement(measured: nil), .anchor(offset: 0))
    }

    func testOnlyTheUsersOwnScrollReportsChoosing() throws {
        let viewport = try viewport()
        XCTAssertTrue(viewport.reportsChoosing(visible: true))
        XCTAssertFalse(viewport.reportsChoosing(visible: false))
        var settle: [() -> Void] = []
        for _ in 1...2 { viewport.contentChanges { settle.append($0) } }
        XCTAssertFalse(viewport.reportsChoosing(visible: true))
        settle[0]()
        XCTAssertFalse(viewport.reportsChoosing(visible: true))
        settle[1]()
        XCTAssertTrue(viewport.reportsChoosing(visible: true))
        XCTAssertFalse(viewport.reportsChoosing(visible: false))
    }

    func testNewRowsCountAsAppliedUntilTheMainQueueTurns() throws {
        let viewport = try viewport(), turned = expectation(description: "turned")
        viewport.contentChanges()
        XCTAssertFalse(viewport.reportsChoosing(visible: true))
        DispatchQueue.main.async { turned.fulfill() }
        wait(for: [turned], timeout: 5)
        XCTAssertTrue(viewport.reportsChoosing(visible: true))
    }

    func testEachPickerReportsItsScreen() throws {
        let viewport = try viewport()
        XCTAssertEqual(["common", "stories", "intro", "selectAvatar"].map { viewport.analyticsScreen(mode: $0) }, ["chat.input.stickers", "chat.input.stickers", "app.sticker_picker", nil])
    }

    func testWithoutItsDocumentTheTabNeitherScrollsNorReports() {
        let viewport = StickerViewport(run: { _, _ in LoomRecord() })
        XCTAssertNil(viewport.tabPlacement(measured: 4))
        XCTAssertFalse(viewport.reportsChoosing(visible: true))
        XCTAssertNil(viewport.analyticsScreen(mode: "common"))
    }
}
