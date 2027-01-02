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
    func testAnIconKeepsItsSizeWhenTheScreenChangesItsScaleBeforeTheThemeFollows() throws {
        defer { System.updateScaleFactor(2) }
        for scale in [1, 2] as [CGFloat] {
            System.updateScaleFactor(scale)
            var style = LoomTheme.light
            (style.images, style.imageScale) = (TelegramLoomImages.resolver(theme, host: .init()), scale)
            System.updateScaleFactor(3 - scale)
            let view = LoomPlatformView.openPage(document: try LoomCompiler.compile("GlassButton(image: \"theme:Icon_Empty_ShowTips:text\").id(\"button\")", prelude: LoomPrelude.telegram), context: .init(theme: style, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 40, height: 40))
            view.updateNow()
            XCTAssertEqual(try XCTUnwrap(view.element(withId: "button")).children.map(view.rect), [CGRect(x: 8, y: 8, width: 24, height: 24)])
        }
        System.updateScaleFactor(2)
        let images = TelegramLoomImages.resolver(theme, host: .init())
        XCTAssert(images("icon.stickersAddedFeatured") === theme.icons[.stickersAddedFeatured])
        XCTAssert(images("icon.chatListMuted") === theme.icons[.dialogMuteImage])
        XCTAssert(images("icon.statisticsShares") === theme.icons[.channel_stats_shares])
    }
    func testAPictureHandedOverByNameKeepsItsOwnSize() throws {
        let image = themeImage(.iconStarCurrency).precomposed(scale: 2), images = LoomChainedImageSource(prefix: "picture:") { $0 == "picture:star" ? image : nil }
        XCTAssertEqual(images.imageSize("picture:star", scale: 2), image.pointSize(scale: 2))
        XCTAssertNil(images.imageSize("picture:other", scale: 2))
        XCTAssertFalse(images.handles("star"))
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
        screen.performNavigationBarAction("0"); XCTAssertEqual(screen.slotValue("taps"), .int(0))
        screen.set("action", .record(["image": .string("close"), "label": .string("Close"), "hidden": .bool(false)]))
        screen.syncChrome(animated: false)
        XCTAssertEqual(action()?["image"]?.asString, "close"); XCTAssertEqual(action()?["hidden"], .bool(false)); XCTAssertEqual(action()?["label"]?.asString, "Local Close")
        screen.performNavigationBarAction("0"); XCTAssertEqual(screen.slotValue("taps"), .int(1))
        alternate = true; environment.refresh(); screen.updateChromeTheme()
        XCTAssertEqual(action()?["image"]?.asString, "close"); XCTAssertEqual(action()?["label"]?.asString, "New Close")
    }
    func testSearchBandCancelButtonTriggersOnCancel() throws {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let band = try XCTUnwrap(LoomEmbeddedScreen(searchBandIn: environment))
        let window = TestWindow.make(CGSize(width: 420, height: band.searchBandHeight)); defer { window.close() }
        band.platformView.frame = NSRect(x: 0, y: 0, width: 300, height: band.searchBandHeight); window.contentView?.addSubview(band.platformView)
        band.applySearchBandStyle(); band.handle("present", [.bool(true), .bool(false), .bool(false)]); band.platformView.updateNow()
        var cancelled = 0; band.onEvent = { event, _ in if event == "cancel" { cancelled += 1 } }
        func field() throws -> CGRect { try XCTUnwrap(band.platformView.pageRect(id: "field")) }
        func cancel() throws -> CGRect { try XCTUnwrap(band.platformView.pageRect(id: "cancel")) }
        XCTAssertEqual(try field().minX, 10); XCTAssertEqual(try field().minY, 10); XCTAssertEqual(try field().height, 30)
        XCTAssertEqual(try field().maxX + 10, try cancel().minX)
        XCTAssertGreaterThan(try cancel().width, 0); XCTAssertEqual(try cancel().maxX, 290)
        let point = band.platformView.convert(CGPoint(x: try cancel().midX, y: try cancel().midY), to: nil)
        #if os(macOS)
        band.platformView.mouseDown(with: UITestBootstrap.event(.mouseDown, in: window, at: point).native()!); XCTAssertEqual(cancelled, 0)
        band.platformView.mouseUp(with: UITestBootstrap.event(.mouseUp, in: window, at: point).native()!); XCTAssertEqual(cancelled, 1)
        #else
        window.mouse(.mouseDown, at: point); XCTAssertEqual(cancelled, 0); window.mouse(.mouseUp, at: point); XCTAssertEqual(cancelled, 1)
        #endif
        band.platformView.setFrameSize(NSSize(width: 420, height: 40)); band.platformView.layoutSubtreeIfNeeded(); band.platformView.updateNow()
        XCTAssertEqual(try field().minY, 5); XCTAssertEqual(try field().maxX + 10, try cancel().minX)
    }
    func testTheCrossOfTheBandNeedsAPressAndAReleaseOnIt() throws {
        let band = try XCTUnwrap(LoomEmbeddedScreen(searchBandIn: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }))
        let window = TestWindow.make(CGSize(width: 360, height: band.searchBandHeight), titled: true); defer { window.close() }
        band.platformView.frame = CGRect(x: 0, y: 0, width: 360, height: band.searchBandHeight); window.contentView?.addSubview(band.platformView); band.handle("present", [.bool(true), .bool(false), .bool(false)]); band.focusSearchInput()
        XCTAssertEqual(window.wrongPressesOnSearchCross(in: band.platformView), []); XCTAssertTrue(window.firstResponder === band.searchInput)
    }
    func testTheMagnifierAndTheCrossOfTheBandTakeTheInkOfAProfile() throws {
        let band = try XCTUnwrap(LoomEmbeddedScreen(searchBandIn: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }))
        for ink in [PlatformColor(rgb: 0x3366cc), nil] {
            band.applySearchBandStyle(LoomSearchBandStyle(background: nil, text: nil, ink: ink))
            let shown = try XCTUnwrap(band.slotValue("ink")), view = LoomPlatformView.openPage(document: band.document, context: .init(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 360, height: band.searchBandHeight))
            view.set("ink", shown); view.set("open", true); view.updateNow()
            let marks = ["search-icon", "search-clear-icon"].map { view.element(withId: $0) }
            XCTAssertEqual(try marks.map { try XCTUnwrap($0).style.tint }, Array(repeating: ink == nil ? nil : ColorRef(shown), count: 2))
        }
    }
    func testBandHostsTheEditorAndForwardsChangesAndClearing() throws {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.pass") { _, call in (call.origin as? any LoomPageView)?.passEvent() }
        let environment = LoomUIEnvironment { var context = LoomUIContext(theme: .light, localize: { $0 }); context.libraries = libraries; return context }
        let band = try XCTUnwrap(LoomEmbeddedScreen(searchBandIn: environment))
        let window = UITestBootstrap.window(360, band.searchBandHeight); defer { window.close() }
        band.platformView.frame = NSRect(x: 0, y: 0, width: 360, height: band.searchBandHeight); window.contentView?.addSubview(band.platformView); band.applySearchBandStyle(); band.handle("present", [.bool(true), .bool(false), .bool(false)])
        var queries: [String] = []; band.onEvent = { event, values in if event == "query" { queries.append(values.first?.asString ?? "") } }
        band.focusSearchInput()
        XCTAssertTrue(window.firstResponder === band.searchInput); XCTAssertTrue(window.hasFocus(in: band.platformView))
        func change(to text: String) throws {
            #if os(macOS)
            let frame = try XCTUnwrap(band.platformView.pageRect(id: "field")), cross = band.platformView.convert(CGPoint(x: frame.maxX - 18, y: frame.midY), to: nil)
            if text.isEmpty { band.platformView.mouseDown(with: UITestBootstrap.event(.mouseDown, in: window, at: cross).native()!); band.platformView.mouseUp(with: UITestBootstrap.event(.mouseUp, in: window, at: cross).native()!) }
            else { UITestBootstrap.press(.P, text, in: window) }
            #else
            let view = try XCTUnwrap(band.platformView as? any LoomPageView), editor = try XCTUnwrap(view.element(withId: "editor")); view.set("query", .string(text)); view.runtime.perform(action: try XCTUnwrap(editor.style.onChange), on: editor, arguments: [.string(text)])
            #endif
            band.platformView.updateNow(); XCTAssertEqual(queries.last, text); XCTAssertTrue(window.firstResponder === band.searchInput)
        }
        try change(to: "p"); try change(to: "")
        band.handle("present", [.bool(false), .bool(false), .bool(false)]); band.platformView.updateNow(); XCTAssertEqual(band.slotValue("query"), .string(""))
    }
}
