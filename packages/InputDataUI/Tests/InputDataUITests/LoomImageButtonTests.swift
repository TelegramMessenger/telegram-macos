import XCTest
import LoomCompiler
import LoomTelegram
@testable import LoomCore
import LoomUI
import TelegramTheme
import UITestSupport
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
        XCTAssert(TelegramLoomImages.named(check: nil, icons: theme.icons)["icon.stickersAddedFeatured"]?() === theme.icons[.stickersAddedFeatured])
        XCTAssert(TelegramLoomImages.named(check: nil, icons: theme.icons)["icon.chatListMuted"]?() === theme.icons[.dialogMuteImage])
        XCTAssert(TelegramLoomImages.named(check: nil, icons: theme.icons)["icon.statisticsShares"]?() === theme.icons[.channel_stats_shares])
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
        let cancel = try XCTUnwrap(band.view.element(id: "cancel"))
        func field() throws -> CGRect { band.view.rect(of: try XCTUnwrap(band.view.element(id: "field"))) }
        XCTAssertEqual(try field().minX, 10); XCTAssertEqual(try field().minY, 10); XCTAssertEqual(try field().height, 30)
        XCTAssertEqual(try field().maxX + 10, band.view.rect(of: cancel).minX)
        XCTAssertGreaterThan(band.view.rect(of: cancel).width, 0); XCTAssertEqual(band.view.rect(of: cancel).maxX, 290)
        try click(band.view, id: "cancel"); XCTAssertEqual(cancelled, 1)
        band.view.setFrameSize(NSSize(width: 420, height: 40)); band.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(try field().minY, 5); XCTAssertEqual(try field().maxX + 10, band.view.rect(of: cancel).minX)
    }
    func testTheCrossOfTheBandNeedsAPressAndAReleaseOnIt() throws {
        let band = try XCTUnwrap(LoomSearchBand(environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }))
        let window = TestWindow.make(CGSize(width: 360, height: band.height), titled: true); defer { window.close() }
        band.view.frame = CGRect(x: 0, y: 0, width: 360, height: band.height); window.contentView?.addSubview(band.view); band.view.handle("present", [.bool(true), .bool(false), .bool(false)]); band.focus()
        XCTAssertEqual(window.wrongPressesOnSearchCross(in: band.view), []); XCTAssertTrue(window.firstResponder === band.input)
    }
    func testTheMagnifierAndTheCrossOfTheBandTakeTheInkOfAProfile() throws {
        let band = try XCTUnwrap(LoomSearchBand(environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }))
        band.view.frame = CGRect(x: 0, y: 0, width: 360, height: band.height); band.view.set("open", true)
        for ink in [PlatformColor(rgb: 0x3366cc), nil] {
            band.applyTheme(LoomSearchBandStyle(background: nil, text: nil, ink: ink))
            let marks = ["search-icon", "search-clear-icon"].map { band.view.element(id: $0) }
            XCTAssertEqual(try marks.map { try XCTUnwrap($0).style.tint }, Array(repeating: ink == nil ? nil : ColorRef(try XCTUnwrap(band.view.value(of: "ink"))), count: 2))
        }
    }
    func testBandHostsTheEditorAndForwardsChangesAndClearing() throws {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.pass") { _, call in (call.origin as? LoomView)?.passEvent() }
        let environment = LoomUIEnvironment { var context = LoomUIContext(theme: .light, localize: { $0 }); context.libraries = libraries; return context }
        let band = try XCTUnwrap(LoomSearchBand(environment: environment))
        let window = UITestBootstrap.window(360, band.height); defer { window.close() }
        band.view.frame = NSRect(x: 0, y: 0, width: 360, height: band.height); window.contentView?.addSubview(band.view); band.applyTheme(); band.view.handle("present", [.bool(true), .bool(false), .bool(false)])
        var queries: [String] = []; band.onQuery = { queries.append($0) }
        band.focus()
        XCTAssertTrue(window.firstResponder === band.input); XCTAssertTrue(window.hasFocus(in: band.view))
        let field = try XCTUnwrap(band.view.element(id: "field"))
        func change(to text: String) throws {
            #if os(macOS)
            let frame = band.view.rect(of: field), cross = band.view.convert(CGPoint(x: frame.maxX - 18, y: frame.midY), to: nil)
            if text.isEmpty { band.view.mouseDown(with: UITestBootstrap.event(.mouseDown, in: window, at: cross).native()!); band.view.mouseUp(with: UITestBootstrap.event(.mouseUp, in: window, at: cross).native()!) }
            else { UITestBootstrap.press(.P, text, in: window) }
            #else
            let editor = try XCTUnwrap(band.view.element(id: "editor")); band.view.set("query", .string(text)); band.view.runtime.perform(action: try XCTUnwrap(editor.style.onChange), on: editor, arguments: [.string(text)])
            #endif
            band.view.updateNow(); XCTAssertEqual(queries.last, text); XCTAssertTrue(window.firstResponder === band.input)
        }
        try change(to: "p"); try change(to: "")
        band.view.handle("present", [.bool(false), .bool(false), .bool(false)]); band.view.updateNow(); XCTAssertEqual(band.view.value(of: "query"), .string(""))
    }
}
