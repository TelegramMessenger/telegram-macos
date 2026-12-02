import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class BusinessChatbotFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("BusinessUI/Sources/BusinessUI/Loom/business.chatbot.loom"), encoding: .utf8)
    }

    private func settle(_ runtime: LoomRuntime) {
        for _ in 0..<4 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.002))
            _ = runtime.flush()
        }
    }

    private func elements(_ runtime: LoomRuntime, in root: Element? = nil, _ match: (Element) -> Bool) -> [Element] {
        settle(runtime)
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(root ?? runtime.root)
        return out
    }

    private func row(_ runtime: LoomRuntime, _ id: String) -> Element? {
        elements(runtime, { $0.style.id == id }).first
    }

    private func texts(_ runtime: LoomRuntime, _ root: Element? = nil) -> [String] {
        elements(runtime, in: root, { $0.kind == .text }).map { $0.style.text }
    }

    private func tap(_ runtime: LoomRuntime, _ e: Element) throws {
        runtime.perform(action: try XCTUnwrap(e.style.onTap), on: e)
        _ = runtime.flush()
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        try tap(runtime, try XCTUnwrap(row(runtime, id), id))
    }

    private func tapSwitch(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(row(runtime, id), id)
        let control = try XCTUnwrap(elements(runtime, in: row, { $0.kind == .toggle }).first, id)
        runtime.perform(action: try XCTUnwrap(control.style.onChange), on: control, arguments: [.bool(control.style.value == 0)])
        _ = runtime.flush()
    }

    private func counter(_ runtime: LoomRuntime, _ id: String) -> String? {
        guard let row = row(runtime, id) else { return nil }
        guard let image = elements(runtime, in: row, { $0.kind == .image && $0.style.image.hasPrefix("businessChatbotCounter:") }).first?.style.image else { return nil }
        return image.split(separator: ":")[1].description
    }

    private func button(_ runtime: LoomRuntime, _ title: String) -> Element? {
        elements(runtime, { e in e.style.onTap != nil && e.kind == .button && self.texts(runtime, e).contains(title) }).first
    }

    private final class Calls {
        var list: [String] = []
        var bots: [String: Value] = [:]
    }

    private func bot(_ id: String, _ name: String, business: Bool = true) -> Value {
        .record(["id": .string(id), "title": .string(name.capitalized), "username": .string(name), "link": .string("https://t.me/" + name), "avatar": .string("peer:" + id), "business": .bool(business)])
    }

    private func stubs(_ calls: Calls, chatbot: Value) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("businessChatbot.settings") { _, call, update in
            if case let .record(current) = call.current, current["ready"]?.isTruthy == true { return {} }
            update(chatbot)
            return {}
        }
        libraries.implementSource("businessChatbot.findBots") { args, _, update in
            let query = args[0].text
            calls.list.append("findBots \(query)")
            if query.isEmpty { update(.null) } else { update(calls.bots[query] ?? .record(["loading": .bool(true), "bots": .list([])])) }
            return {}
        }
        libraries.implementSource("businessChatbot.chats") { args, _, update in
            let ids = (args[0].asList ?? []).map { $0.text }
            let value: Value = .record([
                "categories": .list(ids.filter { $0.hasPrefix("c") }.map { .record(["id": .string($0), "title": .string("Category " + $0), "avatar": .string("peer:" + $0)]) }),
                "peers": .list(ids.filter { !$0.hasPrefix("c") && $0 != "hidden" }.map { .string($0) }),
                "contacts": .list(ids.filter { $0 == "1" }.map { .string($0) }),
            ])
            DispatchQueue.main.async { update(value) }
            return {}
        }
        libraries.implementSource("peers.get") { args, _, update in
            update(.list((args[0].asList ?? []).map { .record(["id": .string($0.text), "title": .string("Peer " + $0.text), "avatar": .string("peer:" + $0.text), "badge": .string($0.text == "1" ? "icon.peerVerified" : "")]) }))
            return {}
        }
        libraries.implement("businessChatbot.configuration") { args in
            guard !args[0].text.isEmpty else { return .null }
            let rights = (args[4].asList ?? []).map { $0.text }.sorted()
            let list = args[1].text == "selected" ? args[2] : args[3]
            return .record(["bot": args[0], "exclude": .bool(args[1].text != "selected"), "list": .list((list.asList ?? []).sorted { $0.text < $1.text }), "excluded": .list((args[3].asList ?? []).sorted { $0.text < $1.text }), "rights": .string(rights.joined(separator: ","))])
        }
        libraries.implement("businessChatbot.permissionCounter") { args in
            .record(["name": .string("businessChatbotCounter:" + args[0].text), "width": .int(28), "height": .int(16)])
        }
        libraries.implementAction("businessChatbot.pickChats") { args, _ in calls.list.append("selectChats \(args.map { $0.text }.joined(separator: " "))") }
        libraries.implementAction("businessChatbot.save") { args, _ in calls.list.append("save \(args[0].text)") }
        libraries.implementAction("navigate.link") { args, _ in calls.list.append("link \(args[0].text)") }
        libraries.implementAction("ui.menu") { args, _ in calls.list.append("menu \(args[0].text) \(args[1].text)") }
        libraries.implementAction("ui.confirm") { args, _ in calls.list.append("confirm \(args[0].text) \(args[1].text) \(args[2].text) \(args[3].text)") }
        libraries.implementAction("ui.info") { args, _ in calls.list.append("info \(args[0].text)") }
        libraries.implementAction("ui.toast") { args, _ in calls.list.append("toast \(args[0].text)") }
        libraries.implementAction("ui.done") { _, _ in calls.list.append("done") }
        return libraries
    }

    private let messageRights: [Value] = ["reply", "mark", "deleteSent", "deleteReceived"].map { .string($0) }

    private func empty() -> Value {
        .record(["ready": .bool(true), "bot": .null, "access": .string("all"), "include": .list([]), "exclude": .list([]), "rights": .list(messageRights), "saved": .null])
    }

    private func connected(access: String = "all", include: [String] = [], exclude: [String] = [], rights: [String]? = nil) -> Value {
        let ticked: [Value] = rights.map { $0.map { .string($0) } } ?? messageRights
        var record: [String: Value] = ["ready": .bool(true), "bot": bot("42", "helperbot"), "access": .string(access), "include": .list(include.map { .string($0) }), "exclude": .list(exclude.map { .string($0) }), "rights": .list(ticked), "saved": .null]
        let libraries = stubs(Calls(), chatbot: .null)
        let value = libraries.callPure("businessChatbot.configuration", [.string("42"), record["access"]!, record["include"]!, record["exclude"]!, record["rights"]!])
        record["saved"] = value
        return .record(record)
    }

    private func screen(_ calls: Calls, _ chatbot: Value) throws -> LoomRuntime {
        let libraries = stubs(calls, chatbot: chatbot)
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("settings.business.chatbots"))
        XCTAssertEqual(doc.meta["doneEnabled"], .string("changed"))
        XCTAssertEqual(doc.meta["done"], .string("Navigation.Done"))
        XCTAssertEqual(doc.meta["ready"], .string("cfg"))
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func type(_ runtime: LoomRuntime, _ text: String) throws {
        let field = try XCTUnwrap(elements(runtime, { $0.kind == .textField }).first)
        runtime.writeBinding(field, .string(text))
        _ = runtime.flush()
    }

    func testSearchingAddsABusinessBotAndRefusesOthers() throws {
        let calls = Calls()
        calls.bots["helper"] = .record(["loading": .bool(false), "bots": .list([bot("42", "helperbot"), bot("43", "oldbot", business: false)])])
        calls.bots["nobody"] = .record(["loading": .bool(false), "bots": .list([])])
        let runtime = try screen(calls, empty())
        XCTAssertTrue(texts(runtime).contains("Business.ChatBots.Footer"))
        XCTAssertNil(row(runtime, "all"))
        XCTAssertEqual(runtime.value(of: "changed"), .bool(false))
        try type(runtime, "help")
        XCTAssertTrue(elements(runtime, { $0.kind == .spinner }).count == 1, "a search shows the loading row")
        try type(runtime, "nobody")
        XCTAssertTrue(texts(runtime).contains("Business.Chatbots.NotFound"))
        try type(runtime, "helper")
        XCTAssertTrue(texts(runtime).contains("@helperbot"))
        XCTAssertTrue(texts(runtime).contains("@oldbot"))
        let adds = elements(runtime, { e in e.kind == .button && self.texts(runtime, e) == ["Business.Chatbots.Add"] })
        XCTAssertEqual(adds.count, 2)
        try tap(runtime, adds[1])
        XCTAssertEqual(calls.list.last, "info Business.ChatBots.BotNotSupported")
        XCTAssertNil(row(runtime, "all"))
        try tap(runtime, adds[0])
        XCTAssertEqual(runtime.value(of: "username"), .string(""))
        XCTAssertEqual(calls.list.last, "findBots ")
        XCTAssertTrue(texts(runtime).contains("https://t.me/helperbot"))
        XCTAssertNotNil(row(runtime, "all"))
        XCTAssertTrue(elements(runtime, { $0.kind == .textField }).isEmpty)
        XCTAssertEqual(runtime.value(of: "changed"), .bool(true))
        let remove = try XCTUnwrap(elements(runtime, { $0.kind == .button && $0.style.onTap != nil && self.texts(runtime, $0).isEmpty }).first)
        try tap(runtime, remove)
        XCTAssertNil(row(runtime, "all"))
        XCTAssertEqual(elements(runtime, { $0.kind == .textField }).count, 1)
        XCTAssertEqual(runtime.value(of: "changed"), .bool(false))
    }

    func testConnectedBotShowsItsChatsAndDoneFollowsChanges() throws {
        let calls = Calls()
        let runtime = try screen(calls, connected(exclude: ["c1", "1", "2", "hidden"]))
        XCTAssertTrue(texts(runtime).contains("https://t.me/helperbot"))
        XCTAssertNil(row(runtime, "include"))
        XCTAssertEqual(texts(runtime, row(runtime, "exclude:c1")), ["Category c1"])
        XCTAssertEqual(texts(runtime, row(runtime, "exclude:1")), ["Peer 1", "Business.Message.Contact"])
        XCTAssertEqual(texts(runtime, row(runtime, "exclude:2")), ["Peer 2", "Business.Message.NonContact"])
        XCTAssertNil(row(runtime, "exclude:hidden"))
        XCTAssertEqual(elements(runtime, in: row(runtime, "exclude:1"), { $0.kind == .image && $0.style.image == "icon.peerVerified" }).count, 1, "chat rows show the peer's title badge, as highlightVerified legacy rows")
        XCTAssertEqual(runtime.value(of: "changed"), .bool(false))
        try tap(runtime, "selected")
        XCTAssertNotNil(row(runtime, "include"))
        XCTAssertEqual(runtime.value(of: "changed"), .bool(true))
        try tap(runtime, "all")
        XCTAssertNil(row(runtime, "include"))
        XCTAssertEqual(runtime.value(of: "changed"), .bool(false))
        try tap(runtime, "exclude:2")
        XCTAssertEqual(calls.list.last, "menu removeExclude [{destructive: true, icon: menu_delete, id: 2, title: Context.Remove}]")
        runtime.handle("removeExclude", [.string("2")])
        _ = runtime.flush()
        XCTAssertNil(row(runtime, "exclude:2"))
        XCTAssertEqual(runtime.value(of: "changed"), .bool(true))
        try tap(runtime, "exclude")
        XCTAssertEqual(calls.list.last, "selectChats excludePicked exclude all [c1, 1, hidden]")
        runtime.handle("excludePicked", [.list(["c1", "1", "2", "hidden"].map { .string($0) })])
        _ = runtime.flush()
        XCTAssertNotNil(row(runtime, "exclude:2"))
        XCTAssertEqual(runtime.value(of: "changed"), .bool(false))
    }

    func testSelectedChatsRemoveFromTheirOwnList() throws {
        let calls = Calls()
        let runtime = try screen(calls, connected(access: "selected", include: ["c2", "3"], exclude: ["4"]))
        XCTAssertEqual(texts(runtime, row(runtime, "include:3")), ["Peer 3", "Business.Message.NonContact"])
        try tap(runtime, "include")
        XCTAssertEqual(calls.list.last, "selectChats includePicked include selected [c2, 3]")
        try tap(runtime, "exclude:4")
        XCTAssertEqual(calls.list.last, "menu removeExclude [{destructive: true, icon: menu_delete, id: 4, title: Context.Remove}]", "an excluded chat leaves the exclude list, not the include list as legacy did")
        runtime.handle("removeExclude", [.string("4")])
        _ = runtime.flush()
        XCTAssertNil(row(runtime, "exclude:4"))
        XCTAssertNotNil(row(runtime, "include:3"))
        runtime.handle("removeInclude", [.string("c2")])
        _ = runtime.flush()
        XCTAssertNil(row(runtime, "include:c2"))
        runtime.handle("done")
        XCTAssertEqual(Array(calls.list.suffix(3)), ["save {bot: 42, exclude: false, excluded: [], list: [3], rights: deleteReceived,deleteSent,mark,reply}", "toast Business.Updated", "done"])
    }

    func testPermissionsExpandToggleAndWarnBeforeGifts() throws {
        let calls = Calls()
        let runtime = try screen(calls, connected())
        XCTAssertNil(row(runtime, "reply"))
        XCTAssertTrue(counter(runtime, "message") == "4/4")
        XCTAssertTrue(counter(runtime, "gifts") == "0/5")
        try tap(runtime, "message")
        XCTAssertNotNil(row(runtime, "reply"))
        try tap(runtime, "reply")
        XCTAssertTrue(counter(runtime, "message") == "3/4")
        XCTAssertEqual(runtime.value(of: "changed"), .bool(true))
        try tapSwitch(runtime, "message")
        XCTAssertTrue(counter(runtime, "message") == "4/4", "a partly ticked group turns fully on")
        XCTAssertEqual(runtime.value(of: "changed"), .bool(false))
        try tapSwitch(runtime, "message")
        XCTAssertTrue(counter(runtime, "message") == "0/4")
        try tap(runtime, "message")
        XCTAssertNil(row(runtime, "reply"))

        try tapSwitch(runtime, "gifts")
        XCTAssertEqual(calls.list.last, "confirm rightConfirmed ChatbotSetup.Gift.Warning.Title ChatbotSetup.Gift.Warning.CombinedText ChatbotSetup.Gift.Warning.Proceed")
        XCTAssertTrue(counter(runtime, "gifts") == "0/5", "nothing changes before the warning is accepted")
        runtime.handle("rightConfirmed")
        _ = runtime.flush()
        XCTAssertTrue(counter(runtime, "gifts") == "5/5")
        try tap(runtime, "gifts")
        try tap(runtime, "transfer")
        XCTAssertTrue(counter(runtime, "gifts") == "4/5")
        let before = calls.list.count
        try tap(runtime, "transfer")
        XCTAssertEqual(calls.list.count, before + 1)
        XCTAssertEqual(calls.list.last, "confirm rightConfirmed ChatbotSetup.Gift.Warning.Title ChatbotSetup.Gift.Warning.GiftsText ChatbotSetup.Gift.Warning.Proceed")
        try tapSwitch(runtime, "gifts")
        XCTAssertEqual(calls.list.last, "confirm rightConfirmed ChatbotSetup.Gift.Warning.Title ChatbotSetup.Gift.Warning.GiftsText ChatbotSetup.Gift.Warning.Proceed")
        try tap(runtime, "view")
        XCTAssertTrue(counter(runtime, "gifts") == "3/5", "turning a harmless right off needs no warning")

        try tap(runtime, "profile")
        try tap(runtime, "username")
        XCTAssertEqual(calls.list.last, "confirm rightConfirmed ChatbotSetup.Gift.Warning.Title ChatbotSetup.Gift.Warning.UsernameText ChatbotSetup.Gift.Warning.Proceed")
        runtime.handle("rightConfirmed")
        _ = runtime.flush()
        XCTAssertTrue(counter(runtime, "profile") == "1/4")

        try tap(runtime, "stories")
        guard case let .record(beforeStorySwitch)? = runtime.value(of: "cfg") else { return XCTFail("cfg") }
        XCTAssertFalse((beforeStorySwitch["rights"]?.asList ?? []).contains(.string("stories")))
        try tapSwitch(runtime, "stories")
        guard case let .record(cfg)? = runtime.value(of: "cfg") else { return XCTFail("cfg") }
        XCTAssertTrue((cfg["rights"]?.asList ?? []).contains(.string("stories")))
        runtime.handle("done")
        XCTAssertEqual(Array(calls.list.suffix(3)), ["save {bot: 42, exclude: true, excluded: [], list: [], rights: sell,settings,stories,transferStars,username}", "toast Business.Updated", "done"])
    }

    func testDoneDoesNothingUntilChangedAndDisconnectsAnExistingBot() throws {
        let calls = Calls()
        let runtime = try screen(calls, connected())
        runtime.handle("done")
        XCTAssertTrue(calls.list.filter { $0.hasPrefix("save") }.isEmpty)

        runtime.handle("removeBot")
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "changed"), .bool(true))
        runtime.handle("done")
        XCTAssertEqual(Array(calls.list.suffix(3)), ["save ", "toast Business.Updated", "done"])
    }

    func testHeaderLinkOpensThroughTheLinkCheck() throws {
        let calls = Calls()
        let runtime = try screen(calls, empty())
        runtime.handle("link", [.string("https://telegram.org/blog/telegram-business#chatbots-for-business")])
        XCTAssertEqual(calls.list.last, "link https://telegram.org/blog/telegram-business#chatbots-for-business")
    }
}
