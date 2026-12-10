import AppKit
import LoomAssetServer
import LoomAssetWire
import LoomCore
import LoomStore
@_spi(LoomTools) import LoomUI
import XCTest
@testable import LoomPlugins

final class PluginSocketTests: XCTestCase {
    private typealias JSON = [String: Any]

    final class MockTransport: LoomPluginSocketTransport {
        final class Connection: LoomPluginSocketConnection {
            let url: URL
            let events: (LoomPluginSocketEvent) -> Void
            var sent: [LoomPluginSocketFrame] = []
            var closedWith: Int?
            var accepts = true

            init(url: URL, events: @escaping (LoomPluginSocketEvent) -> Void) {
                self.url = url
                self.events = events
            }

            func send(_ frame: LoomPluginSocketFrame, complete: @escaping (Bool) -> Void) {
                sent.append(frame)
                complete(accepts)
            }

            func close(code: Int) { closedWith = code }
        }

        var connections: [Connection] = []

        func connect(_ url: URL, events: @escaping (LoomPluginSocketEvent) -> Void) -> LoomPluginSocketConnection {
            let connection = Connection(url: url, events: events)
            connections.append(connection)
            return connection
        }
    }

    static let source = """
    import socket
    state context = [:]
    state url = "wss://chat.example.com/room?id=7"
    state room = [:] from socket.connect("room", url, "json")
    state sent = nil
    on say(text) { sent = await socket.send("room", ["text": text]) }
    on post(text) { socket.send("room", text) }
    on leave() { socket.close("room") }
    on move(to) { url = to }
    Text("Chat")
    """

