import XCTest
import AppKit
import LoomCompiler
import LoomCore
import LoomUI
import TGUIKit
@testable import InputDataUI

final class LoomSectionSelectionTests: XCTestCase {
    private final class AppearanceTrackingController: ViewController {
        private(set) var appearances: [Bool] = []

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            appearances.append(true)
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            appearances.append(false)
        }
    }

    func testStaticSectionsSelectOnlyTheirControllers() {
        XCTAssertTrue(LoomScreenController.isSelectableSection(0, providedIds: nil, staticCount: 3))
        XCTAssertTrue(LoomScreenController.isSelectableSection(2, providedIds: nil, staticCount: 3))
        XCTAssertFalse(LoomScreenController.isSelectableSection(3, providedIds: nil, staticCount: 3))
        XCTAssertFalse(LoomScreenController.isSelectableSection(-1, providedIds: nil, staticCount: 3))
        XCTAssertFalse(LoomScreenController.isSelectableSection(0, providedIds: nil, staticCount: 0))
    }

    func testProviderSectionsSelectByTheirIdsWithoutStaticControllers() {
        let ids = ["0", "1", "6", "8"]
        XCTAssertTrue(LoomScreenController.isSelectableSection(0, providedIds: ids, staticCount: 0))
        XCTAssertTrue(LoomScreenController.isSelectableSection(3, providedIds: ids, staticCount: 0))
        XCTAssertFalse(LoomScreenController.isSelectableSection(4, providedIds: ids, staticCount: 0))
        XCTAssertFalse(LoomScreenController.isSelectableSection(-1, providedIds: ids, staticCount: 0))
    }

    func testSectionsLoadedAfterAppearanceAndClearedWhenTheLastTabDisappears() throws {
        let screen = try makeScreen("""
        meta sections = "tabs"
        state tabs = ["titles": [], "ids": [], "selected": 0]
        VStack {}
        """)
        let child = AppearanceTrackingController()
        child.readyOnce()
        screen.sectionControllerProvider = { $0 == "media" ? child : nil }
        screen.loadViewIfNeeded(NSRect(x: 0, y: 0, width: 400, height: 400))
        screen.viewWillAppear(false)
        screen.viewDidAppear(false)
        let empty: Value = .record(["titles": .list([]), "ids": .list([]), "selected": .int(0)])
        let media: Value = .record(["titles": .list([.string("Media")]), "ids": .list([.string("media")]), "selected": .int(0)])
        screen.set("tabs", media)
        screen.loomView?.updateNow()
        XCTAssertEqual(child.appearances, [true])
        XCTAssertEqual(screen.selectedSectionIndex, 0)

        screen.set("tabs", empty)
        screen.loomView?.updateNow()
        XCTAssertEqual(child.appearances, [true, false])
        XCTAssertNil(screen.selectedSectionIndex)

        screen.set("tabs", media)
        screen.loomView?.updateNow()
        XCTAssertEqual(child.appearances, [true, false, true])
        screen.viewWillDisappear(false)
        screen.viewDidDisappear(false)
        XCTAssertEqual(child.appearances, [true, false, true, false])
    }

    func testClosingSearchReportsAnEmptyQueryEvenBeforeTyping() throws {
        let screen = try makeScreen("""
        meta search = "searching"
        state searching = true
        state closed = 0
        on search(query) { if !searching { closed = closed + 1 } }
        VStack {}
        """)
        screen.loadViewIfNeeded(NSRect(x: 0, y: 0, width: 400, height: 400))
        let cancel = try XCTUnwrap(screen.searchBand?.onCancel)
        cancel()
        screen.loomView?.updateNow()
        XCTAssertEqual(screen.currentState["searching"], .bool(false))
        XCTAssertEqual(screen.currentState["closed"], .int(1))
    }

    func testPreparingASectionDoesNotAppearOrSelectBeforeItIsReady() throws {
        let screen = try makeScreen("""
        meta sections = "tabs"
        meta sectionsBottom = "bottom"
        state bottom = 70
        state tabs = ["titles": ["Media", "Files"], "ids": ["media", "files"], "selected": 0]
        state picked = -1
        on section(index) { picked = index }
        VStack {}
        """)
        let media = AppearanceTrackingController()
        let files = AppearanceTrackingController()
        media.readyOnce()
        screen.sectionControllerProvider = { $0 == "media" ? media : files }
        screen.loadViewIfNeeded(NSRect(x: 0, y: 0, width: 400, height: 400))
        screen.prepareSection(id: "files")
        XCTAssertEqual(files.view.frame.size, NSSize(width: 400, height: 330))
        XCTAssertNotNil(files.view.superview)
        XCTAssertTrue(files.view.isHidden)
        XCTAssertTrue(files.appearances.isEmpty)

        screen.selectSection(id: "files")
        screen.loomView?.updateNow()
        XCTAssertEqual(screen.selectedSectionId, "media")
        XCTAssertEqual(screen.currentState["picked"], .int(-1))

        guard case var .record(tabs)? = screen.currentState["tabs"] else { return XCTFail("Expected tabs") }
        tabs["selected"] = .int(1)
        screen.set("tabs", .record(tabs))
        screen.loomView?.updateNow()
        XCTAssertEqual(screen.selectedSectionId, "media")
        screen.selectSection(id: "media")
        files.readyOnce()
        screen.loomView?.updateNow()
        XCTAssertEqual(screen.selectedSectionId, "media")
        XCTAssertEqual(screen.currentState["picked"], .int(0))
        XCTAssertTrue(files.view.isHidden)
        screen.viewWillDisappear(false)
        screen.viewDidDisappear(false)
        XCTAssertNil(files.view.superview)
    }

    func testReusableSectionAppearanceFollowsSelection() throws {
        let screen = try makeScreen("""
        meta sections = "tabs"
        meta reuseAdjacentSections = true
        state tabs = ["titles": ["Media", "Files"], "ids": ["media", "files"], "selected": 0]
        VStack {}
        """)
        let media = AppearanceTrackingController()
        let files = AppearanceTrackingController()
        media.readyOnce()
        files.readyOnce()
        screen.sectionControllerProvider = { $0 == "media" ? media : files }
        screen.loadViewIfNeeded(NSRect(x: 0, y: 0, width: 400, height: 400))
        screen.viewWillAppear(false)
        screen.viewDidAppear(false)

        let container = try XCTUnwrap(screen.sections?.container)
        container.select(1, false)
        XCTAssertEqual(media.appearances, [true, false])
        XCTAssertEqual(files.appearances, [true])
        XCTAssertTrue(media.view.isHidden)
        XCTAssertTrue(media.view.superview === files.view.superview)

        screen.selectSection(id: "media")
        XCTAssertEqual(media.appearances, [true, false, true])
        XCTAssertEqual(files.appearances, [true, false])
        XCTAssertFalse(media.view.isHidden)
        XCTAssertTrue(files.view.isHidden)
        XCTAssertNil(media.view.layer?.animation(forKey: "position"))
        screen.viewWillDisappear(false)
        screen.viewDidDisappear(false)
        XCTAssertEqual(media.appearances, [true, false, true, false])
        XCTAssertEqual(files.appearances, [true, false])
    }

    func testControllerSwipeHonorsTheHostGateAndWaitsForTheNewPage() throws {
        let screen = try makeScreen("""
        meta sections = "tabs"
        state tabs = ["titles": ["Media", "Files"], "ids": ["media", "files"], "selected": 0]
        state picked = -1
        on section(index) { picked = index }
        VStack {}
        """)
        let media = ViewController()
        let files = ViewController()
        media.readyOnce()
        screen.sectionControllerProvider = { $0 == "media" ? media : files }
        var allowsPaging = false
        screen.sectionPagingEnabled = { allowsPaging }
        let frame = NSRect(x: 0, y: 0, width: 400, height: 400)
        let window = Window(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        screen.loadViewIfNeeded(frame)
        window.contentView = screen.view
        screen.viewWillAppear(false)
        screen.viewDidAppear(false)
        defer {
            screen.viewWillDisappear(false)
            screen.viewDidDisappear(false)
            window.contentView = nil
            window.close()
        }

        func wheel(_ x: Int32, _ phase: Int64, _ time: UInt64) throws {
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: x, wheel3: 0))
            let screenTop = NSScreen.screens.first?.frame.maxY ?? 0
            event.location = CGPoint(x: 200, y: screenTop - 200)
            event.timestamp = time * 1_000_000
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            window.sendEvent(try XCTUnwrap(NSEvent(cgEvent: event)))
        }

        func swipe(at time: UInt64) throws {
            let x: Int32 = System.isScrollInverted ? -100 : 100
            try wheel(0, 1, time)
            try wheel(x, 2, time + 16)
            try wheel(x, 2, time + 32)
            try wheel(0, 4, time + 64)
            screen.loomView?.updateNow()
        }

        try swipe(at: 1_000)
        XCTAssertEqual(screen.selectedSectionIndex, 0)
        XCTAssertEqual(screen.currentState["picked"], .int(-1))
        XCTAssertFalse(files.isLoaded())
        allowsPaging = true
        try swipe(at: 2_000)
        XCTAssertTrue(files.isLoaded())
        XCTAssertEqual(screen.selectedSectionIndex, 0)

        files.readyOnce()
        screen.loomView?.updateNow()
        XCTAssertEqual(screen.selectedSectionIndex, 1)
        XCTAssertEqual(screen.currentState["picked"], .int(1))
    }

    private func makeScreen(_ source: String) throws -> LoomScreenController {
        UITestBootstrap.install()
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let document = try LoomCompiler.compile(source)
        return try LoomScreenController(.binary(document.encoded()), environment: environment)
    }
}
