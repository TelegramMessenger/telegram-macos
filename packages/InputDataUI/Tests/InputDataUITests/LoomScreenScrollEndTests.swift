import Foundation
import XCTest
@testable import InputDataUI
import LoomCore
import LoomTelegram
import LoomTools
@_spi(LoomDiagnostics) import LoomUI

final class LoomScreenScrollEndTests: XCTestCase {
    private func asked(initialPages: String = "[1]", rowsPerPage: Int, height: CGFloat) throws -> Value? {
        UITestBootstrap.install()
        LoomCompilation.useInProcessCompiler()
        let source = """
        state pages = \(initialPages)
        on scrollEnd() { if count(pages) < 8 { pages = pages + [count(pages) + 1] } }
        ScrollPage { VStack(spacing: 0) { for page in pages key page { Spacer().frame(width: 300, height: \(rowsPerPage * 46)) } } }
        """
        let screen = try LoomScreenController(.screen(id: "test.pages", bundled: source), environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) })
        screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 400, height: height))
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        return screen.application?.value(of: "pages")
    }

    func testAListThatDoesNotFillTheWindowAsksUntilItDoes() throws {
        XCTAssertEqual(try asked(rowsPerPage: 16, height: 2200), .list([.int(1), .int(2), .int(3)]))
    }

    func testAListLongerThanTheWindowWaitsForTheScroll() throws {
        XCTAssertEqual(try asked(rowsPerPage: 32, height: 900), .list([.int(1)]))
    }

    func testAnEmptyListDoesNotAskForMorePages() throws {
        XCTAssertEqual(try asked(initialPages: "[]", rowsPerPage: 16, height: 2200), .list([]))
    }

    func testALoadedPageTakesItsBackgroundAndStartsItsSources() throws {
        UITestBootstrap.install()
        LoomCompilation.useInProcessCompiler()
        let source = "meta background = \"clear\"\nimport app\nstate update = [\"status\": \"unavailable\"] from app.update()\nScreen { Text(update.status) }", libraries = LoomLibraries([LoomTelegramLibraries.app])
        libraries.implementSource("app.update") { _, _, update in update(.record(["status": .string("critical")])); return {} }
        let screen = try LoomScreenController(.screen(id: "test.loaded", bundled: source), environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) })
        screen.libraries = libraries
        screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 400, height: 300))
        XCTAssertEqual(screen.platformView?.backgroundToken, "clear")
        XCTAssertEqual(screen.application?.value(of: "update"), .record(["status": .string("critical")]))
    }

    func testKeysAndPastesReachAPageThatIsNoLoomView() throws {
        let window = UITestBootstrap.window(300, 200, key: true), source = "state last = \"\"\nstate query = \"\"\non key(name) { last = name }\non fieldKey(name, id) { last = id + name }\non paste(id, text) { last = id + text }\nTextField(\"Search\", text: $query).id(\"search\").frame(width: 200, height: 40)"
        let screen = try LoomScreenController(.screen(id: "test.keys", bundled: source), environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) })
        defer { screen.removeKeyHandlers(); window.close() }
        window.contentView?.addSubview(screen.view); screen.installKeyHandlers()
        let page = try XCTUnwrap(screen.platformView)
        UITestBootstrap.press(.LeftArrow, "", in: window); XCTAssertEqual(screen.application?.value(of: "last"), .string("left"))
        XCTAssertTrue(page.focusField(id: "search", selectAll: false))
        UITestBootstrap.press(.DownArrow, "", in: window); XCTAssertEqual(screen.application?.value(of: "last"), .string("searchdown"))
        XCTAssertTrue(page.paste("words")); XCTAssertEqual(screen.application?.value(of: "last"), .string("searchwords"))
        if #available(macOS 14, *) { XCTAssertNil(screen.loomView) }
    }
}
