import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class AgentProviderFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "root modal: title Connect API Key, 380 wide, the close button closes without starting the bot",
        "providers load from AgentService.providers(); a load failure shows a retry row that reloads the catalogue",
        "providers list in catalogue order; picking one pushes the API Key page (back arrow pops it)",
        "API Key page: provider row, secure key field limited to 4096 characters, placeholder names the vendor (or the provider name)",
        "the footer links to the provider's key URL through the external link opener, or explains Settings when there is no URL",
        "Connect (button, Return, field submit) with a blank or whitespace-only key shows Enter API Key and calls nothing",
        "Connect trims the key and calls AgentService.connect(provider, key); a second connect while connecting is ignored",
        "editing the key while connecting is ignored; editing it otherwise clears the error",
        "invalidKey shows Invalid API Key, unavailable shows the provider did not respond, any other error shows Connect Failed; the user can retry",
        "popping the page cancels a running connection",
        "success closes the picker modal and shows the Connected/Ready notice whose Start button sends the bot's start message (agentProvider.connected + ui.done), once",
    ]

    private final class Calls {
        var loadArguments: [[Value]] = []
        var catalogs: [(Value) -> Void] = []
        var cancelledLoads = 0
        var connectionArguments: [[Value]] = []
        var connections: [(Value) -> Void] = []
        var cancelledConnections = 0
        var confirmations: [[Value]] = []
        var notices: [[Value]] = []
        var links: [[Value]] = []
        var passedKeys = 0
        var results: [[Value]] = []
        var pushes: [[Value]] = []
    }

    private let openAI: Value = .record(["id": .string("openai"), "name": .string("ChatGPT"), "vendor": .string("OpenAI"), "keyUrl": .string("https://example.com/api-keys"), "icon": .string("agentProvider::ChatGPT")])
    private let custom: Value = .record(["id": .string("custom"), "name": .string("Custom"), "vendor": .string(""), "keyUrl": .string(""), "icon": .string("agentProvider::Custom")])
    private let customModel: Value = ["id": "custom", "name": "Custom", "vendor": "", "keyUrl": .null, "icon": "agentProvider::Custom"]

    private func catalog(_ status: String, _ items: [Value] = []) -> Value {
        .record(["status": .string(status), "items": .list(items)])
    }

    private func reply(_ attempt: Int, _ status: String, name: String = "") -> Value {
        .record(["attempt": .int(attempt), "status": .string(status), "name": .string(name)])
    }

    private func screen(_ calls: Calls, page: Bool = false, provider: Value? = nil) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let name = page ? "peerinfo.agentprovider.key" : "peerinfo.agentprovider"
        let source = try String(contentsOf: root.appendingPathComponent("PeerInfoUI/Sources/PeerInfoUI/Loom/\(name).loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("agentProvider.providers") { args, _, update in
            calls.loadArguments.append(args)
            calls.catalogs.append(update)
            return { calls.cancelledLoads += 1 }
        }
        libraries.implementSource("agentProvider.connect") { args, _, update in
            guard !args[1].text.isEmpty else { return {} }
            calls.connectionArguments.append(args)
            calls.connections.append(update)
            return { calls.cancelledConnections += 1 }
        }
        libraries.implementAction("navigate.link") { args, _ in calls.links.append(args) }
        libraries.implementAction("ui.confirm") { args, _ in calls.confirmations.append(args) }
        libraries.implementAction("agentProvider.connected") { args, _ in calls.notices.append(args) }
        libraries.implementAction("ui.pass") { _, _ in calls.passedKeys += 1 }
        libraries.implementAction("ui.done") { args, _ in calls.results.append(args) }
        libraries.implementAction("ui.push") { args, _ in calls.pushes.append(args) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        if page {
            XCTAssertEqual(document.title, "Agent.ProviderController.APIKey")
            XCTAssertNil(document.meta["presentation"])
        } else {
            XCTAssertEqual(document.title, "Agent.ProviderController.ConnectAPIKey")
            XCTAssertEqual(document.meta["presentation"], .string("modal"))
            XCTAssertEqual(document.meta["width"], .int(380))
            XCTAssertEqual(document.meta["closeButton"], .bool(true))
        }
        let environment = DefaultEnvironment(strings: [
            "Agent.ProviderController.PasteAPIKey": "Paste your %1$@ API key",
            "Agent.ProviderController.GetAPIKey": "Get your API key in [%1$@’s console](%2$@).",
            "Agent.ProviderController.ProviderNoResponse": "%1$@ didn’t respond.",
            "Agent.ProviderController.Connected": "%1$@ connected!",
            "Agent.ProviderController.Ready": "You can now use %1$@.",
        ])
        let state: [String: Value] = page ? ["provider": provider ?? openAI] : ["botName": .string("@translator")]
        let runtime = LoomRuntime(document: document, environment: environment, initialState: state, libraries: libraries, trust: .app)
        runtime.activateSources()
        return runtime
    }

    private func elements(_ runtime: LoomRuntime) -> [Element] {
        _ = runtime.flush()
        var result: [Element] = []
        func visit(_ element: Element) {
            result.append(element)
            element.children.forEach(visit)
        }
        visit(runtime.root)
        return result
    }

    private func row(_ runtime: LoomRuntime, _ id: String) -> Element? {
        elements(runtime).first { $0.style.id == id }
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(row(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
        _ = runtime.flush()
    }

    private func type(_ text: String, in runtime: LoomRuntime) throws {
        let field = try XCTUnwrap(row(runtime, "api-key"))
        runtime.writeBinding(field, .string(text))
        _ = runtime.flush()
    }

    private func keyPage(_ calls: Calls, provider: Value? = nil) throws -> LoomRuntime {
        try screen(calls, page: true, provider: provider)
    }

    func testLoadsRetriesAndShowsProvidersInOrder() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertNotNil(row(runtime, "loading"))
        XCTAssertEqual(calls.loadArguments, [[.int(0)]])

        calls.catalogs[0](catalog("failed"))
        XCTAssertNil(row(runtime, "loading"))
        try tap(runtime, "retry")
        XCTAssertNotNil(row(runtime, "loading"))
        XCTAssertEqual(calls.loadArguments.last, [.int(1)])
        XCTAssertEqual(calls.cancelledLoads, 1)

        calls.catalogs[1](catalog("ready", [openAI, customModel]))
        let ids = elements(runtime).compactMap(\.style.id).filter { $0.hasPrefix("provider.") }
        XCTAssertEqual(ids, ["provider.openai", "provider.custom"])
        calls.catalogs[1](catalog("ready"))
        XCTAssertNil(row(runtime, "provider.openai"))
        XCTAssertNil(row(runtime, "retry"))
        XCTAssertEqual(runtime.value(of: "reload"), .int(1))
        XCTAssertTrue(calls.pushes.isEmpty)
    }

    func testPickingAProviderPushesTheKeyPage() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        calls.catalogs[0](catalog("ready", [openAI, customModel]))
        try tap(runtime, "provider.custom")
        XCTAssertEqual(calls.pushes, [[.string("peerinfo.agentprovider.key"), .record(["provider": custom]), .string("connected")]])
        XCTAssertNotNil(row(runtime, "provider.openai"))
        XCTAssertNil(row(runtime, "api-key"))
        XCTAssertTrue(calls.results.isEmpty)
    }

    func testKeyPageFieldLinkAndIssuer() throws {
        let calls = Calls()
        let runtime = try keyPage(calls)
        let field = try XCTUnwrap(row(runtime, "api-key"))
        XCTAssertTrue(field.style.secure)
        XCTAssertEqual(field.style.limit, 4096)
        XCTAssertEqual(field.style.placeholder, "Paste your OpenAI API key")
        let maxKey = String(repeating: "x", count: 4096)
        try type(maxKey + "x", in: runtime)
        XCTAssertEqual(runtime.value(of: "key"), .string(maxKey))
        let footer = try XCTUnwrap(elements(runtime).first { $0.style.text.contains("OpenAI’s console") })
        let url = Value.string("https://example.com/api-keys")
        runtime.perform(action: try XCTUnwrap(footer.style.onLink), on: footer, arguments: [url])
        XCTAssertEqual(calls.links, [[url]])

        let other = try keyPage(Calls(), provider: custom)
        XCTAssertEqual(row(other, "api-key")?.style.placeholder, "Paste your Custom API key")
        XCTAssertTrue(elements(other).contains { $0.style.text == "Agent.ProviderController.GetAPIKeySettings" })
    }

    func testValidatesTrimsAndAllowsRetryAfterErrors() throws {
        let calls = Calls()
        let runtime = try keyPage(calls)
        try type(" \t ", in: runtime)
        XCTAssertEqual(row(runtime, "connect")?.style.disabled, true)
        try tap(runtime, "connect")
        XCTAssertTrue(runtime.handle("key", [.string("return")]))
        XCTAssertTrue(calls.connectionArguments.isEmpty)
        XCTAssertEqual(runtime.value(of: "error"), .string("Agent.ProviderController.EnterAPIKey"))
        XCTAssertTrue(runtime.handle("key", [.string("delete")]))
        XCTAssertEqual(calls.passedKeys, 1)

        try type(" testing-key \n", in: runtime)
        try tap(runtime, "connect")
        XCTAssertEqual(calls.connectionArguments, [[.string("openai"), .string("testing-key"), .int(1)]])
        XCTAssertEqual(row(runtime, "connect")?.style.disabled, true)
        try type("another-key", in: runtime)
        XCTAssertEqual(runtime.value(of: "key"), .string(" testing-key \n"))
        XCTAssertTrue(runtime.handle("submit", [.string("api-key")]))
        XCTAssertEqual(calls.connectionArguments.count, 1)

        calls.connections[0](reply(1, "invalidKey"))
        XCTAssertEqual(runtime.value(of: "error"), .string("Agent.ProviderController.InvalidAPIKey"))
        XCTAssertEqual(row(runtime, "connect")?.style.disabled, false)
        try tap(runtime, "connect")
        XCTAssertEqual(calls.connectionArguments.last, [.string("openai"), .string("testing-key"), .int(2)])
        calls.connections[1](reply(2, "unavailable"))
        XCTAssertEqual(runtime.value(of: "error"), .string("ChatGPT didn’t respond."))
        try type("next-key", in: runtime)
        XCTAssertEqual(runtime.value(of: "error"), .string(""))
        try tap(runtime, "connect")
        calls.connections[2](reply(3, "failed"))
        XCTAssertEqual(runtime.value(of: "error"), .string("Agent.ProviderController.ConnectFailed"))
        XCTAssertTrue(calls.results.isEmpty)
    }

    func testAStaleAttemptReplyIsIgnored() throws {
        let calls = Calls()
        let runtime = try keyPage(calls)
        try type("first-key", in: runtime)
        try tap(runtime, "connect")
        calls.connections[0](reply(0, "connected", name: "ChatGPT"))
        _ = runtime.flush()
        XCTAssertTrue(calls.results.isEmpty)
        XCTAssertEqual(runtime.value(of: "submittedKey"), .string("first-key"))
    }

    func testConnectedPagePopsWithTheProviderNameOnce() throws {
        let calls = Calls()
        let runtime = try keyPage(calls)
        try type("fixture-key", in: runtime)
        try tap(runtime, "connect")
        calls.connections[0](reply(1, "connected", name: "ChatGPT"))
        _ = runtime.flush()
        XCTAssertEqual(calls.results, [[.string("ChatGPT")]])
        XCTAssertEqual(runtime.value(of: "key"), .string(""))
        XCTAssertEqual(runtime.value(of: "finished"), .bool(true))
        XCTAssertTrue(runtime.handle("key", [.string("return")]))
        XCTAssertTrue(calls.connectionArguments.count == 1)
    }

    func testPoppingThePageCancelsARunningConnection() throws {
        let calls = Calls()
        let runtime = try keyPage(calls)
        try type("fixture-key", in: runtime)
        try tap(runtime, "connect")
        XCTAssertEqual(calls.connectionArguments, [[.string("openai"), .string("fixture-key"), .int(1)]])
        XCTAssertEqual(calls.cancelledConnections, 0)
        runtime.stopSources()
        XCTAssertEqual(calls.cancelledConnections, 1)
        XCTAssertTrue(calls.results.isEmpty)
    }

    func testConnectedClosesThePickerAndShowsTheStartNoticeOnce() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        calls.catalogs[0](catalog("ready", [openAI, customModel]))
        XCTAssertTrue(runtime.handle("connected", [.string("ChatGPT")]))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("connected", [.string("Claude")]))
        _ = runtime.flush()
        XCTAssertEqual(calls.notices, [[.string("ChatGPT connected!"), .string("You can now use @translator."), .string("Agent.ProviderController.Start")]])
        XCTAssertEqual(calls.results, [[]])
        XCTAssertTrue(calls.confirmations.isEmpty)
        XCTAssertNil(row(runtime, "start"))
        XCTAssertEqual(runtime.value(of: "finished"), .bool(true))
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertEqual(calls.results, [[]])
    }

    func testClosingThePickerDoesNotStartTheBot() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertEqual(calls.results, [[]])
        XCTAssertEqual(runtime.value(of: "finished"), .bool(true))
    }
}
