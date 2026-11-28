import XCTest
@testable import HarnessCore

final class SecretVaultTests: XCTestCase {
    private var store: SecretStore!
    private var vault: SecretVault!

    override func setUp() {
        store = SecretStore(service: "org.telegram.agent-harness.tests.vault.\(getpid())")
        try? store.remove(.env)
        vault = SecretVault(store: store)
    }

    override func tearDown() {
        try? store.remove(.env)
    }

    func testAnUnreadableSecretsEntryIsNeverOverwrittenByTheNextSave() throws {
        try store.set(.env, value: "not json")
        XCTAssertThrowsError(try vault.set("NEW_TOKEN", value: "abc"), "saving over secrets it couldn't read would erase them")
        XCTAssertEqual(try store.get(.env), "not json")
        XCTAssertThrowsError(try vault.remove("NEW_TOKEN"))
        try store.remove(.env)
        try vault.set("NEW_TOKEN", value: "abc")
        XCTAssertEqual(vault.values, ["NEW_TOKEN": "abc"], "with nothing stored yet a save works")
    }

    func testNamesLookLikeEnvironmentVariables() {
        XCTAssertTrue(SecretVault.isValidName("GITHUB_TOKEN"))
        XCTAssertTrue(SecretVault.isValidName("_X1"))
        XCTAssertFalse(SecretVault.isValidName("github_token"))
        XCTAssertFalse(SecretVault.isValidName("1TOKEN"))
        XCTAssertFalse(SecretVault.isValidName("A-B"))
        XCTAssertFalse(SecretVault.isValidName(""))
        XCTAssertThrowsError(try vault.set("bad name", value: "x"))
    }

    func testValuesPersistInTheKeychainAndExportSafely() throws {
        try vault.set("API_KEY", value: "it's-secret-123")
        XCTAssertEqual(SecretVault(store: store).values, ["API_KEY": "it's-secret-123"])
        XCTAssertEqual(vault.envFile(), "export API_KEY='it'\\''s-secret-123'\n")
        try vault.remove("API_KEY")
        XCTAssertEqual(vault.names, [])
        XCTAssertEqual(vault.envFile(), "")
    }

