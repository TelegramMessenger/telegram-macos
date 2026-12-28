import XCTest
import LoomCompiler
import LoomTelegram
@testable import LoomCore
import LoomUI
import TelegramTheme
@testable import InputDataUI

final class LoomImageButtonTests: XCTestCase {
    override func setUp() {
        UITestBootstrap.install()
    }
    private func click(_ loom: LoomView, id: String) throws {
        loom.updateNow()
        let el = try XCTUnwrap(loom.element(id: id))
        if try !XCTUnwrap(loom.visualStyle(ofElement: id)).disabled, let action = el.style.onTap { loom.runtime.perform(action: action, on: el) }
    }
    func testTapDisabledLongPressTooltipAndAccessibility() throws {
        let document = try LoomScreenSource.bundled(id: "ui.imagebutton", bundle: .module).bundledDocument()
        let loom = LoomView(document: document, initialState: ["image": .string("icon.modalClose"), "scalesOnClick": .bool(true), "tooltip": .string("Close panel"), "label": .string("Close"), "longPress": .bool(true)], frame: NSRect(x: 0, y: 0, width: 32, height: 32))
        var taps = 0, longPresses = 0
        loom.onEmit = { event, _ in if event == "tap" { taps += 1 }; if event == "longPress" { longPresses += 1 } }
        loom.updateNow()
        let el = try XCTUnwrap(loom.element(id: "button"))
        XCTAssertEqual(el.style.accessibilityLabel, "Close"); XCTAssertEqual(el.style.tooltip, "Close panel"); XCTAssertEqual(el.style.pressScale, 1.03)
        try click(loom, id: "button"); XCTAssertEqual(taps, 1)
        loom.runtime.perform(action: try XCTUnwrap(el.style.onLongPress), on: el); XCTAssertEqual(longPresses, 1)
        loom.runtime.set("enabled", .bool(false)); try click(loom, id: "button"); XCTAssertEqual(taps, 1)
        loom.runtime.set("enabled", .bool(true)); try click(loom, id: "button"); XCTAssertEqual(taps, 2)
    }
    func testAnIconKeepsItsSizeWhenTheScreenChangesItsScaleBeforeTheThemeFollows() throws {
        defer { System.updateScaleFactor(2) }
        for scale in [1, 2] as [CGFloat] {
            System.updateScaleFactor(scale)
            var style = LoomTheme.light
            (style.images, style.imageScale) = (TelegramLoomImages.resolver(theme, host: .init()), scale)
            System.updateScaleFactor(3 - scale)
            let view = LoomView(document: try LoomCompiler.compile("GlassButton(image: \"theme:Icon_Empty_ShowTips:text\").id(\"button\")", prelude: LoomPrelude.telegram), theme: style, frame: CGRect(x: 0, y: 0, width: 40, height: 40))
            view.updateNow()
            XCTAssertEqual(try XCTUnwrap(view.element(id: "button")).children.map(view.rect), [CGRect(x: 8, y: 8, width: 24, height: 24)])
        }
    }
    func testRightButtonKeepsItsAnchorAndWidthAcrossChromeUpdates() throws {
        let source = "meta rightButton = \"action\"\nstate action = [\"image\": \"search\", \"label\": \"Search\", \"hidden\": true]\nstate taps = 0\non rightButton() { taps = taps + 1 }\nScreen { Text(\"Page\") }"
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let search = UITestBootstrap.pixels(20, 20), close = UITestBootstrap.pixels(16, 20); var alternate = false
        let environment = LoomUIEnvironment {
            var theme = LoomTheme.light; theme.images = { name in name == "search" || alternate ? search : close }
            return LoomUIContext(theme: theme, localize: { alternate ? "New " + $0 : "Local " + $0 })
        }
        let screen = try LoomScreenController(.binary(document.encoded()), environment: environment); _ = screen.view
        func action() -> LoomRecord? { guard case let .record(fields)? = screen.navigationBarActions?.first else { return nil }; return fields }
        XCTAssertEqual(screen.navigationBarActions?.count, 1); XCTAssertEqual(action()?["image"]?.asString, "search")
        XCTAssertEqual(action()?["hidden"], .bool(true)); XCTAssertEqual(action()?["label"]?.asString, "Local Search")
        screen.performNavigationBarAction("0"); XCTAssertEqual(screen.loomView?.runtime.value(of: "taps"), .int(0))
        screen.set("action", .record(["image": .string("close"), "label": .string("Close"), "hidden": .bool(false)]))
        screen.syncChrome(animated: false)
        XCTAssertEqual(action()?["image"]?.asString, "close"); XCTAssertEqual(action()?["hidden"], .bool(false)); XCTAssertEqual(action()?["label"]?.asString, "Local Close")
        screen.performNavigationBarAction("0"); XCTAssertEqual(screen.loomView?.runtime.value(of: "taps"), .int(1))
        alternate = true; environment.refresh(); screen.updateChromeTheme()
        XCTAssertEqual(action()?["image"]?.asString, "close"); XCTAssertEqual(action()?["label"]?.asString, "New Close")
    }
    func testSearchBandCancelButtonTriggersOnCancel() throws {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let band = try XCTUnwrap(LoomSearchBand(environment: environment))
        band.view.frame = NSRect(x: 0, y: 0, width: 300, height: band.height); band.applyTheme(); band.view.handle("present", [.bool(true), .bool(false), .bool(false)])
        var cancelled = 0; band.onCancel = { cancelled += 1 }
        let cancel = try XCTUnwrap(band.view.element(id: "cancel")), editor = try XCTUnwrap(band.view.subviews.compactMap { $0 as? LoomView }.first)
        XCTAssertEqual(editor.frame.minX, 10); XCTAssertEqual(editor.frame.minY, 10); XCTAssertEqual(editor.frame.height, 30)
        XCTAssertEqual(editor.frame.maxX + 10, band.view.rect(of: cancel).minX)
        XCTAssertGreaterThan(band.view.rect(of: cancel).width, 0); XCTAssertEqual(band.view.rect(of: cancel).maxX, 290)
        try click(band.view, id: "cancel"); XCTAssertEqual(cancelled, 1)
        band.view.setFrameSize(NSSize(width: 420, height: 40)); band.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(editor.frame.minY, 5); XCTAssertEqual(editor.frame.maxX + 10, band.view.rect(of: cancel).minX)
    }
    func testBandHostsTheEditorAndForwardsChangesAndClearing() throws {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let band = try XCTUnwrap(LoomSearchBand(environment: environment))
        let window = UITestBootstrap.window(360, band.height); defer { window.close() }
        band.view.frame = NSRect(x: 0, y: 0, width: 360, height: band.height); window.contentView?.addSubview(band.view); band.applyTheme()
        var queries: [String] = []; band.onQuery = { queries.append($0) }
        band.focus(); let search = band.field
        XCTAssertTrue(window.firstResponder === search.textInput); XCTAssertTrue(window.hasFocus(in: band.view))
        let editor = try XCTUnwrap(band.view.subviews.compactMap { $0 as? LoomView }.first)
        search.setString("profile"); editor.updateNow(); XCTAssertEqual(queries.last, "profile")
        let target = editor.rect(of: try XCTUnwrap(editor.element(id: "search-clear")))
        XCTAssertGreaterThan(target.width, 0)
        let point: [Value] = [.double(target.midX), .double(target.midY)]
        XCTAssertTrue(editor.handle("searchPointerDown", point)); XCTAssertTrue(editor.handle("searchPointerUp", point))
        XCTAssertEqual(queries.last, ""); XCTAssertTrue(window.firstResponder === search.textInput)
        search.change(state: .none, animated: false); XCTAssertFalse(window.firstResponder === search.textInput)
    }
}
