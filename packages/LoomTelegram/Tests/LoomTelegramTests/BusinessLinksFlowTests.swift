import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class BusinessLinksFlowTests: XCTestCase {
    private func source(_ name: String) throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("BusinessUI/Sources/BusinessUI/Loom/\(name).loom"), encoding: .utf8)
    }

    private func find(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        var found: [Element] = []
        func visit(_ e: Element) { if match(e) { found.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return found
    }

    private func link(_ url: String, name: String = "", text: String = "", spans: [Value] = [], clicks: Int = 0) -> Value {
        .record(["link": .string(url), "name": .string(name), "text": .string(text), "spans": .list(spans), "clicks": .int(clicks)])
    }

    private let strings = [
        "Business.Links.CreateInfo.Full": "Also %1$@ or %2$@.",
        "Business.Links.CreateInfo.Phone": "Also %1$@.",
        "Business.Links.Item.Clicks_other": "%d clicks",
        "Premium.Limit.Reached": "Limit Reached",
        "Share.Link.Copied": "Copied",
        "Business.Links.ConfirmRemove": "Delete?",
        "Business.Links.Tooltip.Saved": "Saved",
    ]

    private func make(items: [Value], limit: Int = 5, me: Value? = nil, menuItems: (([LoomMenuItem]) -> Void)? = nil, _ calls: @escaping (String) -> Void) throws -> (LoomRuntime, (Value) -> Void) {
        let libraries = LoomTelegramLibraries.registry()
        var push: ((Value) -> Void)?
        libraries.implementSource("businessLinks.list") { _, _, update in
            push = update
            update(.record(["ready": .bool(true), "limit": .int(limit), "items": .list(items)]))
            return {}
        }
        libraries.implementSource("businessLinks.me") { _, _, update in
            update(me ?? .record(["ready": .bool(true), "prefix": .string("https://t.me/"), "displayPrefix": .string("t.me/"), "phone": .string("123"), "username": .string("shop")]))
            return {}
        }
        for name in ["create", "open", "rename", "remove", "share", "copy"] {
            libraries.implementAction("businessLinks." + name) { args, _ in calls(name + ":" + args.map { $0.text }.joined(separator: ",")) }
        }
        libraries.implementAction("ui.toast") { args, _ in calls("toast:" + args[0].text) }
        libraries.implementAction("ui.menu") { args, _ in
            calls("menu:" + args[0].text)
            menuItems?(LoomMenuItem.parse(args[1]))
        }
        libraries.implementAction("ui.confirm") { args, _ in calls("confirm:" + args[0].text + ":" + args[2].text) }
        let source = try source("business.links")
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), "business.links needs app trust")
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "Business.Links.Title")
        XCTAssertEqual(doc.meta["analytics"]?.asString, "settings.business.links")
        let runtime = LoomRuntime(document: doc, environment: DefaultEnvironment(strings: strings), libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, { push?($0); _ = runtime.flush() })
    }

    private func element(_ runtime: LoomRuntime, _ id: String) throws -> Element {
        try XCTUnwrap(find(runtime) { $0.style.id == id }.first, id)
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let e = try element(runtime, id)
        runtime.perform(action: try XCTUnwrap(e.style.onTap), on: e)
        _ = runtime.flush()
    }

    private func menu(_ runtime: LoomRuntime, _ id: String) throws {
        let e = try element(runtime, id)
        runtime.perform(action: try XCTUnwrap(e.style.onMenu), on: e)
        _ = runtime.flush()
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        find(runtime) { $0.kind == .text }.map { $0.style.text }
    }

    func testCreateInfoBuildsSimpleLinksAndSharesThem() throws {
        var calls: [String] = []
        let (runtime, _) = try make(items: []) { calls.append($0) }
        XCTAssertTrue(texts(runtime).contains("Also [t.me/shop](https://t.me/shop) or [t.me/+123](https://t.me/+123)."))
        XCTAssertNil(find(runtime) { $0.style.id == "https://t.me/m/a" }.first)
        runtime.handle("link", [.string("https://t.me/+123")])
        _ = runtime.flush()
        XCTAssertEqual(calls, ["share:https://t.me/+123"])

        let (phoneOnly, _) = try make(items: [], me: .record(["ready": .bool(true), "prefix": .string("https://t.me/"), "displayPrefix": .string("t.me/"), "phone": .string("9"), "username": .string("")])) { _ in }
        XCTAssertTrue(texts(phoneOnly).contains("Also [t.me/+9](https://t.me/+9)."))
    }

    func testAddCreatesThenOpensUntilTheLimit() throws {
        var calls: [String] = []
        let first = link("https://t.me/m/a")
        let second = link("https://t.me/m/b")
        let (runtime, push) = try make(items: [first], limit: 2) { calls.append($0) }
        try tap(runtime, "add")
        try tap(runtime, "add")
        XCTAssertEqual(calls, ["create:created"])
        XCTAssertEqual(runtime.value(of: "creating"), .bool(true))
        push(.record(["ready": .bool(true), "limit": .int(2), "items": .list([first, second])]))
        runtime.handle("created", [.string("https://t.me/m/b"), .string("created")])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "creating"), .bool(false))
        XCTAssertEqual(calls, ["create:created", "open:https://t.me/m/b"])
        _ = try element(runtime, "https://t.me/m/b")

        try tap(runtime, "add")
        XCTAssertEqual(calls.last, "toast:Limit Reached")
    }

    func testCreateWaitsForTheListAndAllowsRetryAfterCancellationOrError() throws {
        var calls: [String] = []
        let (runtime, push) = try make(items: []) { calls.append($0) }
        push(.record(["ready": .bool(false), "limit": .int(5), "items": .list([])]))
        try tap(runtime, "add")
        XCTAssertEqual(calls, [])
        push(.record(["ready": .bool(true), "limit": .int(5), "items": .list([])]))
        for status in ["cancelled", "failed", "limit"] {
            try tap(runtime, "add")
            runtime.handle("created", [.string(""), .string(status)])
            _ = runtime.flush()
            XCTAssertEqual(runtime.value(of: "creating"), .bool(false))
        }
        XCTAssertEqual(calls, ["create:created", "create:created", "create:created", "toast:Limit Reached"])
    }

    func testRowsShowNameOrLinkClicksAndInertMessage() throws {
        var calls: [String] = []
        let spans: [Value] = [.record(["text": .string("hi ")]), .record(["text": .string("secret"), "spoiler": .bool(true)])]
        let (runtime, push) = try make(items: [link("https://t.me/m/a", name: "Shop", text: "hi secret", spans: spans, clicks: 3), link("https://t.me/m/b")]) { calls.append($0) }
        let shown = texts(runtime)
        XCTAssertTrue(shown.contains("Shop"))
        XCTAssertTrue(shown.contains("https://t.me/m/b"), "a link without a name shows its URL")
        XCTAssertTrue(shown.contains("3 clicks"))
        let message = try XCTUnwrap(find(runtime) { $0.kind == .text && $0.style.disabled }.first, "the message text is inert so the row takes the click")
        XCTAssertTrue(LoomSpans.hasSpoiler(message.style.spans))
        XCTAssertTrue(shown.contains("no message") || shown.contains("Business.Links.Item.NoText"))

        try tap(runtime, "https://t.me/m/a")
        XCTAssertEqual(calls, ["open:https://t.me/m/a"])

        push(.record(["ready": .bool(true), "limit": .int(5), "items": .list([link("https://t.me/m/b")])]))
        XCTAssertNil(find(runtime) { $0.style.id == "https://t.me/m/a" }.first)
        push(.record(["ready": .bool(true), "limit": .int(5), "items": .list([])]))
        XCTAssertFalse(texts(runtime).contains("Business.Links.Block"), "the block header goes with the last link")
    }

    func testContextMenuActions() throws {
        var calls: [String] = []
        var items: [LoomMenuItem] = []
        let first = "https://t.me/m/a"
        let second = "https://t.me/m/b"
        let (runtime, _) = try make(items: [link(first), link(second)], menuItems: { items = $0 }) { calls.append($0) }
        try menu(runtime, first)
        XCTAssertEqual(calls, ["menu:linkAction"])
        XCTAssertEqual(items.filter(\.separator).count, 1)
        XCTAssertEqual(items.filter(\.destructive).count, 1)
        let firstMenu = items.filter { !$0.separator }
        XCTAssertEqual(firstMenu.map(\.reply), ["copy", "share", "rename", "delete"].map { .record(["action": .string($0), "link": .string(first)]) })
        try menu(runtime, second)
        for item in firstMenu {
            runtime.handle("linkAction", [item.reply])
            _ = runtime.flush()
        }
        XCTAssertEqual(Array(calls.dropFirst(2)), ["copy:\(first)", "toast:Copied", "share:\(first)", "rename:\(first)", "confirm:removeConfirmed:Delete?"])
        XCTAssertEqual(runtime.value(of: "removing"), .string(first))
        calls = []
        runtime.handle("removeConfirmed")
        runtime.handle("removeConfirmed")
        _ = runtime.flush()
        XCTAssertEqual(calls, ["remove:\(first)"])
        XCTAssertEqual(runtime.value(of: "removing"), .string(""))
        calls = []
        try menu(runtime, "add")
        XCTAssertEqual(calls, [], "the add row has no menu")
    }

    func testRenameModalHandsBackTheTypedName() throws {
        let libraries = LoomTelegramLibraries.registry()
        var done: [Value] = []
        libraries.implementAction("ui.done") { args, _ in done.append(args.first ?? .null) }
        let doc = try Document(data: LoomCompiler.compile(try source("business.linkname"), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["presentation"]?.asString, "modal")
        XCTAssertEqual(doc.meta["returnKey"]?.asString, "primary")
        let runtime = LoomRuntime(document: doc, environment: DefaultEnvironment(strings: [:]), libraries: libraries, trust: .app)
        runtime.set("name", .string("Old"))
        _ = runtime.flush()
        XCTAssertEqual(find(runtime) { $0.style.id == "name" }.count, 1)
        runtime.set("name", .string("New"))
        runtime.handle("submit", [.string("name")])
        _ = runtime.flush()
        runtime.handle("primary")
        _ = runtime.flush()
        XCTAssertEqual(done, [.string("New")], "Done hands the name back once")
    }

    func testRenameModalMatchesLegacyKeysAndOrder() throws {
        let libraries = LoomTelegramLibraries.registry()
        let doc = try Document(data: LoomCompiler.compile(try source("business.linkname"), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "Business.Links.Name.Title")
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["button"], .string("Modal.Done"))
        XCTAssertEqual(doc.meta["closeButton"], .bool(true))
        XCTAssertEqual(doc.meta["analytics"], .string("settings.business.links.name"))
        let runtime = LoomRuntime(document: doc, environment: DefaultEnvironment(strings: [:]), initialState: ["name": .string("Flower shop")], libraries: libraries, trust: .app)
        _ = runtime.flush()
        let items = find(runtime) { $0.kind == .textField || $0.kind == .text }
        XCTAssertEqual(items.map(\.kind), [.textField, .text])
        XCTAssertEqual(items[0].style.id, "name")
        XCTAssertFalse(items[0].style.secure)
        XCTAssertEqual(items[0].style.placeholder, "Business.Links.Name.Placeholder")
        XCTAssertEqual(items[0].style.limit, 32)
        XCTAssertEqual(items[1].style.text, "Business.Links.Name.Info")
        XCTAssertEqual(runtime.value(of: "name"), .string("Flower shop"))
    }

    func testLinksListMatchesLegacyKeysIconsAndOrder() throws {
        let items = [
            link("https://t.me/m/a", name: "Flower shop", text: "Hello", spans: [.record(["text": .string("Hello")])], clicks: 12),
            link("https://t.me/m/b", name: "", text: "", spans: [], clicks: 0),
        ]
        let (runtime, _) = try make(items: items) { _ in }
        XCTAssertEqual(find(runtime) { $0.kind == .media }.map(\.style.image), ["lottie:business_links"])
        XCTAssertEqual(find(runtime) { !$0.style.id.isEmpty }.map(\.style.id), ["add", "https://t.me/m/a", "https://t.me/m/b"])
        XCTAssertEqual(find(runtime) { $0.kind == .image }.map(\.style.image), [
            "icon.businessLinksAdd",
            "icon.businessLink",
            "icon.businessLink",
        ])
        XCTAssertEqual(texts(runtime), [
            "Business.Links.Info",
            "Business.Links.Create",
            "Also [t.me/shop](https://t.me/shop) or [t.me/+123](https://t.me/+123).",
            "Business.Links.Block",
            "Flower shop",
            "12 clicks",
            "Hello",
            "https://t.me/m/b",
            "0 clicks",
            "Business.Links.Item.NoText",
        ])

        let (phoneOnly, _) = try make(items: [], me: .record(["ready": .bool(true), "prefix": .string("https://t.me/"), "displayPrefix": .string("t.me/"), "phone": .string("9"), "username": .string("")])) { _ in }
        XCTAssertEqual(find(phoneOnly) { !$0.style.id.isEmpty }.map(\.style.id), ["add"])
        XCTAssertEqual(find(phoneOnly) { $0.kind == .image }.map(\.style.image), ["icon.businessLinksAdd"])
        XCTAssertEqual(texts(phoneOnly), [
            "Business.Links.Info",
            "Business.Links.Create",
            "Also [t.me/+9](https://t.me/+9).",
        ])
    }
}
