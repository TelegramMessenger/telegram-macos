import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

// Legacy behaviour (S-469, EntertainmentView tab strip of EntertainmentViewController):
// - the panel shell is liquid glass under a background veil, the within-window menu material, a tinted glass, or nothing in the chat sidebar (showsGlassBackground)
// - the tabs are Emoji, Stickers, GIFs (Stickers and GIFs when picking an avatar), centred in the 56 pt area at the bottom of the panel, 40 pt tall, an overlapping Segments group labelled VoiceOver.Entertainment.Tabs
// - over the sections sits a fade from the panel background at 0 to 0.6 (stops 0, 0.7, 1), hidden in the chat sidebar (showsTabsEdge)
// - picking another tab slides the sections to it; picking the selected tab scrolls that section to its top
// - swiping the sections moves the selection (the state follows section.selectionUpdateHandler) and the pill follows the swipe position

final class EntertainmentTabsFlowTests: XCTestCase {
    func testStripMatchesTheLegacyGeometry() throws {
        let flow = try Flow()
        LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: CGSize(width: 350, height: 400))
        let tabs = try flow.element("tabs")
        XCTAssertEqual(tabs.kind, .segments)
        XCTAssertTrue(tabs.style.overlapping)
        XCTAssertEqual(tabs.frameInRoot.minY, 352)
        XCTAssertEqual(tabs.frameInRoot.height, 40)
        XCTAssertEqual(tabs.frameInRoot.midX, 175)
        let edge = try flow.element("edge")
        XCTAssertEqual(edge.frame.height, 56)
        XCTAssertEqual(edge.frame.width, 350)
        let sections = try flow.element("sections")
        XCTAssertEqual(sections.frame.height, 400)
        XCTAssertEqual(sections.frame.width, 350)
        XCTAssertTrue(sections.isPager)
        XCTAssertEqual(sections.pageCount, 3)
        XCTAssertEqual(try flow.element("page.emoji").style.image, "entertainment.page:emoji")
        XCTAssertEqual(try flow.element("page.stickers").style.image, "entertainment.page:stickers")
        XCTAssertEqual(try flow.element("page.gifs").style.image, "entertainment.page:gifs")
    }

    func testSectionsElementSurvivesShellChanges() throws {
        let flow = try Flow()
        let before = try flow.element("sections")
        flow.shell("off")
        let afterOff = try flow.element("sections")
        XCTAssertTrue(before === afterOff)
        flow.shell("menu")
        let afterMenu = try flow.element("sections")
        XCTAssertTrue(before === afterMenu)
        flow.shell("glass")
        let afterGlass = try flow.element("sections")
        XCTAssertTrue(before === afterGlass)
    }

    func testShellFollowsTheMaterial() throws {
        let flow = try Flow()
        XCTAssertNotNil(flow.find("glass"))
        XCTAssertNotNil(flow.find("veil"))
        XCTAssertNil(flow.find("menu"))
        XCTAssertNil(flow.find("rim"))
        XCTAssertEqual(try flow.element("sectionsClip").style.corners, Self.clip(18))
        flow.shell("menu")
        XCTAssertNil(flow.find("glass"))
        XCTAssertNil(flow.find("veil"))
        guard case let .record(backdrop) = try flow.element("menu").style.backdrop else { return XCTFail("the menu shell has no backdrop") }
        XCTAssertEqual(backdrop["material"], .string("menu"))
        XCTAssertEqual(try flow.element("sectionsClip").style.corners, Self.clip(0))
        XCTAssertNotNil(flow.find("sections"))
        XCTAssertNotNil(flow.find("rim"))
        flow.shell("plain")
        XCTAssertNotNil(flow.find("plain"))
        XCTAssertNil(flow.find("menu"))
        XCTAssertNil(flow.find("rim"))
        flow.shell("off")
        XCTAssertNil(flow.find("plain"))
        XCTAssertNil(flow.find("glass"))
        XCTAssertNotNil(flow.find("sections"))
        XCTAssertNotNil(flow.find("tabs"))
        XCTAssertEqual(try flow.element("sectionsClip").style.corners, Self.clip(0))
        XCTAssertTrue(flow.calls.isEmpty)
    }

    func testTitlesFollowTheMode() throws {
        let flow = try Flow()
        XCTAssertEqual(try flow.steps(), .list([Self.step("emoji", "Entertainment.Emoji.New"), Self.step("stickers", "Entertainment.Stickers.New"), Self.step("gifs", "Entertainment.GIF.New")]))
        XCTAssertEqual(try flow.element("tabs").style.value, 0)
        flow.update(tabs: ["stickers", "gifs"])
        XCTAssertEqual(try flow.steps(), .list([Self.step("stickers", "Entertainment.Stickers.New"), Self.step("gifs", "Entertainment.GIF.New")]))
        XCTAssertEqual(try flow.element("tabs").style.value, 0)
        XCTAssertEqual(try flow.element("sections").pageCount, 2)
        XCTAssertTrue(flow.calls.isEmpty)
    }

    func testPickingAnotherTabShowsItAndTheSelectedTabScrollsUp() throws {
        let flow = try Flow()
        try flow.pick(1)
        XCTAssertEqual(flow.calls, ["show stickers"])
        flow.handle("pick", [.int(1)])
        XCTAssertEqual(flow.calls, ["show stickers", "selected 1"])
        try flow.pick(1)
        try flow.pick(2)
        try flow.pick(5)
        XCTAssertEqual(flow.calls, ["show stickers", "selected 1", "scrollUp stickers", "show gifs"])
    }

    func testHostPickMovesThePagerAndThePill() throws {
        let flow = try Flow()
        flow.handle("pick", [.int(2)])
        XCTAssertEqual(flow.runtime.value(of: "page"), .int(2))
        XCTAssertEqual(flow.runtime.value(of: "swipe"), .int(2))
        XCTAssertEqual(try flow.element("tabs").style.value, 2)
        XCTAssertEqual(try flow.element("tabs").style.position, 2)
        XCTAssertEqual(flow.calls, ["selected 2"])
    }

    func testSwipingThePagesMovesThePillAndTheSelection() throws {
        let flow = try Flow()
        let pager = try flow.element("sections")
        flow.runtime.perform(action: try XCTUnwrap(pager.style.onPage), on: pager, arguments: [.double(0.4), .bool(false)])
        _ = flow.runtime.flush()
        XCTAssertEqual(try flow.element("tabs").style.position, 0.4)
        XCTAssertEqual(try flow.element("tabs").style.value, 0)
        XCTAssertEqual(flow.calls, ["paging 0.4 false"])
        flow.runtime.perform(action: try XCTUnwrap(pager.style.onChange), on: pager, arguments: [.int(1)])
        flow.runtime.perform(action: try XCTUnwrap(pager.style.onPage), on: pager, arguments: [.double(1), .bool(true)])
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.calls, ["paging 0.4 false", "selected 1", "paging 1.0 true"])
        XCTAssertEqual(try flow.element("tabs").style.value, 1)
        XCTAssertEqual(try flow.element("tabs").style.position, 1)
    }

    func testThePremiumPreviewStopsPaging() throws {
        let flow = try Flow()
        XCTAssertFalse(try flow.element("sections").style.disabled)
        flow.premium(effect: false)
        XCTAssertTrue(try flow.element("sections").style.disabled)
        flow.hidePremium()
        XCTAssertFalse(try flow.element("sections").style.disabled)
    }

    func testTheTabStripBlocksPagingUnderItAndThePremiumMaterialSwallowsScroll() throws {
        let flow = try Flow()
        XCTAssertTrue(try flow.element("tabs").style.blocksPaging)
        XCTAssertFalse(try flow.element("strip").style.blocksPaging)
        XCTAssertFalse(try flow.element("edge").style.blocksPaging)
        XCTAssertFalse(try flow.element("sections").style.blocksPaging)
        XCTAssertFalse(try flow.element("sections").style.swallowsScroll)
        XCTAssertFalse(try flow.element("tabs").style.swallowsScroll)
        flow.premium(effect: false)
        XCTAssertTrue(try flow.element("premium").style.swallowsScroll)
        XCTAssertFalse(try flow.element("premiumMaterial").style.swallowsScroll)
        XCTAssertFalse(try flow.element("premium").style.blocksPaging)
        XCTAssertTrue(flow.runtime.hasBlocksPaging)
        XCTAssertTrue(flow.runtime.hasSwallowsScroll)
    }

    func testTabsAreATabGroupWithTheLocalizedLabel() throws {
        let flow = try Flow()
        let tabs = try flow.element("tabs")
        XCTAssertEqual(tabs.parent?.style.accessibilityRole, "tabGroup")
        XCTAssertEqual(tabs.parent?.style.accessibilityLabel, "VoiceOver.Entertainment.Tabs")
    }

    func testDarkPresentationStylesTheGlass() throws {
        let flow = try Flow()
        XCTAssertEqual(try flow.element("tabs").style.backdrop, .record(["material": .string("glass"), "appearance": .string("")]))
        flow.update(tabs: ["emoji", "stickers", "gifs"], appearance: "dark")
        XCTAssertEqual(try flow.element("tabs").style.backdrop, .record(["material": .string("glass"), "appearance": .string("dark")]))
    }

    func testEdgeHidesInTheSidebar() throws {
        let flow = try Flow()
        XCTAssertNotNil(flow.find("edge"))
        flow.update(tabs: ["emoji", "stickers", "gifs"], edge: false)
        XCTAssertNil(flow.find("edge"))
        XCTAssertNotNil(flow.find("tabs"))
    }

    func testPremiumPreviewCoversThePanelAndOffersUnlockAndClose() throws {
        let flow = try Flow()
        XCTAssertNil(flow.find("premium"))
        flow.premium(effect: true)
        XCTAssertNotNil(flow.find("premium"))
        XCTAssertTrue(try flow.element("premium").style.aboveNatives)
        XCTAssertEqual(try flow.element("premiumSticker").style.image, "premiumSticker:1")
        XCTAssertEqual(try flow.element("premiumEffect").style.image, "premiumEffect:1")
        try flow.tap("unlockPremium")
        try flow.tap("dismissPremium")
        XCTAssertEqual(flow.calls, ["premiumBoarding", "closePremium"])
        flow.premium(effect: false)
        XCTAssertNil(flow.find("premiumEffect"))
        flow.hidePremium()
        XCTAssertNil(flow.find("premium"))
    }

    func testSourceDisposesWithTheStrip() throws {
        var cancellations = 0
        var flow: Flow? = try Flow(onCancel: { cancellations += 1 })
        XCTAssertNotNil(flow?.runtime)
        flow = nil
        XCTAssertEqual(cancellations, 1)
    }

    private static func clip(_ radius: Int) -> Value {
        .record(["all": .int(radius), "curve": .string("continuous")])
    }

    private static func step(_ id: String, _ title: String) -> Value {
        .record(["id": .string(id), "title": .string(title)])
    }

    private final class Flow {
        let runtime: LoomRuntime
        private let stub: Stub

        var calls: [String] { stub.calls }

        init(onCancel: @escaping () -> Void = {}) throws {
            let stub = Stub()
            self.stub = stub
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("entertainmentPanel.state") { _, _, update in
                stub.update = update
                update(Self.state(tabs: ["emoji", "stickers", "gifs"], edge: true))
                return onCancel
            }
            libraries.implementSource("entertainmentPanel.shell") { _, _, update in
                stub.shell = update
                update(.string("glass"))
                return {}
            }
            libraries.implementSource("entertainmentPanel.premium") { _, _, update in
                stub.premium = update
                return {}
            }
            libraries.implementAction("entertainmentPanel.closePremium") { _, _ in stub.calls.append("closePremium") }
            libraries.implementAction("entertainmentPanel.premiumBoarding") { _, _ in stub.calls.append("premiumBoarding") }
            libraries.implementAction("entertainmentPanel.show") { args, _ in stub.calls.append("show \(args[0].text)") }
            libraries.implementAction("entertainmentPanel.scrollUp") { args, _ in stub.calls.append("scrollUp \(args[0].text)") }
            libraries.implementAction("entertainmentPanel.selected") { args, _ in stub.calls.append("selected \(args[0].asInt ?? -1)") }
            libraries.implementAction("entertainmentPanel.paging") { args, _ in stub.calls.append("paging \(args[0].asDouble ?? -1) \(args[1].isTruthy)") }
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let url = root.appendingPathComponent("EntertainmentUI/Sources/EntertainmentUI/Loom/entertainment.panel.loom")
            let document = try LoomCompiler.compile(String(contentsOf: url, encoding: .utf8), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        static func state(tabs: [String], edge: Bool, appearance: String = "") -> Value {
            .record(["tabs": .list(tabs.map { .string($0) }), "edge": .bool(edge), "backing": .string("#ffffff"), "appearance": .string(appearance), "dark": .bool(appearance == "dark")])
        }

        func update(tabs: [String], edge: Bool = true, appearance: String = "") {
            stub.update?(Self.state(tabs: tabs, edge: edge, appearance: appearance))
            _ = runtime.flush()
        }

        func shell(_ material: String) {
            stub.shell?(.string(material))
            _ = runtime.flush()
        }

        func premium(effect: Bool) {
            var fields: [String: Value] = [:]
            fields["sticker"] = .string("premiumSticker:1")
            fields["effect"] = .string("premiumEffect:1")
            fields["stickerWidth"] = .double(150)
            fields["stickerHeight"] = .double(150)
            fields["effectWidth"] = .double(effect ? 225 : 0)
            fields["effectHeight"] = .double(effect ? 225 : 0)
            fields["dark"] = .bool(false)
            stub.premium?(.record(fields))
            _ = runtime.flush()
        }

        func hidePremium() {
            stub.premium?(.null)
            _ = runtime.flush()
        }

        func tap(_ id: String) throws {
            let target = try element(id)
            runtime.perform(action: try XCTUnwrap(target.style.onTap), on: target)
            _ = runtime.flush()
        }

        func handle(_ name: String, _ arguments: [Value] = []) {
            _ = runtime.handle(name, arguments)
            _ = runtime.flush()
        }

        func steps() throws -> Value {
            try element("tabs").style.steps
        }

        func find(_ id: String) -> Element? {
            var found: Element?
            runtime.root.forEachDescendant { element in
                if found == nil, element.style.id == id { found = element }
            }
            return found
        }

        func element(_ id: String) throws -> Element {
            try XCTUnwrap(find(id))
        }

        func pick(_ index: Int) throws {
            let tabs = try element("tabs")
            if Int(tabs.style.value) != index {
                runtime.perform(action: try XCTUnwrap(tabs.style.onChange), on: tabs, arguments: [.int(index)])
            }
            runtime.perform(action: try XCTUnwrap(tabs.style.onTap), on: tabs, arguments: [.int(index)])
            _ = runtime.flush()
        }

        private final class Stub {
            var update: ((Value) -> Void)?
            var shell: ((Value) -> Void)?
            var premium: ((Value) -> Void)?
            var calls: [String] = []
        }
    }
}