    func testAgentCanRemoveAStoredSecret() throws {
        try vault.set("API_KEY", value: "secret-123")
        try vault.set("OTHER_KEY", value: "keep-me-1")
        let proxy = ProxyServer(config: .default, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil)
        proxy.tools.register("secrets", SecretToolHandler(secrets: vault, journal: Journal(url: nil)))
        let remove = { (name: String) -> String in
            let body = "{\"name\":\"\(name)\"}"
            return exchange("POST /harness/secrets/remove_secret HTTP/1.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)", serve: proxy.serve).body
        }
        let missing = remove("NOPE_1")
        XCTAssertTrue(missing.contains("no stored secret NOPE_1"), missing)
        let reply = remove("api_key")
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any])
        XCTAssertEqual(object["ok"] as? Bool, true, reply)
        XCTAssertEqual(object["env"] as? String, "export OTHER_KEY='keep-me-1'\n")
        XCTAssertEqual(vault.names, ["OTHER_KEY"])
    }

    func testSecretsSavedOutsideARequestReachTheVM() throws {
        var pushes = 0
        vault.onValuesChange = { pushes += 1 }
        try vault.set("GITHUB_TOKEN", value: "ghp_example_value")
        XCTAssertEqual(pushes, 1)
        try vault.remove("GITHUB_TOKEN")
        XCTAssertEqual(pushes, 2)
        XCTAssertTrue(GuestWidgets.server.contains("elif action == \"secrets\":"))
        XCTAssertTrue(GuestWidgets.server.contains("def store_secrets(params):"))
        XCTAssertTrue(GuestWidgets.server.contains("os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600"))
    }

    func testRequestWaitsForTheUser() throws {
        var asked: [String] = []
        vault.onRequest = { asked.append($0.name) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { [vault] in
            XCTAssertEqual(vault!.requests.map(\.name), ["BOT_TOKEN"])
            try? vault!.set("BOT_TOKEN", value: "123456:abcdef")
        }
        XCTAssertTrue(vault.request("BOT_TOKEN", reason: "for the weather bot", wait: 5))
        XCTAssertEqual(asked, ["BOT_TOKEN"])
        XCTAssertTrue(vault.requests.isEmpty)
        XCTAssertTrue(vault.request("BOT_TOKEN", reason: "", wait: 0))
    }

    func testDeclinedOrTimedOutRequests() {
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { [vault] in
            vault!.dismiss("NOPE")
        }
        XCTAssertFalse(vault.request("NOPE", reason: "", wait: 5))
        XCTAssertFalse(vault.request("LATER", reason: "", wait: 0.2))
        XCTAssertEqual(vault.requests.map(\.name), ["LATER"])
    }

    func testRedactsValuesBeforeTheyReachTheModel() throws {
        try vault.set("BOT_TOKEN", value: "123456:ab/cd\"ef")
        try vault.set("PIN", value: "1234")
        let raw = try JSONSerialization.data(withJSONObject: ["messages": [["content": "token is 123456:ab/cd\"ef and pin 1234"]]])
        let redacted = String(decoding: vault.redact(raw), as: UTF8.self)
        XCTAssertFalse(redacted.contains("123456:ab"))
        XCTAssertTrue(redacted.contains("[secret BOT_TOKEN]"))
        XCTAssertTrue(redacted.contains("1234"))
        XCTAssertNotNil(try JSONSerialization.jsonObject(with: Data(redacted.utf8)))
    }

    func testRedactingEveryModelRequestDoesNotReadTheKeychainEachTime() throws {
        try vault.set("API_TOKEN", value: "tok-0123456789")
        let reads = vault.storeReads
        let body = Data(String(repeating: "x", count: 200_000).utf8)
        for _ in 0 ..< 50 {
            XCTAssertEqual(vault.redact(body), body, "a body without secrets comes back as it is")
        }
        XCTAssertEqual(vault.storeReads, reads, "the values are kept in memory between requests")
        try vault.set("SECOND", value: "second-secret-value")
        XCTAssertEqual(String(decoding: vault.redact(Data("a second-secret-value b".utf8)), as: UTF8.self), "a [secret SECOND] b", "a newly saved secret is redacted at once")
        try vault.remove("SECOND")
        XCTAssertEqual(String(decoding: vault.redact(Data("a second-secret-value b".utf8)), as: UTF8.self), "a second-secret-value b")
    }

    func testAJSONEscapedSecretIsRedactedToo() throws {
        try vault.set("PATH_SECRET", value: "a/b\"c-secret")
        let json = try JSONSerialization.data(withJSONObject: ["text": "use a/b\"c-secret now"])
        let redacted = String(decoding: vault.redact(json), as: UTF8.self)
        XCTAssertFalse(redacted.contains("c-secret"), redacted)
        XCTAssertTrue(redacted.contains("[secret PATH_SECRET]"), redacted)
    }

    func testProxyDeliversSecretsOnlyThroughTheEnvField() throws {
        try vault.set("OPENWEATHER_API_KEY", value: "weather-key-42")
        let proxy = ProxyServer(config: .default, llmKey: "k", agentAPIKey: "agent-key-0123456789", journal: Journal(url: nil), usageURL: nil, secrets: vault)
        let body = "{\"name\":\"openweather_api_key\",\"reason\":\"forecasts\"}"
        let reply = exchange("POST /harness/secrets/request_secret HTTP/1.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)", serve: proxy.serve)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(reply.body.utf8)) as? [String: Any])
        XCTAssertEqual(object["env"] as? String, "export OPENWEATHER_API_KEY='weather-key-42'\n")
        let result = try XCTUnwrap(object["result"] as? [String: Any])
        XCTAssertEqual(result["available"] as? Bool, true)
        XCTAssertFalse(String(data: try JSONSerialization.data(withJSONObject: result), encoding: .utf8)!.contains("weather-key-42"))
        let env = exchange("GET /harness/secrets.env HTTP/1.1\r\n\r\n", serve: proxy.serve)
        XCTAssertEqual(env.body, "export OPENWEATHER_API_KEY='weather-key-42'\n")
        let bad = "{\"name\":\"no spaces please\"}"
        XCTAssertTrue(exchange("POST /harness/secrets/request_secret HTTP/1.1\r\nContent-Length: \(bad.utf8.count)\r\n\r\n\(bad)", serve: proxy.serve).body.contains("\"ok\":false"))
    }
}
