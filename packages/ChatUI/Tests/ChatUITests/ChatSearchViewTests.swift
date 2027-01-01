import InputDataUI
import LoomTelegram
import LoomUI
import PlatformServices
import XCTest
@testable import ChatHeaderPanels

final class ChatSearchViewTests: XCTestCase {
    func testCancelCommandClearsTheQuery() {
        let search = ChatSearchView(frame: CGRect(x: 0, y: 0, width: 200, height: 30))
        search.setString("query")
        XCTAssertEqual(search.query, "query")
        XCTAssertTrue(search.presentationView.dispatch("fieldKey", [.string("escape")]))
        XCTAssertEqual(search.query, "")
    }

    func testSubmitCommandStaysWithTheField() {
        let libraries = LoomTelegramLibraries.registry(), hooks = (InputDataUIHooks.mainWindow, InputDataUIHooks.loomEnvironment)
        libraries.implementAction("ui.pass") { _, call in (call.origin as? any LoomPageView)?.passEvent() }
        var context = LoomUIContext(theme: .light, localize: { $0 }); context.libraries = libraries
        InputDataUIHooks.install(mainWindow: hooks.0, loomEnvironment: { [context] _ in LoomUIEnvironment { context } })
        defer { InputDataUIHooks.install(mainWindow: hooks.0, loomEnvironment: hooks.1) }
        let search = ChatSearchView(frame: CGRect(x: 0, y: 0, width: 200, height: 30))
        XCTAssertTrue(search.presentationView.handleTaking("fieldKey", [.string("delete")]))
        search.setString("query")
        for key in ["return", "delete", "left"] { XCTAssertFalse(search.presentationView.handleTaking("fieldKey", [.string(key)]), key) }
        XCTAssertEqual(search.query, "query")
    }

    func testTheCrossNeedsAPressAndAReleaseOnIt() {
        let search = ChatSearchView(frame: CGRect(x: 0, y: 0, width: 200, height: 30)), window = TestWindow.hosting(search.presentationView)
        defer { window.close() }
        XCTAssertEqual(window.wrongPressesOnSearchCross(in: search.presentationView), [])
        XCTAssertTrue(window.firstResponder === search.input)
    }

    func testSearchIsNotRetainedByItsField() {
        weak var released: ChatSearchView?
        autoreleasepool {
            let search = ChatSearchView(frame: CGRect(x: 0, y: 0, width: 200, height: 30))
            search.setString("query")
            released = search
        }
        XCTAssertNil(released)
    }
}
