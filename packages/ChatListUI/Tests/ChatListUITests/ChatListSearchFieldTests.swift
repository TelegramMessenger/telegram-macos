import XCTest
import FoundationUtils; import Colors
import ColorPalette
import LoomCore
import TelegramTheme
@testable import LoomUI
@testable import ChatListUI
import InputDataUI

final class ChatListSearchFieldTests: ChatListTestCase {
    private lazy var field = ChatListSearchField(frame: CGRect(x: 10, y: 0, width: 280, height: 30))

    func testTheHeaderSlotIsTheLoomDrawnFieldAroundTheNativeEditor() {
        XCTAssertTrue(field.searchView is LoomView)
        #if canImport(AppKit)
        XCTAssertNil(field.loom.host)
        #endif
        XCTAssertEqual(field.searchView.frame, CGRect(x: 10, y: 0, width: 280, height: 30))
        field.searchView.frame = CGRect(x: 10, y: 0, width: 300, height: 30)
        XCTAssertEqual(field.searchView.frame, CGRect(x: 10, y: 0, width: 300, height: 30))
    }

    func testEmbeddingTheFieldPreservesTheQueryAndRestoresTheStyle() throws {
        let view = field.loom
        let background = view.style.background
        field.setString("hello")
        field.embeddedInPill = true
        XCTAssertTrue(view.isLeftOriented)
        XCTAssertEqual(view.style.background.alpha, 0)
        field.embeddedInPill = false
        XCTAssertFalse(view.isLeftOriented)
        XCTAssertEqual(view.style.background, background)
        XCTAssertEqual(field.query, "hello")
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

    func testTheBoxPlacementReachesTheChromeDocument() throws {
        let chrome = try XCTUnwrap(field.searchView as? LoomView)
        for placement in [3.0, 1] {
            field.place(placement)
            field.hint = "Search \(placement)"
            XCTAssertEqual([chrome.runtime.value(of: "placement"), .string(field.loom.style.placeholder)], [.double(placement), .string("Search \(placement)")])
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
