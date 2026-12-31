import Foundation
import XCTest
@testable import InputDataUI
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
        let source = "meta background = \"clear\"\nimport app\nstate update = [\"status\": \"unavailable\"] from app.update()\nVStack { Text(update.status) }.fillWidth().fillHeight()", libraries = LoomLibraries([LoomTelegramLibraries.app])
        libraries.implementSource("app.update") { _, _, update in update(.record(["status": .string("critical")])); return {} }
        let screen = try LoomScreenController(.screen(id: "test.loaded", bundled: source), environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) })
        screen.libraries = libraries
        screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 400, height: 300))
        XCTAssertEqual(screen.platformView?.backgroundToken, "clear")
        XCTAssertEqual(screen.application?.value(of: "update"), .record(["status": .string("critical")]))
    }

    #if os(macOS)
    func testAClickMovesTheCaretBetweenFieldsAndFormattedFieldsStayOnTheLoomView() throws {
        UITestBootstrap.install()
        LoomCompilation.useInProcessCompiler()
        func open(_ style: String, id: String = "test.fields") throws -> LoomScreenController {
            let fields = ["first", "second"].map { "TextField(\"\", text: $\($0))\(style).id(\"\($0)\").frame(width: 300, height: 40)" }.joined(separator: "\n")
            let screen = try LoomScreenController(.screen(id: id, bundled: "state first = \"\"\nstate second = \"\"\nVStack(spacing: 0) {\n\(fields)\nSpacer()\n}.fillWidth().fillHeight()"), environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) })
            screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 300, height: 200))
            return screen
        }
        XCTAssertNotNil(try open(".rich([\"entities\": []])").loomView)
        XCTAssertNotNil(try open("", id: "stories.search_results").loomView)
        let window = UITestBootstrap.window(300, 200, key: true), screen = try open(""), page = try XCTUnwrap(screen.platformView)
        defer { window.close() }
        if #available(macOS 14, *) { XCTAssertNil(screen.loomView) }
        window.contentView?.addSubview(screen.view); page.updateNow()
        func type(_ text: String, afterClickAt x: CGFloat, _ y: CGFloat) throws -> [String] {
            let point = page.convert(CGPoint(x: x, y: y), to: nil), hit = try XCTUnwrap(window.contentView?.hitTest(point))
            hit.mouseDown(with: try XCTUnwrap(UITestBootstrap.event(.mouseDown, in: window, at: point) as? NSEvent))
            hit.mouseUp(with: try XCTUnwrap(UITestBootstrap.event(.mouseUp, in: window, at: point) as? NSEvent))
            page.updateNow()
            (window.firstResponder as? NSTextInputClient)?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
            page.updateNow()
            return ["first", "second"].map { screen.application?.value(of: $0)?.asString ?? "" }
        }
        XCTAssertEqual(try type("WWWWWWWWWW", afterClickAt: 280, 20), ["WWWWWWWWWW", ""])
        XCTAssertEqual(try type("two", afterClickAt: 280, 60), ["WWWWWWWWWW", "two"]); XCTAssertEqual(page.focusedFieldId, "second")
        let typed = try type("x", afterClickAt: 60, 20)
        XCTAssertTrue(typed[0].contains("x") && !typed[0].hasPrefix("x") && !typed[0].hasSuffix("x"), typed[0]); XCTAssertEqual(typed[1], "two")
        for id in ["second", "first"] {
            XCTAssertTrue(page.focusField(id: id, selectAll: false))
            screen.pressFocus(in: window)
            XCTAssertTrue(window.makeFirstResponder(nil) && window.makeFirstResponder(screen.firstResponder()))
            XCTAssertEqual(page.focusedFieldId, id)
        }
    }
    #endif

    func testTheAssistantGetsTheTextUnderThePointer() throws {
        UITestBootstrap.install()
        LoomCompilation.useInProcessCompiler()
        for id in ["test.hovered", "chat.dice.stake"] {
            let window = UITestBootstrap.window(300, 200, key: true), source = "VStack(spacing: 0) { Text(\"Plain words\").id(\"plain\").frame(height: 60)\nButton(\"Press me\") {}.id(\"press\").frame(height: 60)\nSpacer() }.fillWidth().fillHeight()"
            let screen = try LoomScreenController(.screen(id: id, bundled: source), environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) })
            defer { window.close() }
            screen.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 300, height: 200))
            window.contentView?.addSubview(screen.view)
            let page = try XCTUnwrap(screen.platformView); page.updateNow()
            for (part, text) in ["plain": "Plain words", "press": "Press me"] {
                let frame = try XCTUnwrap(page.pageRect(id: part))
                XCTAssertEqual(screen.assistantContextTarget(atWindowPoint: page.convert(CGPoint(x: frame.midX, y: frame.midY), to: nil))?.metadata["focusedText"], text, id)
            }
        }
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
