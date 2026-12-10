import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram
@testable import LoomUI

final class NewsHomeViewTests: XCTestCase {
    static let behaviour = [
        "the two feeds are two ScrollViews of one view: each keeps its own offset and insets while the other is shown",
        "a wheel over the header reaches the shown feed's scroll and a click on a header control wins over a row scrolled under it",
        "a horizontal swipe that starts in the middle of a post row pages to the other tab; one that starts at the row's edge reveals its swipe actions",
        "while the search panel is shown the wheel over the panel reaches its list",
    ]

    private final class Ledger {
        var rows: [Int: (Value) -> Void] = [:]
        var menus = 0
        var opens: [Value] = []
        var selected: [Int] = []
    }

    private var window: NSWindow?
    private var ignoredOcclusion = false

    override func setUp() {
        super.setUp()
        ignoredOcclusion = LoomView.framesIgnoreOcclusion
        LoomView.framesIgnoreOcclusion = true
    }

    override func tearDown() {
        window?.contentView = nil
        window?.close()
        window = nil
        LoomView.framesIgnoreOcclusion = ignoredOcclusion
        super.tearDown()
    }

    private func option(_ id: String) -> Value {
        .record(["id": .string(id), "title": .string(id), "icon": .string("icon.\(id)"), "color": .string("#3478f6ff"), "iconColor": .string("#ffffffff"), "textColor": .string("#808080ff"), "destructive": .bool(false), "fill": .bool(false)])
    }

    private func post(_ key: Int) -> Value {
        func list(_ values: [Double]) -> Value { .list(values.map(Value.double)) }
        var fields: [String: Value] = [:]
        fields["key"] = .int(key)
        fields["kind"] = .string("post")
        fields["mode"] = .string("compact")
        fields["height"] = .double(96)
        fields["width"] = .double(520)
        fields["avatar"] = .string("peer:42")
        fields["name"] = .string("Channel")
        fields["time"] = .string("11m")
        fields["text"] = .list([.record(["text": .string("Weekly news")])])
        fields["fontSize"] = .double(13)
        fields["header"] = .double(18)
        fields["active"] = .bool(false)
        fields["selected"] = .bool(false)
        fields["hides"] = .bool(false)
        fields["status"] = .string("")
        fields["statusIcon"] = .string("")
        fields["statusW"] = .double(16)
        fields["statusH"] = .double(16)
        fields["thumb"] = .string("")
        fields["thumbDuration"] = .string("")
        fields["thumbProtected"] = .bool(false)
        fields["thumbLabel"] = .string("")
        fields["thumbMatch"] = .string("news_thumb_\(key)")
        fields["leading"] = .list([option("displayMode")])
        fields["trailing"] = .list([option("interesting")])
        fields["fading"] = .bool(false)
        fields["fadeAt"] = .double(0)
        fields["appearAt"] = .double(0)
        fields["appearDelay"] = .double(0.08)
        fields["label"] = .string("Channel")
        fields["value"] = .string("Weekly news")
        fields["morph"] = .record(["duration": .double(0)])
        fields["fresh"] = .null
        fields["x"] = .null
        fields["motion"] = .record([
            "appear": .record(["times": list([0, 1]), "duration": .double(0.7), "opacity": list([0, 1]), "y": list([12, 0])]),
            "appearDelay": .double(0.08), "fade": .double(0.16),
            "fresh": .record([
                "lens": .record(["times": list([0, 1]), "duration": .double(0.6), "scale": list([1.3, 1])]),
                "lensOpacity": .record(["times": list([0, 1]), "duration": .double(0.4), "opacity": list([0, 1])]),
                "times": list([0, 0.1, 0.7, 1]), "duration": .double(5.6), "opacity": list([0, 1, 1, 0]),
            ]),
        ])
        return .record(LoomRecord(fields))
    }

