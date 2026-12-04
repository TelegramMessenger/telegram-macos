import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class BlockedPeersFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "title PrivacySettings.BlockedUsers, analytics settings.privacy.blocked, an Edit/Done bar button",
        "the list is blockedPeersContext.state without peers hidden by Hidden Chats, in server order: blockedPeers.state ids into peers.get",
        "an empty list shows BlockedPeers.EmptyDescrpition, with a spinner while a page loads, and hides the Edit button",
        "clicking a peer opens its profile: blockedPeers.open(id)",
        "scrolling to the bottom loads the next page: blockedPeers.loadMore",
        "the context menu of a peer outside edit mode has Chat.Input.Unblock with menu_unblock: blockedPeers.unblock(id)",
        "Edit switches the rows to deletable and the button to Done; the delete button unblocks: blockedPeers.unblock(id)",
        "a peer being unblocked is disabled but retains its context menu outside edit mode; the library deduplicates in-flight Unblock and shows unknownError on failure",
        "Return and Command-[ pass through, Left and Escape pop, and swipe back requires more than one quarter of the width",
    ]

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.blocked.loom"), encoding: .utf8)
    }

    private func elements(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func ids(_ runtime: LoomRuntime) -> [String] {
        elements(runtime, { !$0.style.id.isEmpty }).map { $0.style.id }
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(elements(runtime, { $0.style.id == id }).first, id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
    }

    private static func state(_ ids: [String], loading: Bool = false, removing: [String] = []) -> Value {
        .record(["ready": .bool(true), "loading": .bool(loading), "canLoadMore": .bool(true), "ids": .list(ids.map { .string($0) }), "removing": .list(removing.map { .string($0) })])
    }

    private final class Harness {
        var calls: [String] = []
        var push: ((Value) -> Void)?
        var requested: [String] = []
        var menu: ((Value) -> Void)?
        let libraries = LoomTelegramLibraries.registry()

        init() {
            libraries.implementSource("blockedPeers.state") { [unowned self] _, _, update in
                self.push = update
                return { self.push = nil }
            }
            libraries.implementSource("peers.get") { [unowned self] args, _, update in
                let ids = (args.first?.asList ?? []).map { $0.text }
                self.requested = ids
                update(.list(ids.map { .record(["id": .string($0), "title": .string("Peer " + $0), "avatar": .string("peer:" + $0), "status": .string(""), "statusColor": .string("secondary")]) }))
                return {}
            }
            for name in ["loadMore", "open", "unblock"] {
                libraries.implementAction("blockedPeers." + name) { [unowned self] args, _ in
                    self.calls.append(([name] + args.map { $0.text }).joined(separator: " "))
                }
            }
            libraries.implementAction("ui.menu") { [unowned self] args, call in
                self.calls.append("menu " + (args[1].asList ?? []).map { item -> String in
                    if case let .record(r) = item { return r["title"]?.text ?? "" }
                    return item.text
                }.joined(separator: ","))
                self.menu = { value in call.send(args[0].text, [value]) }
            }
        }
    }

    private func runtime(_ h: Harness) throws -> LoomRuntime {
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: h.libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, initialState: [:], lazy: false, libraries: h.libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func bar(_ runtime: LoomRuntime) throws -> LoomBarButtonSpec {
        try XCTUnwrap(LoomBarButtonSpec.parse(runtime.value(of: "bar")).first)
    }

    func testCompilesOnlyForApps() throws {
        XCTAssertThrowsError(try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user))
    }

    func testNavigationAndEditBarUseBetaDispatch() throws {
        let h = Harness()
        let runtime = try runtime(h)
        XCTAssertEqual(runtime.document.meta["commandBackKeyPassThrough"], .bool(true))
        XCTAssertEqual(runtime.document.meta["swipeBackUsesDistanceThreshold"], .bool(true))
        XCTAssertNil(runtime.document.meta["backKeyPassThrough"])
        XCTAssertNil(runtime.document.meta["done"])
        XCTAssertNil(runtime.document.meta["returnKey"])
        XCTAssertEqual(runtime.document.meta["barButtons"], .string("bar"))
        XCTAssertFalse(runtime.handle("done"))
        XCTAssertEqual(runtime.value(of: "editing"), .bool(false))
    }

    func testEmptyShowsTheDescriptionAndHidesEdit() throws {
        let h = Harness()
        let runtime = try runtime(h)
        h.push?(Self.state([], loading: true))
        XCTAssertEqual(elements(runtime, { $0.kind == .spinner }).count, 1)
        h.push?(Self.state([]))
        XCTAssertTrue(elements(runtime, { $0.kind == .text }).map { $0.style.text }.contains("BlockedPeers.EmptyDescrpition"))
        XCTAssertTrue(try bar(runtime).hidden)
    }

    func testListOpensPeersAndLoadsMore() throws {
        let h = Harness()
        let runtime = try runtime(h)
        h.push?(Self.state(["1", "2"]))
        _ = runtime.flush()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(h.requested, ["1", "2"])
        XCTAssertEqual(ids(runtime), ["1", "2"])
        XCTAssertEqual(try bar(runtime).kind, .text("Navigation.Edit"))
        XCTAssertFalse(try bar(runtime).hidden)
        try tap(runtime, "2")
        XCTAssertTrue(runtime.handle("loadMore", [.string("list")]))
        _ = runtime.flush()
        XCTAssertEqual(h.calls, ["open 2", "loadMore"])
    }

    func testContextMenuUnblocks() throws {
        let h = Harness()
        let runtime = try runtime(h)
        h.push?(Self.state(["1", "2"]))
        XCTAssertTrue(runtime.handle("menu", [.string("1")]))
        _ = runtime.flush()
        XCTAssertEqual(h.calls, ["menu Chat.Input.Unblock"])
        try XCTUnwrap(h.menu)(.string("unblock"))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        _ = runtime.flush()
        XCTAssertEqual(h.calls.last, "unblock 1")
        h.push?(Self.state(["1", "2"], removing: ["2"]))
        XCTAssertEqual(elements(runtime, { $0.style.id == "1" || $0.style.id == "2" }).map { $0.style.disabled }, [false, true])
        h.calls = []
        XCTAssertTrue(runtime.handle("menu", [.string("2")]))
        _ = runtime.flush()
        XCTAssertEqual(h.calls, ["menu Chat.Input.Unblock"])
        try XCTUnwrap(h.menu)(.string("unblock"))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        _ = runtime.flush()
        XCTAssertEqual(h.calls.last, "unblock 2")
    }

    func testEditModeShowsDeleteButtons() throws {
        let h = Harness()
        let runtime = try runtime(h)
        h.push?(Self.state(["1"]))
        XCTAssertTrue(runtime.handle("barButton", [.string("edit")]))
        _ = runtime.flush()
        XCTAssertEqual(try bar(runtime).kind, .text("Navigation.Done"))
        XCTAssertEqual(runtime.value(of: "editing"), .bool(true))
        XCTAssertTrue(runtime.handle("remove", [.string("1")]))
        _ = runtime.flush()
        XCTAssertEqual(h.calls, ["unblock 1"])
        XCTAssertTrue(runtime.handle("menu", [.string("1")]))
        _ = runtime.flush()
        XCTAssertEqual(h.calls, ["unblock 1"], "no context menu while editing")
        XCTAssertTrue(runtime.handle("barButton", [.string("edit")]))
        _ = runtime.flush()
        XCTAssertEqual(try bar(runtime).kind, .text("Navigation.Edit"))
    }
}
