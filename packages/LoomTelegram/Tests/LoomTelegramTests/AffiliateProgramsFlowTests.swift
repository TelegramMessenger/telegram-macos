import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class AffiliateProgramsFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the connected programs section: a click opens the connected program preview (openConnected); its menu copies the link (copyToClipboard), opens the app (openApp) or leaves the program (leave, after choosing it)",
        "the available programs list with the sort menu (toggleSort: date, revenue, profitability); pagination follows the selected sort",
        "a click on an available program opens its preview (open), morphing from the clicked row",
        "demo mode hides the connected section and only opens bot profiles",
    ]

    private final class Fixture {
        var publish: ((Value) -> Void)?
        var menu: (items: [LoomMenuItem], pick: (Value) -> Void)?
        var confirm: (() -> Void)?
        var calls: [(String, [Value])] = []
        var stopped = false

        func runtime(demo: Bool = false) throws -> LoomRuntime {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("AffiliateUI/Sources/AffiliateUI/Loom/affiliate.programs.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("affiliate.programs") { [weak self] _, _, update in
                self?.publish = update
                return { [weak self] in self?.stopped = true }
            }
            for name in ["affiliate.loadMore", "affiliate.openApp", "affiliate.openProgram", "affiliate.openLink", "affiliate.copyLink", "affiliate.leave", "ui.toast"] {
                libraries.implementAction(name) { [weak self] args, call in
                    self?.calls.append((name, args))
                    if name == "affiliate.copyLink" { call.send(args[1].text, []) }
                }
            }
            libraries.implementAction("ui.menu") { [weak self] args, call in
                self?.menu = (LoomMenuItem.parse(args[1]), { call.send(args[0].text, [$0]) })
            }
            libraries.implementAction("ui.confirm") { [weak self] args, call in
                self?.calls.append(("ui.confirm", args))
                self?.confirm = { call.send(args[0].text, []) }
            }
            let format = LoomLibraries.standard
            libraries.implement("format.percent") { format.callPure("format.percent", $0) }
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            XCTAssertEqual(document.meta["analytics"], .string("affiliate.programs"))
            let runtime = LoomRuntime(document: document, initialState: ["onlyDemo": .bool(demo)], lazy: false, libraries: libraries, trust: .app)
            runtime.activateSources()
            return runtime
        }

        func pick(_ index: Int) throws {
            let menu = try XCTUnwrap(menu)
            menu.pick(try XCTUnwrap(menu.items.dropFirst(index).first).reply)
            drainCallbacks()
        }

        func drainCallbacks() {
            let delivered = XCTestExpectation(description: "Loom event delivered")
            DispatchQueue.main.async { delivered.fulfill() }
            XCTAssertEqual(XCTWaiter.wait(for: [delivered], timeout: 1), .completed)
        }
    }

    private let connectedID = "connected:example"

    private func program(_ id: String, title: String, fee: Int, months: Int?, linkURL: String? = nil, peer: String? = nil) -> Value {
        .record(["id": .string(id), "peerId": .string(peer ?? id), "title": .string(title), "avatar": .string("peer:\(peer ?? id)"),
                 "commission": .int(fee), "bonus": .int(0), "months": .int(months ?? Int(Int32.max)),
                 "linkURL": linkURL.map(Value.string) ?? .null])
    }

    private func snapshot(withLink: Bool = true, empty: Bool = false) -> Value {
        let linkURL = withLink ? "example" : nil
        let connected = program(connectedID, title: "Joined App", fee: 125, months: nil, linkURL: linkURL, peer: "101")
        let signedUp = program("101", title: "Joined App", fee: 125, months: nil, linkURL: linkURL)
        let other = program("202", title: "New App", fee: 200, months: 6)
        let newest = program("303", title: "Newest App", fee: 50, months: 24)
        return .record([
            "connected": .list(withLink ? [connected] : []),
            "suggested": .record(["profitability": .list(empty ? [] : [signedUp, other]), "date": .list([newest]), "revenue": .list([])]),
        ])
    }

    private func element(_ runtime: LoomRuntime, id: String) -> Element? {
        _ = runtime.flush()
        return descendant(runtime.root) { $0.style.id == id }
    }

    private func descendant(_ element: Element, matching predicate: (Element) -> Bool) -> Element? {
        if predicate(element) { return element }
        for child in element.children {
            if let match = descendant(child, matching: predicate) { return match }
        }
        return nil
    }

    private func perform(_ runtime: LoomRuntime, id: String, menu: Bool = false) throws {
        let row = try XCTUnwrap(element(runtime, id: id), id)
        let action = try XCTUnwrap(menu ? row.style.onMenu : row.style.onTap, id)
        runtime.perform(action: action, on: row)
    }

    func testOpensTheCorrectPreviewAndUsesTheClickedRowForMorphing() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        XCTAssertNotNil(element(runtime, id: "empty"))
        fixture.publish?(snapshot())
        XCTAssertNil(element(runtime, id: "empty"))
        let connected = try XCTUnwrap(element(runtime, id: connectedID))
        XCTAssertEqual(connected.style.accessibilityValue, .string("12.5%, AffiliateProgram.DurationLifetime"))
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 500, height: 850))
        XCTAssertEqual(descendant(connected) { $0.style.image == "peer:101" }?.frame, CGRect(x: 10, y: 7, width: 36, height: 36))
        XCTAssertEqual(descendant(connected) { $0.style.image == "icon.affiliateLinkBadge" }?.frame, CGRect(x: 30, y: 23, width: 20, height: 20))
        try perform(runtime, id: connectedID)
        try perform(runtime, id: "101")
        try perform(runtime, id: "202")
        XCTAssertEqual(fixture.calls.map(\.0), ["affiliate.openLink", "affiliate.openLink", "affiliate.openProgram"])
        XCTAssertEqual(fixture.calls.map(\.1), [[.string(connectedID), .string(connectedID)], [.string(connectedID), .string("101")], [.string("profitability"), .string("202")]])
        runtime.stopSources()
        XCTAssertTrue(fixture.stopped)
    }

    func testIntroductionAndFeatureTextShareTheContentColumn() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        _ = runtime.flush()
        let title = try XCTUnwrap(descendant(runtime.root) { $0.kind == .text && $0.style.text == "AffiliateSetup.TitleJoin" })
        let intro = try XCTUnwrap(title.parent)
        let icon = try XCTUnwrap(descendant(runtime.root) { $0.style.image == "icon.affiliateShield" })
        let feature = try XCTUnwrap(descendant(runtime.root) { $0.kind == .text && $0.style.text == "AffiliateSetup.IntroJoin.Text1" })
        func leading(_ element: Element) -> CGFloat {
            var x = element.frame.minX
            var parent = element.parent
            while let current = parent {
                x += current.frame.minX
                parent = current.parent
            }
            return x
        }
        for width: CGFloat in [380, 640, 960] {
            LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: width, height: 850))
            let column = min(640, width)
            let start = (width - column) / 2
            XCTAssertEqual(intro.style.maxWidth, 640)
            XCTAssertLessThanOrEqual(intro.frame.width, column)
            XCTAssertEqual(intro.style.padding.leading, 34)
            XCTAssertEqual(intro.style.padding.trailing, 34)
            XCTAssertEqual(leading(intro) + intro.frame.width / 2, width / 2, accuracy: 0.5)
            XCTAssertGreaterThanOrEqual(leading(intro), start)
            XCTAssertEqual(leading(icon), start + 34)
            XCTAssertEqual(leading(feature), start + 74)
            XCTAssertLessThanOrEqual(leading(feature) + feature.frame.width, start + column - 34)
        }
    }

    func testSortMenuChangesTheRowsAndPaginationFollowsTheSelection() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        fixture.publish?(snapshot())
        XCTAssertTrue(runtime.handle("loadMore", [.string("list")]))
        try perform(runtime, id: "sort")
        XCTAssertEqual(fixture.menu?.items.map(\.reply), [.string("date"), .string("revenue"), .string("profitability")])
        try fixture.pick(0)
        XCTAssertEqual(runtime.value(of: "sort"), .string("date"))
        XCTAssertNil(element(runtime, id: "202"))
        try perform(runtime, id: "303")
        XCTAssertTrue(runtime.handle("loadMore", [.string("list")]))
        XCTAssertEqual(fixture.calls.map(\.0), ["affiliate.loadMore", "affiliate.openProgram", "affiliate.loadMore"])
        XCTAssertEqual(fixture.calls.map(\.1), [[.string("profitability")], [.string("date"), .string("303")], [.string("date")]])
        try perform(runtime, id: "sort")
        try fixture.pick(1)
        XCTAssertEqual(runtime.value(of: "sort"), .string("revenue"))
        XCTAssertNotNil(element(runtime, id: "empty"))
    }

    func testCopiesAndLeavesOnlyAfterChoosingTheConnectedMenuItems() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        fixture.publish?(snapshot())
        try perform(runtime, id: "101", menu: true)
        XCTAssertEqual(fixture.menu?.items.map(\.icon), ["menu_folder_bot"])
        try fixture.pick(0)
        try perform(runtime, id: connectedID, menu: true)
        XCTAssertEqual(fixture.menu?.items.map(\.icon), ["menu_folder_bot", "menu_copy_link", "menu_clear_history"])
        XCTAssertEqual(fixture.menu?.items.map(\.destructive), [false, false, true])
        try fixture.pick(1)
        fixture.drainCallbacks()
        try perform(runtime, id: connectedID, menu: true)
        try fixture.pick(2)
        XCTAssertEqual(fixture.calls.map(\.0), ["affiliate.openApp", "affiliate.copyLink", "ui.toast", "ui.confirm"])
        XCTAssertEqual(fixture.calls[1].1, [.string(connectedID), .string("linkCopied")])
        XCTAssertEqual(runtime.value(of: "leaving"), .string(connectedID))
        try XCTUnwrap(fixture.confirm)()
        fixture.drainCallbacks()
        XCTAssertEqual(fixture.calls.last?.0, "affiliate.leave")
        XCTAssertEqual(fixture.calls.last?.1, [.string(connectedID)])
        XCTAssertEqual(runtime.value(of: "leaving"), .string(""))
        fixture.publish?(snapshot(withLink: false))
        XCTAssertNil(element(runtime, id: connectedID))
        try perform(runtime, id: "101")
        XCTAssertEqual(fixture.calls.last?.0, "affiliate.openProgram")
    }

    func testDemoHidesTheConnectedSectionAndOnlyOpensBotProfiles() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime(demo: true)
        fixture.publish?(snapshot())
        XCTAssertNil(element(runtime, id: connectedID))
        XCTAssertNil(element(runtime, id: "sort"))
        try perform(runtime, id: "101")
        XCTAssertEqual(fixture.calls.map(\.0), ["affiliate.openApp"])
        XCTAssertEqual(fixture.calls.map(\.1), [[.string("101")]])
        fixture.publish?(snapshot(withLink: false, empty: true))
        XCTAssertNotNil(element(runtime, id: "empty"))
    }
}
