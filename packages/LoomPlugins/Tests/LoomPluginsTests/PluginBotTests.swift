import AppKit
import LoomAssetServer
import LoomAssetWire
import LoomCore
@_spi(LoomTools) import LoomUI
import XCTest
@testable import LoomPlugins

final class PluginBotTests: XCTestCase {
    private typealias JSON = [String: Any]
    private let key = "00112233445566778899aabbccddeeff"
    private let bot: JSON = ["username": "terminal_farm_game", "origin": "https://app9248632448.tgcloud.ai", "key": "00112233445566778899aabbccddeeff"]

    private let source = """
    import bot
    state context = [:]
    state answer = nil
    state failure = nil
    on hello() {
        failure = nil
        try { answer = await bot.call("hello", ["x": 1]) } catch err { failure = err }
    }
    Text("Farm")
    """

    private func files(bot: JSON?, grants: [String] = ["bot.call"], source: String? = nil) throws -> [String: Data] {
        try pluginFixtureFiles(id: "org.example.farm", name: "Farm", source: source ?? self.source, version: "2.7.0",
                               permissions: pluginFixturePermissions(grants, reason: "Play with other players"), bot: bot)
    }

    private func manifest(bot: JSON?, grants: [String] = ["bot.call"]) throws -> LoomPluginManifest {
        let manifest = try JSONDecoder().decode(LoomPluginManifest.self, from: try XCTUnwrap(files(bot: bot, grants: grants, source: "Text(\"x\")")["plugin.json"]))
        try manifest.validate(engine: .current)
        return manifest
    }