    private func make(rows: Int = 30) throws -> (LoomView, Ledger) {
        let ledger = Ledger()
        let libraries = LoomTelegramLibraries.registry()
        NewsHomeDocument.registerDefaults(libraries)
        libraries.implementSource("newsList.rows") { [ledger] args, _, update in
            let tab = args[0].asInt ?? 0
            ledger.rows[tab] = update
            update(.list((0..<rows).map { self.post($0 + 1 + tab * 1000) }))
            return { ledger.rows[tab] = nil }
        }
        libraries.implementSource("newsList.chrome") { args, _, update in
            update(NewsHomeDocument.chrome(top: 136, bottom: 0))
            return {}
        }
        libraries.implementAction("ui.menu") { [ledger] _, _ in ledger.menus += 1 }
        libraries.implementAction("newsList.open") { [ledger] args, _ in ledger.opens.append(args[0]) }
        libraries.implementAction("newsHome.selectTab") { [ledger] args, _ in ledger.selected.append(args[0].asInt ?? -1) }
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: try NewsHomeDocument.document(libraries: libraries), context: context, initialState: ["width": .int(520), "height": .int(600)], frame: CGRect(x: 0, y: 0, width: 520, height: 600), trust: .app)
        view.hostedViewsFollowScroll = true
        view.nativesFollowAncestorScale = true
        window.contentView = view
        self.window = window
        view.updateNow()
        return (view, ledger)
    }

    private static let began: Int64 = 1, changed: Int64 = 2, ended: Int64 = 4
    private static var clock: UInt64 = 5_000_000_000_000

    private func wheel(dx: CGFloat, phase: Int64, ms: UInt64) -> NSEvent {
        let x = Int32(LoomNavigationView.isScrollInverted ? dx : -dx)
        let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: x, wheel3: 0)!
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
        cg.timestamp = NewsHomeViewTests.clock + ms * 1_000_000
        return NSEvent(cgEvent: cg)!
    }

    private func swipe(_ view: LoomView, at p: CGPoint, finish: Bool = true) {
        var steps: [(CGFloat, Int64, UInt64)] = [(0, Self.began, 0), (-120, Self.changed, 16), (-120, Self.changed, 32), (-120, Self.changed, 48)]
        if finish { steps.append((0, Self.ended, 600)) }
        for (dx, phase, ms) in steps { view.scrollWheel(with: wheel(dx: dx, phase: phase, ms: ms), at: p) }
        NewsHomeViewTests.clock += 10_000_000_000
    }

    func testBothFeedsAreScrollViewsOfOneViewWithTheirOwnInsets() throws {
        let (view, _) = try make()
        let forYou = try XCTUnwrap(view.scrollElement(id: "feed0"))
        let added = try XCTUnwrap(view.scrollElement(id: "feed1"))
        XCTAssertTrue(forYou !== added)
        XCTAssertTrue(view.firstScroll() === forYou)
        XCTAssertEqual(forYou.contentInsetTop, 136)
        XCTAssertEqual(added.contentInsetTop, 136)
        XCTAssertEqual(view.rect(of: try XCTUnwrap(view.element(id: "news_row_1", within: forYou))).minY, 136)
        view.scroll(id: "feed0", toOffset: 300, animated: false)
        view.scroll(id: "feed1", toOffset: 520, animated: false)
        view.runtime.set("page", .int(1))
        view.runtime.set("pos", .int(1))
        view.updateNow()
        XCTAssertEqual(forYou.scrollOffset.y, 300)
        XCTAssertEqual(added.scrollOffset.y, 520)
        view.runtime.set("page", .int(0))
        view.updateNow()
        XCTAssertEqual(forYou.scrollOffset.y, 300)
        XCTAssertEqual(added.scrollOffset.y, 520)
    }

    func testAWheelOverTheHeaderReachesTheShownFeedAndTheSearchPanelTakesItBelowTheSearchTop() throws {
        let (view, _) = try make()
        let forYou = try XCTUnwrap(view.scrollElement(id: "feed0"))
        XCTAssertTrue(view.layerScrollTarget(at: CGPoint(x: 260, y: 20), bouncing: true) === forYou)
        XCTAssertTrue(view.layerScrollTarget(at: CGPoint(x: 260, y: 300), bouncing: true) === forYou)
        XCTAssertTrue(view.runtime.handle("searchOpen", [.int(1)]))
        XCTAssertTrue(view.runtime.handle("searching", [.bool(true), .bool(false)]))
        XCTAssertTrue(view.runtime.handle("searchPanel", [.bool(true), .bool(false)]))
        view.updateNow()
        let posts = try XCTUnwrap(view.scrollElement(id: "posts"))
        view.runtime.set("searchRows", .list((0..<30).map { self.post(2 * 16_777_216 + $0 + 1) }))
        view.updateNow()
        XCTAssertTrue(view.layerScrollTarget(at: CGPoint(x: 260, y: 300), bouncing: true) === posts)
        XCTAssertTrue(view.layerScrollTarget(at: CGPoint(x: 260, y: 100), bouncing: true) === posts)
    }

    func testAClickOnAHeaderControlWinsOverARowScrolledUnderIt() throws {
        let (view, ledger) = try make()
        view.scroll(id: "feed0", toOffset: 150, animated: false)
        view.updateNow()
        let more = try XCTUnwrap(view.element(id: "more"))
        let rect = view.rect(of: more)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let row = try XCTUnwrap(view.element(id: "news_row_1", within: try XCTUnwrap(view.scrollElement(id: "feed0"))))
        XCTAssertTrue(view.rect(of: row).contains(center))
        let windowPoint = view.convert(center, to: nil)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: windowPoint, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: try XCTUnwrap(window).windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        view.mouseDown(with: event)
        let up = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: windowPoint, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: try XCTUnwrap(window).windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        view.mouseUp(with: up)
        XCTAssertEqual(ledger.menus, 1)
        XCTAssertEqual(ledger.opens, [])
    }

    private func click(_ view: LoomView, at point: CGPoint) throws {
        let windowPoint = view.convert(point, to: nil)
        let number = try XCTUnwrap(window).windowNumber
        let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: windowPoint, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: number, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        view.mouseDown(with: down)
        let up = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: windowPoint, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: number, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        view.mouseUp(with: up)
    }

    func testAClickInAHeaderGapDoesNotReachARowScrolledUnderIt() throws {
        let (view, ledger) = try make()
        view.scroll(id: "feed0", toOffset: 150, animated: false)
        view.updateNow()
        for point in [CGPoint(x: 60, y: 25), CGPoint(x: 5, y: 65), CGPoint(x: 260, y: 120)] {
            try click(view, at: point)
        }
        XCTAssertEqual(ledger.opens, [])
        XCTAssertEqual(ledger.menus, 0)
        try click(view, at: CGPoint(x: 260, y: 150))
        XCTAssertEqual(ledger.opens.count, 1)
    }

    func testTheShieldFollowsTheSearchPanelTop() throws {
        let (view, _) = try make()
        let shield = try XCTUnwrap(view.element(id: "headerShield"))
        XCTAssertEqual(shield.frame.height, 136)
        XCTAssertTrue(view.runtime.handle("searching", [.bool(true), .bool(false)]))
        view.updateNow()
        XCTAssertEqual(try XCTUnwrap(view.element(id: "headerShield")).frame.height, 90)
        XCTAssertTrue(try XCTUnwrap(view.element(id: "tabs")).style.disabled)
    }

    private final class DropLayer: LoomHostedLayer {
        let layer = CALayer()
        let playsMedia = true
        var size = CGSize.zero
        var playable = false
        var image = ""
        var updates = 0

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
            self.size = size
            image = element.style.image
            updates += 1
        }

        func setPlayable(_ playable: Bool) {
            self.playable = playable
        }
    }

    func testThePullDropHostsItsIconLayerAtItsSizeAndPlaysIt() throws {
        let libraries = LoomTelegramLibraries.registry()
        NewsHomeDocument.registerDefaults(libraries)
        var publishRefresh: ((Value) -> Void)?
        libraries.implementSource("newsList.refresh") { args, _, update in
            if args[0].asInt == 0 { publishRefresh = update }
            update(NewsHomeDocument.refresh(phase: "idle"))
            return {}
        }
        libraries.implementSource("newsList.chrome") { _, _, update in
            update(NewsHomeDocument.chrome(top: 136, bottom: 0))
            return {}
        }
        var drops: [DropLayer] = []
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: try NewsHomeDocument.document(libraries: libraries), context: context, initialState: ["width": .int(520), "height": .int(600)], frame: CGRect(x: 0, y: 0, width: 520, height: 600), media: { _, _ in nil }, layers: { element in
            guard element.style.image.hasPrefix("news-drop:") else { return nil }
            let drop = DropLayer()
            drops.append(drop)
            return drop
        }, trust: .app)
        view.nativesFollowAncestorScale = true
        window.contentView = view
        self.window = window
        view.updateNow()
        let publish = try XCTUnwrap(publishRefresh)
        publish(NewsHomeDocument.refresh(phase: "pull", gap: 10))
        view.updateNow()
        view.refreshInlinePlayback()
        let drop = try XCTUnwrap(drops.last)
        XCTAssertEqual(drop.image, "news-drop:rest")
        XCTAssertEqual(drop.size, CGSize(width: 28, height: 28))
        XCTAssertNotNil(drop.layer.superlayer)
        XCTAssertEqual(drop.layer.frame.size, CGSize(width: 28, height: 28))
        XCTAssertTrue(drop.playable)
        for gap in [11.0, 12, 13] {
            publish(NewsHomeDocument.refresh(phase: "pull", gap: gap))
            view.updateNow()
        }
        XCTAssertEqual(drops.count, 1)
        XCTAssertEqual(drop.updates, 1)
        publish(NewsHomeDocument.refresh(phase: "loading"))
        view.updateNow()
        view.refreshInlinePlayback()
        let pop = try XCTUnwrap(drops.last)
        XCTAssertEqual(drops.count, 2)
        XCTAssertEqual(pop.image, "news-drop:pop")
        XCTAssertEqual(pop.size, CGSize(width: 28, height: 28))
        XCTAssertNotNil(pop.layer.superlayer)
        XCTAssertTrue(pop.playable)
    }

    func testASwipeFromTheMiddleOfARowPagesAndOneFromItsEdgeReveals() throws {
        let (view, ledger) = try make()
        let row = CGPoint(x: 260, y: 136 + 40)
        swipe(view, at: row)
        XCTAssertEqual(view.runtime.value(of: "page")?.asInt, 1)
        XCTAssertEqual(ledger.selected, [1])
        XCTAssertFalse(view.isRevealActive)

        let (edge, _) = try make()
        swipe(edge, at: CGPoint(x: 500, y: 136 + 40), finish: false)
        XCTAssertTrue(edge.isRevealActive)
        XCTAssertEqual(edge.runtime.value(of: "page")?.asInt, 0)
    }
}