    private func files(grants: [String] = ["socket:chat.example.com"], engine: String = "1.9.0", source: String = PluginSocketTests.source,
                       bot: JSON? = nil) throws -> [String: Data] {
        var manifest: JSON = [
            "format": 1, "id": "org.example.chat", "name": "Chat", "version": "1.0.0", "author": "Tests",
            "minimumEngineVersion": engine, "documents": ["main": "documents/main.loom"],
            "permissions": grants.map { ["id": $0, "required": false, "reason": "Chat with the people in the room"] },
            "extensions": [["id": "settings", "point": "settings", "document": "main", "title": "Chat"]]
        ]
        if let bot { manifest["bot"] = bot }
        return ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys),
                "documents/main.loom": Data(source.utf8)]
    }

    private func scratch() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("loom-plugin-socket-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func pump(seconds: TimeInterval = 5, until condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: seconds)
        while !condition(), Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
    }

    private static func parse(_ data: Data) throws -> LoomAssetValue {
        try LoomAssetJSONParser.parse(data, limits: .json, requiresRecord: false, uniqueKeys: true)
    }

    private struct Harness {
        let registry: LoomPluginRegistry
        let runtime: LoomPluginRuntime
        let session: LoomPluginSession
        let view: LoomView
        let transport: MockTransport

        func room() -> [String: Value] {
            guard case let .record(fields)? = view.runtime.value(of: "room") else { return [:] }
            return Dictionary(uniqueKeysWithValues: fields.map { ($0.key, $0.value) })
        }

        func state() -> String? { room()["state"]?.asString }
        func reason() -> String? { room()["reason"]?.asString }
    }

    private func harness(grants: Set<String> = ["socket:chat.example.com"], manifestGrants: [String] = ["socket:chat.example.com"],
                         source: String = PluginSocketTests.source, transport: MockTransport? = MockTransport(),
                         retryDelay: TimeInterval = 0.05) throws -> Harness {
        _ = NSApplication.shared
        let package = try LoomPluginPackage(files: files(grants: manifestGrants, source: source))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try registry.install(registry.prepare(package), consent: grants)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        runtime.sockets.transport = transport
        runtime.sockets.parse = Self.parse
        runtime.sockets.retryDelay = { _ in retryDelay }
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first)
        let session = try runtime.open(item, context: .settings)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 240, height: 120)))
        addTeardownBlock { _ = runtime; session.cancel() }
        return Harness(registry: registry, runtime: runtime, session: session, view: view, transport: transport ?? MockTransport())
    }

    func testURLPolicyAcceptsOnlyWSSToPublicHostsOnTheDefaultPort() {
        XCTAssertEqual(LoomPluginSocketURL.url("wss://chat.example.com/room?id=7")?.host, "chat.example.com")
        XCTAssertNotNil(LoomPluginSocketURL.url("wss://chat.example.com:443/"))
        for refused in ["ws://chat.example.com/", "https://chat.example.com/", "wss://localhost/", "wss://127.0.0.1/", "wss://chat.local/",
                        "wss://chat.example.com:8443/", "wss://user:pass@chat.example.com/", "wss://Chat.Example.com/", "WSS://chat.example.com/",
                        "wss://chat.example.com/#frag", "wss://xn--80ak6aa92e.com:444/", "wss://chat.example.com/" + String(repeating: "a", count: 2048)] {
            XCTAssertNil(LoomPluginSocketURL.url(refused), refused)
        }
        XCTAssertTrue(LoomPluginSocketURL.validName("room-1_a"))
        for name in ["", "room 1", "room/1", String(repeating: "a", count: 33)] { XCTAssertFalse(LoomPluginSocketURL.validName(name), name) }
    }

    func testManifestDeclaresSocketHostsAndTheEngineGatesThem() throws {
        XCTAssertNoThrow(try LoomPluginPackage(files: files()))
        let package = try LoomPluginPackage(files: files())
        XCTAssertEqual(package.manifest.socketAllowlist, ["chat.example.com"])
        XCTAssertThrowsError(try LoomPluginPackage(files: files(grants: ["socket:localhost"])), "a socket host is a public DNS name")
        XCTAssertThrowsError(try LoomPluginPackage(files: files(grants: ["socket:a.example.com", "socket:b.example.com", "socket:c.example.com", "socket:d.example.com", "socket:e.example.com"])),
                             "at most four socket hosts")
        XCTAssertThrowsError(try LoomPluginPackage(files: files(grants: ["network:chat.example.com"])), "socket.* needs a socket: permission") { error in
            XCTAssertTrue(error.localizedDescription.contains("socket:"), error.localizedDescription)
        }
        XCTAssertThrowsError(try LoomPluginEngine.check(LoomPluginPackage(files: files(engine: "1.8.0")))) { error in
            XCTAssertTrue(error.localizedDescription.contains("\"minimumEngineVersion\": \"1.9.0\""), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("socket"), error.localizedDescription)
        }
        XCTAssertThrowsError(try LoomPluginEngine.check(LoomPluginPackage(files: files(engine: "1.8.0", source: "state context = [:]\nText(\"x\")")))) { error in
            XCTAssertTrue(error.localizedDescription.contains("socket permissions (1.9.0)"), error.localizedDescription)
        }
        XCTAssertNoThrow(try LoomPluginEngine.check(LoomPluginPackage(files: files())))
        XCTAssertGreaterThanOrEqual(LoomPluginVersion.current, try LoomPluginVersion("1.9.0"))
    }

    func testUndeclaredHostsMayNotBeConnected() throws {
        let source = PluginSocketTests.source.replacingOccurrences(of: "socket.connect(\"room\", url, \"json\")", with: "socket.connect(\"room\", \"wss://evil.example.org/x\", \"json\")")
        XCTAssertNotEqual(source, PluginSocketTests.source)
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: source)), "a constant URL to an undeclared host is refused at install") { error in
            XCTAssertTrue(error.localizedDescription.contains("evil.example.org"), error.localizedDescription)
        }
        let h = try harness()
        h.view.handle("move", [.string("wss://evil.example.org/x")])
        pump { h.reason() == "undeclared" }
        XCTAssertEqual(h.state(), "closed")
        XCTAssertEqual(h.reason(), "undeclared")
        h.view.handle("move", [.string("ws://chat.example.com/x")])
        pump { h.reason() == "invalidURL" }
        XCTAssertEqual(h.reason(), "invalidURL")
        XCTAssertEqual(h.transport.connections.count, 1, "only the declared wss URL ever reached the transport")
        h.view.handle("move", [.string("")])
        pump { h.state() == "idle" }
        XCTAssertEqual(h.state(), "idle", "an empty URL leaves the socket disconnected")
    }

    func testGrantIsCheckedAndJournaled() throws {
        let h = try harness(grants: [])
        pump { h.reason() == "denied" }
        XCTAssertEqual(h.state(), "closed")
        XCTAssertEqual(h.reason(), "denied")
        XCTAssertTrue(h.transport.connections.isEmpty)
        XCTAssertTrue(h.registry.journal("org.example.chat").contains { !$0.allowed && $0.operation == "socket.connect" && $0.permission == "socket:chat.example.com" })
        try h.runtime.grantFromSettings("socket:chat.example.com", record: XCTUnwrap(h.registry.record("org.example.chat")))
        pump { h.state() == "connecting" }
        XCTAssertEqual(h.transport.connections.count, 1, "granting the host restarts the source and connects")
        XCTAssertTrue(h.registry.journal("org.example.chat").contains { $0.allowed && $0.operation == "socket.connect" })
    }

    func testDeliversTextJSONAndBinaryInOrder() throws {
        let h = try harness()
        XCTAssertEqual(h.state(), "connecting")
        let connection = try XCTUnwrap(h.transport.connections.first)
        XCTAssertEqual(connection.url.absoluteString, "wss://chat.example.com/room?id=7")
        connection.events(.opened)
        XCTAssertEqual(h.state(), "open")
        connection.events(.received(.text(#"{"from": "ann", "text": "hi", "n": [1, 2.5]}"#)))
        connection.events(.received(.binary(Data([0, 1, 2, 255]))))
        connection.events(.received(.text("not json")))
        pump { h.room()["received"]?.asInt == 3 }
        guard case let .list(messages)? = h.room()["messages"] else { return XCTFail("messages") }
        XCTAssertEqual(messages.count, 3)
        func field(_ index: Int, _ key: String) -> Value? {
            guard case let .record(fields) = messages[index] else { return nil }
            return fields[key]
        }
        XCTAssertEqual(field(0, "kind"), .string("json"))
        XCTAssertEqual(field(0, "value"), .record(["from": .string("ann"), "text": .string("hi"), "n": .list([.int(1), .double(2.5)])]))
        XCTAssertEqual(field(0, "seq"), .int(1))
        XCTAssertEqual(field(1, "kind"), .string("binary"))
        XCTAssertEqual(field(1, "base64"), .string("AAEC/w=="))
        XCTAssertEqual(field(2, "kind"), .string("invalid"))
        XCTAssertEqual(field(2, "text"), .string("not json"))
        XCTAssertEqual(h.room()["last"], messages[2])
    }

    func testKeepsOnlyRecentMessages() throws {
        let h = try harness()
        let connection = try XCTUnwrap(h.transport.connections.first)
        connection.events(.opened)
        for index in 0..<40 { connection.events(.received(.text("{\"i\": \(index)}"))) }
        pump { h.room()["received"]?.asInt == 40 }
        guard case let .list(messages)? = h.room()["messages"], case let .record(first)? = messages.first else { return XCTFail("messages") }
        XCTAssertEqual(messages.count, LoomPluginSocketLimits.keptMessages)
        XCTAssertEqual(first["seq"], .int(9))
    }

    func testOversizedAndFloodingServersAreCutOffAndRetried() throws {
        let h = try harness(retryDelay: 30)
        var connection = try XCTUnwrap(h.transport.connections.first)
        connection.events(.opened)
        connection.events(.received(.text(String(repeating: "a", count: LoomPluginSocketLimits.incomingBytes + 1))))
        XCTAssertEqual(h.state(), "connecting")
        XCTAssertEqual(h.reason(), "tooLarge")
        XCTAssertEqual(connection.closedWith, 1009)
        XCTAssertEqual(h.room()["attempt"]?.asInt, 1)
        XCTAssertGreaterThan(h.room()["retryIn"]?.asInt ?? 0, 0)

        let flood = try harness(retryDelay: 30)
        connection = try XCTUnwrap(flood.transport.connections.first)
        connection.events(.opened)
        for index in 0...LoomPluginSocketLimits.receivesPerSecond { connection.events(.received(.text("\(index)"))) }
        XCTAssertEqual(flood.reason(), "flood")
        XCTAssertEqual(connection.closedWith, 1008)
        connection.events(.received(.text("late")))
        pump(seconds: 0.3) { false }
        XCTAssertLessThanOrEqual(flood.room()["received"]?.asInt ?? 0, LoomPluginSocketLimits.receivesPerSecond, "nothing arrives after the cut")
    }

    func testSendEncodesAndLimitsOutgoingMessages() throws {
        let h = try harness()
        let connection = try XCTUnwrap(h.transport.connections.first)
        h.view.handle("say", [.string("before open")])
        pump { h.view.runtime.value(of: "sent") != .null }
        XCTAssertEqual(h.view.runtime.value(of: "sent"), .bool(false), "nothing is sent before the socket opens")
        connection.events(.opened)
        h.view.handle("say", [.string("hi")])
        pump { h.view.runtime.value(of: "sent") == .bool(true) }
        XCTAssertEqual(connection.sent, [.text(#"{"text":"hi"}"#)])
        h.view.handle("post", [.string("plain")])
        XCTAssertEqual(connection.sent.last, .text("plain"))
        XCTAssertNil(LoomPluginSocket.frame(.string(String(repeating: "x", count: LoomPluginSocketLimits.outgoingBytes + 1))))
        XCTAssertNil(LoomPluginSocket.frame(.null))
        XCTAssertNil(LoomPluginSocket.frame(.string("")))
        for index in 0..<60 { h.view.handle("post", [.string("m\(index)")]) }
        XCTAssertEqual(connection.sent.count, LoomPluginSocketLimits.sendsPerSecond, "sends beyond the per-second budget are dropped")
    }

    func testReconnectsWithBackoffUnlessTheServerSaysStop() throws {
        XCTAssertEqual((1...8).map { LoomPluginSocketLimits.backoff(attempt: $0, jitter: 0) }, [1, 2, 4, 8, 16, 32, 60, 60])
        XCTAssertEqual(LoomPluginSocketLimits.backoff(attempt: 3, jitter: 5), 5)
        XCTAssertEqual(LoomPluginSocketLimits.backoff(attempt: 0, jitter: -1), 1)

        let h = try harness()
        let first = try XCTUnwrap(h.transport.connections.first)
        first.events(.opened)
        first.events(.closed(code: 1006, reason: "network"))
        XCTAssertEqual(h.state(), "connecting")
        XCTAssertEqual(h.reason(), "network")
        XCTAssertEqual(h.room()["attempt"]?.asInt, 1)
        pump { h.transport.connections.count == 2 }
        XCTAssertEqual(h.transport.connections.count, 2, "reconnects after the backoff")
        let second = h.transport.connections[1]
        second.events(.closed(code: 1006, reason: "network"))
        XCTAssertEqual(h.room()["attempt"]?.asInt, 2, "consecutive failures raise the attempt")
        pump { h.transport.connections.count == 3 }
        let third = h.transport.connections[2]
        third.events(.opened)
        XCTAssertEqual(h.state(), "open")
        third.events(.closed(code: 4001, reason: "server"))
        XCTAssertEqual(h.state(), "closed")
        XCTAssertEqual(h.reason(), "server")
        XCTAssertEqual(h.room()["code"]?.asInt, 4001)
        pump(seconds: 0.3) { h.transport.connections.count > 3 }
        XCTAssertEqual(h.transport.connections.count, 3, "a 4000-4999 close ends the socket")
        XCTAssertEqual(h.runtime.sockets.count(plugin: "org.example.chat"), 0)
    }

    func testPluginCloseAndViewDetachCloseTheSocket() throws {
        let h = try harness()
        let connection = try XCTUnwrap(h.transport.connections.first)
        connection.events(.opened)
        XCTAssertEqual(h.runtime.sockets.count(plugin: "org.example.chat"), 1)
        h.view.handle("leave")
        XCTAssertEqual(h.state(), "closed")
        XCTAssertEqual(h.reason(), "plugin")
        XCTAssertEqual(connection.closedWith, 1000)
        XCTAssertEqual(h.runtime.sockets.count(plugin: "org.example.chat"), 0)

        let open = try harness()
        let live = try XCTUnwrap(open.transport.connections.first)
        live.events(.opened)
        open.session.cancel()
        XCTAssertEqual(live.closedWith, 1001, "closing the view closes its socket")
        XCTAssertEqual(open.runtime.sockets.count(plugin: "org.example.chat"), 0)
    }

    func testAtMostTwoSocketsPerPlugin() throws {
        let source = """
        import socket
        state context = [:]
        state a = [:] from socket.connect("a", "wss://chat.example.com/a")
        state b = [:] from socket.connect("b", "wss://chat.example.com/b")
        state c = [:] from socket.connect("c", "wss://chat.example.com/c")
        state d = [:] from socket.connect("a", "wss://chat.example.com/d")
        Text("x")
        """
        let h = try harness(source: source)
        func reason(_ slot: String) -> String? {
            guard case let .record(fields)? = h.view.runtime.value(of: slot) else { return nil }
            return fields["reason"]?.asString
        }
        pump { reason("d") != nil }
        XCTAssertEqual(h.transport.connections.count, LoomPluginSocketLimits.perPlugin)
        XCTAssertEqual(Set([reason("c"), reason("d")]), Set(["limit", "duplicateName"]))
    }

    func testBackgroundClosesAndForegroundReconnects() throws {
        let h = try harness()
        let connection = try XCTUnwrap(h.transport.connections.first)
        connection.events(.opened)
        h.runtime.setBackgroundSuspended(true)
        XCTAssertEqual(h.state(), "closed")
        XCTAssertEqual(h.reason(), "background")
        XCTAssertEqual(connection.closedWith, 1001)
        h.runtime.setBackgroundSuspended(false)
        XCTAssertEqual(h.state(), "connecting")
        XCTAssertEqual(h.transport.connections.count, 2)
    }

    func testWithoutATransportTheSocketIsUnsupported() throws {
        let h = try harness(transport: nil)
        pump { h.reason() == "unsupported" }
        XCTAssertEqual(h.state(), "closed")
        XCTAssertEqual(h.reason(), "unsupported")
        XCTAssertEqual(h.runtime.sockets.count(plugin: "org.example.chat"), 0)
    }

    func testBackgroundEntriesCannotUseSockets() throws {
        var manifest: JSON = [
            "format": 1, "id": "org.example.chat", "name": "Chat", "version": "1.0.0", "author": "Tests",
            "minimumEngineVersion": "1.9.0", "documents": ["main": "documents/main.loom"],
            "permissions": [["id": "socket:chat.example.com", "required": false, "reason": "Chat"]],
            "extensions": [["id": "tick", "point": "timer", "interval": 60, "document": "main", "title": "Tick"]]
        ]
        manifest["permissions"] = [["id": "socket:chat.example.com", "required": false, "reason": "Chat"]]
        let files = ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys),
                     "documents/main.loom": Data(PluginSocketTests.source.utf8)]
        XCTAssertThrowsError(try LoomPluginPackage(files: files), "background documents can't hold sockets")
    }

    func testInstallReviewTreatsSocketHostsAsDestinations() throws {
        XCTAssertEqual(LoomPluginReview.destinations(["socket:chat.example.com", "network:api.example.com", "network:chat.example.com", "store"]),
                       ["api.example.com", "chat.example.com"])
        let package = try LoomPluginPackage(files: files(grants: ["socket:chat.example.com", "messages.read"]))
        var review: LoomPluginReview?
        LoomPluginReview.analyze(package) { review = $0 }
        pump { review != nil }
        let assessment = try XCTUnwrap(review).assessment(for: ["socket:chat.example.com", "messages.read"])
        XCTAssertTrue(assessment.findings.contains(.init(.critical, "MessagesNetwork", ["chat.example.com"])), "\(assessment.findings)")
        XCTAssertFalse(try XCTUnwrap(review).unused.contains("socket:chat.example.com"))
    }
    func testBotLongPollEndpointsWaitLongerAndNeedTheNewEngine() throws {
        let bot: JSON = ["username": "terminal_farm_game", "origin": "https://app9248632448.tgcloud.ai", "key": "00112233445566778899aabbccddeeff", "longPoll": ["live", "inbox"]]
        let grants = ["bot.call"]
        let source = "import bot\nstate context = [:]\nText(\"x\")"
        let package = try LoomPluginPackage(files: files(grants: grants, source: source, bot: bot))
        let manifest = package.manifest
        XCTAssertEqual(manifest.bot?.longPoll, ["live", "inbox"])
        XCTAssertEqual(try LoomPluginBot.request(manifest: manifest, name: .string("live"), input: nil).get().timeout, LoomPluginBot.longPollTimeout)
        XCTAssertEqual(try LoomPluginBot.request(manifest: manifest, name: .string("hello"), input: nil).get().timeout, LoomPluginBot.timeout)
        XCTAssertEqual(LoomPluginBot.longPollTimeout, 30)
        let decoded = try JSONDecoder().decode(LoomPluginManifest.self, from: JSONEncoder().encode(manifest))
        XCTAssertEqual(decoded.bot?.longPoll, ["live", "inbox"], "longPoll survives the installed index")
        for refused: [String] in [[], ["9lives"], ["a", "a"], ["a", "b", "c", "d", "e"]] {
            XCTAssertThrowsError(try LoomPluginPackage(files: files(grants: grants, source: source, bot: bot.merging(["longPoll": refused]) { $1 })), "\(refused)")
        }
        XCTAssertThrowsError(try LoomPluginEngine.check(LoomPluginPackage(files: files(grants: grants, engine: "1.8.0", source: source, bot: bot)))) { error in
            XCTAssertTrue(error.localizedDescription.contains("bot.longPoll (1.9.0)"), error.localizedDescription)
        }
        var plain = bot
        plain["longPoll"] = nil
        XCTAssertNoThrow(try LoomPluginEngine.check(LoomPluginPackage(files: files(grants: grants, engine: "1.4.0", source: source, bot: plain))))
    }
    func testRealtimeDocsExamplesCompile() throws {
        let docs = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("docs/loom/plugins/realtime.md")
        let text = try String(contentsOf: docs, encoding: .utf8)
        let blocks = text.components(separatedBy: "```loom\n").dropFirst().map { $0.components(separatedBy: "\n```")[0] }
        XCTAssertEqual(blocks.count, 4)
        let bot: JSON = ["username": "farm_game_bot", "origin": "https://app9248632448.tgcloud.ai", "key": "00112233445566778899aabbccddeeff", "longPoll": ["live"]]
        for block in blocks where block.contains("state context") {
            let grants = block.contains("import bot") ? ["bot.call"] : ["socket:chat.example.com", "socket:play.example.com"]
            XCTAssertNoThrow(try LoomPluginEngine.check(LoomPluginPackage(files: files(grants: grants, source: block, bot: block.contains("import bot") ? bot : nil))), block)
        }
    }
    func testPresenceExampleFollowsEveryMessageAndThrottlesSends() throws {
        let docs = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("docs/loom/plugins/realtime.md")
        let text = try String(contentsOf: docs, encoding: .utf8)
        let source = try XCTUnwrap(text.components(separatedBy: "```loom\n").dropFirst().map { $0.components(separatedBy: "\n```")[0] }.first { $0.contains("\"presence\"") })
        let h = try harness(grants: ["socket:play.example.com"], manifestGrants: ["socket:play.example.com"], source: source)
        let connection = try XCTUnwrap(h.transport.connections.first)
        XCTAssertEqual(connection.url.host, "play.example.com")
        connection.events(.opened)
        connection.events(.received(.text(#"{"type": "players", "players": [{"id": 1, "name": "Ann", "x": 1, "z": 2}]}"#)))
        connection.events(.received(.text(#"{"type": "players", "players": [{"id": 1, "name": "Ann", "x": 3, "z": 2}, {"id": 2, "name": "Bo", "x": 0, "z": 0}]}"#)))
        pump { h.view.runtime.value(of: "players")?.asList?.count == 2 }
        XCTAssertEqual(h.view.runtime.value(of: "players")?.asList?.count, 2)
        for step in 0..<5 { h.view.handle("move", [.int(step), .int(1)]) }
        pump { connection.sent.count == 1 }
        pump(seconds: 0.2) { false }
        XCTAssertEqual(connection.sent, [.text(#"{"type":"at","x":4,"z":1}"#)], "five moves within 100 ms send one position, the newest")
    }
}