    private func pump(until condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: 5)
        while !condition(), Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) }
    }

    private static func parse(_ data: Data) throws -> LoomAssetValue {
        try LoomAssetJSONParser.parse(data, limits: .pluginMetadata, requiresRecord: false, uniqueKeys: true)
    }

    private func session(grants: Set<String>, transport: LoomPluginBotTransport?) throws -> (LoomPluginRegistry, LoomView) {
        _ = NSApplication.shared
        let package = try LoomPluginPackage(files: files(bot: bot))
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-plugin-bot-"))
        try registry.install(registry.prepare(package), consent: grants)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        runtime.botTransport = transport
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first)
        let session = try runtime.open(item, context: .settings)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 240, height: 120)))
        addTeardownBlock { _ = runtime; session.cancel() }
        return (registry, view)
    }

    private func failureType(_ view: LoomView) -> String? {
        guard case let .record(fields)? = view.runtime.value(of: "failure") else { return nil }
        return fields["type"]?.asString
    }

    func testManifestValidatesTheBot() throws {
        let valid = try manifest(bot: bot)
        XCTAssertEqual(valid.bot?.mention, "@terminal_farm_game")
        let decoded = try JSONDecoder().decode(LoomPluginManifest.self, from: JSONEncoder().encode(valid))
        XCTAssertEqual(decoded.bot, valid.bot, "the bot survives the installed index")
        XCTAssertTrue(LoomPluginManifest.Bot.validUsername("Farm_2008"))
        for username in ["1farm", "abc", "farm_", "farm-game", "@farm", String(repeating: "a", count: 33)] {
            XCTAssertThrowsError(try manifest(bot: bot.merging(["username": username]) { $1 }), username)
        }
        for origin in ["https://app9248632448.tgcloud.ai/", "http://app1.tgcloud.ai", "https://example.com", "https://app.tgcloud.ai",
                       "https://appx1.tgcloud.ai", "https://app1.tgcloud.ai.example.com", "https://app123456789012345678901.tgcloud.ai"] {
            XCTAssertThrowsError(try manifest(bot: bot.merging(["origin": origin]) { $1 }), origin)
        }
        for key in [String(repeating: "a", count: 31), String(repeating: "a", count: 129), String(repeating: "g", count: 32)] {
            XCTAssertThrowsError(try manifest(bot: bot.merging(["key": key]) { $1 }), key)
        }
        XCTAssertThrowsError(try manifest(bot: bot, grants: []), "a bot needs the bot.call permission")
        XCTAssertThrowsError(try manifest(bot: nil), "bot.call needs a bot")
    }

    func testDocumentsNeedABotAndTheGrant() throws {
        XCTAssertNoThrow(try LoomPluginPackage(files: files(bot: bot)))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(bot: nil, grants: [])), "bot.call without a bot is refused")
        let (registry, view) = try session(grants: [], transport: nil)
        XCTAssertTrue(view.handle("hello"))
        pump { view.runtime.value(of: "failure") != .null }
        XCTAssertEqual(failureType(view), "DENIED")
        XCTAssertEqual(view.runtime.value(of: "answer"), .null)
        XCTAssertTrue(registry.journal("org.example.farm").contains { !$0.allowed && $0.operation == "bot.call" })

        let (_, grantedView) = try session(grants: ["bot.call"], transport: nil)
        XCTAssertTrue(grantedView.handle("hello"))
        pump { grantedView.runtime.value(of: "failure") != .null }
        XCTAssertEqual(failureType(grantedView), "NETWORK")
    }

    func testSigningVectors() throws {
        let jefe = Array("Jefe".utf8), message = Array("what do ya want for nothing?".utf8)
        XCTAssertEqual(LoomPluginBot.hex(LoomPluginBot.portableHMACSHA256(key: jefe, message: message)),
                       "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843")
        XCTAssertEqual(LoomPluginBot.hex(LoomPluginBot.hmacSHA256(key: jefe, message: message)),
                       "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843")
        let long = [UInt8](repeating: 0xaa, count: 131), text = Array("Test Using Larger Than Block-Size Key - Hash Key First".utf8)
        XCTAssertEqual(LoomPluginBot.hex(LoomPluginBot.portableHMACSHA256(key: long, message: text)),
                       "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54")
        XCTAssertEqual(LoomPluginBot.signature(key: key, name: "hello", timestamp: 1765100000, payload: #"{"x":1}"#),
                       "114dc472fd7ae23a7cbc7b31b722f4b6f8c9bdbea77f267b98b03737b004551b",
                       "HMAC-SHA256 keyed with the manifest's key text over name, ts and payload joined by newlines")
    }

    func testRequestCarriesTheSignedBodyAndTheTelegramSignIn() throws {
        let request = try LoomPluginBot.request(manifest: manifest(bot: bot), name: .string("hello"), input: .record(["x": .int(1)])).get()
        XCTAssertEqual(request.payload, #"{"x":1}"#)
        let initData = "query_id=AA&auth_date=1&hash=abc"
        let http = try XCTUnwrap(LoomPluginBot.urlRequest(request, initData: initData, timestamp: 1765100000))
        XCTAssertEqual(http.httpMethod, "POST")
        XCTAssertEqual(http.url?.absoluteString, "https://app9248632448.tgcloud.ai/api/hello")
        XCTAssertEqual(http.value(forHTTPHeaderField: "Authorization"), "TMA cXVlcnlfaWQ9QUEmYXV0aF9kYXRlPTEmaGFzaD1hYmM=")
        XCTAssertEqual(http.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(http.httpBody)) as? JSON)
        XCTAssertEqual(body["payload"] as? String, #"{"x":1}"#)
        XCTAssertEqual(body["ts"] as? Int, 1765100000)
        XCTAssertEqual(body["plugin"] as? String, "org.example.farm")
        XCTAssertEqual(body["version"] as? String, "2.7.0")
        XCTAssertEqual(body["sig"] as? String, "114dc472fd7ae23a7cbc7b31b722f4b6f8c9bdbea77f267b98b03737b004551b")
        XCTAssertNil(body["key"])
    }

    func testRequestLimits() throws {
        let manifest = try manifest(bot: bot)
        func failure(_ name: Value?, _ input: Value?) -> String? {
            guard case let .failure(failure) = LoomPluginBot.request(manifest: manifest, name: name, input: input) else { return nil }
            return failure.kind.rawValue
        }
        XCTAssertNil(failure(.string("_hello2"), nil))
        XCTAssertNil(failure(.string(String(repeating: "a", count: 64)), .record([:])))
        XCTAssertEqual(failure(.string(String(repeating: "a", count: 65)), nil), "INVALID")
        XCTAssertEqual(failure(.string("ping/../x"), nil), "INVALID")
        XCTAssertEqual(failure(nil, nil), "INVALID")
        XCTAssertEqual(failure(.string("ping"), .list([])), "INVALID")
        XCTAssertEqual(failure(.string("ping"), .record(["value": .double(.nan)])), "INVALID")
        XCTAssertEqual(failure(.string("ping"), .record(["text": .string(String(repeating: "x", count: 64 << 10))])), "LIMIT")
        let noBot = try self.manifest(bot: nil, grants: [])
        guard case let .failure(denied) = LoomPluginBot.request(manifest: noBot, name: .string("ping"), input: nil) else { return XCTFail() }
        XCTAssertEqual(denied.kind, .denied)
    }

    func testLimiterCapsConcurrencyAndRate() {
        var limiter = LoomPluginBotLimiter()
        for index in 0..<4 { XCTAssertNil(limiter.admit("a", now: Double(index) * 0.01)) }
        XCTAssertEqual(limiter.admit("a", now: 0.1)?.kind, .limit, "a fifth call waits for one of four to finish")
        XCTAssertNil(limiter.admit("b", now: 0.1), "each plugin has its own budget")
        limiter.finish("a")
        XCTAssertNil(limiter.admit("a", now: 0.2))
        for index in 0..<4 { limiter.finish("a"); _ = index }
        var started = 5
        while started < 20 {
            XCTAssertNil(limiter.admit("a", now: 1))
            limiter.finish("a")
            started += 1
        }
        XCTAssertEqual(limiter.admit("a", now: 2)?.kind, .limit, "at most 20 calls in 10 seconds")
        XCTAssertNil(limiter.admit("a", now: 10.5))
    }

    func testEnvelopeParsing() {
        func parsed(_ text: String) -> Result<LoomAssetValue, Error> { Result { try Self.parse(Data(text.utf8)) } }
        func failureKind(_ text: String, status: Int) -> String? {
            if case let .failure(failure) = LoomPluginBot.envelope(parsed(text), status: status) { return failure.kind.rawValue }
            return nil
        }
        XCTAssertEqual(try LoomPluginBot.envelope(parsed(#"{"ok": true, "result": {"n": [1, 2.5, "x", null, false]}}"#), status: 200).get(),
                       .record(["n": .list([.int(1), .double(2.5), .string("x"), .null, .bool(false)])]))
        XCTAssertEqual(try LoomPluginBot.envelope(parsed(#"{"ok": true}"#), status: 200).get(), .null)
        XCTAssertEqual(LoomPluginBot.envelope(parsed(#"{"ok": false, "description": "Not ripe", "error_code": 400, "error_type": "ENDPOINT_ERROR", "parameters": {"plot": 3}}"#), status: 400),
                       .failure(.init(.endpoint, "Not ripe", parameters: .record(["plot": .int(3)]))))
        if case let .failure(failure) = LoomPluginBot.envelope(parsed(#"{"ok": false, "description": "Bad init data", "error_code": 401, "error_type": "UNAUTHORIZED"}"#), status: 401) {
            XCTAssertEqual(failure.kind, .unauthorized)
            XCTAssertEqual(failure.value, .record(["type": .string("UNAUTHORIZED"), "message": .string("Bad init data"), "parameters": .record([:])]))
        } else { XCTFail() }
        for (body, status, expected) in [
            (#"{"ok": false, "error_code": 401}"#, 200, "UNAUTHORIZED"), ("<html>", 401, "UNAUTHORIZED"),
            ("[1]", 502, "NETWORK"), (#"{"ok": "yes"}"#, 200, "NETWORK")
        ] {
            XCTAssertEqual(failureKind(body, status: status), expected, body)
        }
    }

    func testInitDataComesFromTheWebAppFragment() {
        let url = "https://app9248632448.tgcloud.ai/#tgWebAppData=query_id%3DAA%26user%3D%257B%2522id%2522%253A1%257D%26auth_date%3D1%26signature%3Dx%26hash%3Dabc&tgWebAppVersion=8.0&tgWebAppPlatform=macos"
        XCTAssertEqual(LoomPluginBot.initData(fromWebAppURL: url), "query_id=AA&user=%7B%22id%22%3A1%7D&auth_date=1&signature=x&hash=abc")
        XCTAssertNil(LoomPluginBot.initData(fromWebAppURL: "https://app1.tgcloud.ai/"))
        XCTAssertNil(LoomPluginBot.initData(fromWebAppURL: "https://app1.tgcloud.ai/#tgWebAppVersion=8.0"))
        XCTAssertNil(LoomPluginBot.initData(fromWebAppURL: "https://app1.tgcloud.ai/#tgWebAppData=user%3D1"), "init data without auth_date and hash is refused")
    }
}
