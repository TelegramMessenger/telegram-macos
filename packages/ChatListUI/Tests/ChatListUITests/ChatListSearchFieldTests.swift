import XCTest
import FoundationUtils; import Colors
import LoomCore
@testable import LoomUI
@testable import ChatListUI
import InputDataUI
import TelegramTheme

final class ChatListSearchFieldTests: ChatListTestCase {
    private lazy var field = ChatListSearchField(frame: CGRect(x: 10, y: 0, width: 280, height: 30))

    func testTheHeaderSlotIsTheLoomDrawnFieldAroundTheNativeEditor() {
        field.searchView.updateNow()
        XCTAssertNotNil(field.searchView.element(id: "search"))
        XCTAssertEqual(field.searchView.frame, CGRect(x: 10, y: 0, width: 280, height: 30))
        field.searchView.frame = CGRect(x: 10, y: 0, width: 300, height: 30)
        XCTAssertEqual(field.searchView.frame, CGRect(x: 10, y: 0, width: 300, height: 30))
    }

    func testEmbeddingTheFieldPreservesTheQuery() {
        field.setString("hello")
        for placement in [2.0, 1] {
            field.place(placement, hint: "Search")
            XCTAssertEqual(field.query, "hello")
        }
    }

    func testTheFieldReportsQueryAndFocusThroughLoom() {
        field.setString("hello")
        XCTAssertEqual(field.query, "hello")
        XCTAssertFalse(field.isEmpty)
        field.change(state: .Focus, false)
        XCTAssertEqual(field.state, .Focus)
        field.cancelSearch()
        XCTAssertEqual(field.query, "")
        field.cancel(false)
        XCTAssertEqual(field.state, .None)
    }

    #if canImport(AppKit)
    func testTheMagnifierKeepsItsPointSizeAtEveryBackingScale() throws {
        for scale in [1, 2] as [CGFloat] {
            var look = LoomTheme.light
            look.images = TelegramLoomImages.resolver(theme, host: .init())
            defer { System.updateScaleFactor(2) }
            System.updateScaleFactor(scale)
            look.imageScale = scale
            field.attach(LoomUIEnvironment { LoomUIContext(theme: look, localize: { $0 }) })
            field.setString("a")
            field.searchView.updateNow()
            XCTAssertEqual(field.searchView.element(id: "search-icon")?.frame.size, themeImage(.iconSearchField).size)
            let clear = try XCTUnwrap(field.searchView.element(id: "search-clear")), size = themeImage(.iconSearchClear).size
            XCTAssertEqual(clear.frame.size, CGSize(width: size.width + 8, height: size.height + 8))
        }
    }
    #endif

    func testTheCrossNeedsAPressAndAReleaseOnIt() {
        let window = TestWindow.hosting(field.searchView)
        defer { window.close() }
        XCTAssertEqual(window.wrongPressesOnSearchCross(in: field.searchView), [])
        XCTAssertTrue(window.firstResponder === field.input)
    }

    func testTheBoxPlacementReachesTheChromeDocument() throws {
        for placement in [3.0, 1] {
            field.place(placement, hint: "Search \(placement)")
            XCTAssertEqual(field.searchView.runtime.value(of: "placement"), .double(placement))
            XCTAssertEqual(field.searchView.runtime.value(of: "words"), .string("Search \(placement)"))
        }
    }

    func testAChangedDocumentReachesTheFieldWithoutAChangeOfTheChatList() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), compile = LoomCompilation.compile
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { LoomCompilation.compile = compile; try? FileManager.default.removeItem(at: directory) }
        var changed = try XCTUnwrap(field.searchView.runtime.document)
        changed.title = "changed"
        LoomCompilation.compile = { [changed] _, _, _, _ in (changed, [:]) }
        field.attach(LoomUIEnvironment(overrides: directory, overrideTrust: .app) { LoomUIContext(theme: .light, localize: { $0 }) })
        XCTAssertNotEqual(field.searchView.runtime.document.title, "changed")
        try Data("changed".utf8).write(to: directory.appendingPathComponent("chatlist.search-field.loom"))
        LoomOverrideWatcher.shared(directory).notify(["chatlist.search-field"])
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate { [field] _, _ in field.searchView.runtime.document.title == "changed" }, object: nil)
        wait(for: [shown], timeout: 5)
    }
}
