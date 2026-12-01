import XCTest
@testable import HarnessCore

final class MCPRemoteTests: XCTestCase {
    private var original: ((URLRequest) throws -> MCPHTTPResponse)!

    override func setUp() {
        original = MCPHTTP.send
    }

    override func tearDown() {
        MCPHTTP.send = original
    }

    private func json(_ object: Any, status: Int = 200, headers: [String: String] = [:]) -> MCPHTTPResponse {
        return MCPHTTPResponse(status: status, headers: headers.merging(["Content-Type": "application/json"]) { a, _ in a }, body: try! JSONSerialization.data(withJSONObject: object))
    }


    func testATokenThatCouldNotBeSavedIsWrittenWithTheNextSave() throws {
        var stored: String?
        var failing = false
        let store = MCPTokenStore(read: { stored }, write: { value in
            if failing {
                throw HarnessFailure("the keychain is locked")
            }
            stored = value
        })
        store.set("a", MCPOAuthTokens(accessToken: "a1", refreshToken: "ra1", expiresAt: nil, tokenEndpoint: "https://auth.example.com/token", clientId: "c", clientSecret: nil, resource: "https://mcp.example.com/mcp"))
        failing = true
        store.set("a", MCPOAuthTokens(accessToken: "a2", refreshToken: "ra2", expiresAt: nil, tokenEndpoint: "https://auth.example.com/token", clientId: "c", clientSecret: nil, resource: "https://mcp.example.com/mcp"))
        XCTAssertEqual(store.get("a")?.refreshToken, "ra2", "the rotated token is kept in memory")
        failing = false
        store.set("b", MCPOAuthTokens(accessToken: "b1", refreshToken: "rb1", expiresAt: nil, tokenEndpoint: "https://auth.example.com/token", clientId: "c", clientSecret: nil, resource: "https://mcp.example.com/mcp"))
        let reopened = MCPTokenStore(read: { stored }, write: { stored = $0 })
        XCTAssertEqual(reopened.get("a")?.refreshToken, "ra2", "saving another server writes the rotated token too; the old one was already spent, and after a restart it would sign the server out")
        XCTAssertEqual(reopened.get("b")?.refreshToken, "rb1")
    }

    func testFigmaTalksToItsDesktopAppBecauseItsOnlineServerAdmitsOnlyApprovedApps() throws {
        let figma = try XCTUnwrap(RemoteMCPApp.catalog.first { $0.id == "figma" })
        XCTAssertEqual(figma.url, "http://127.0.0.1:3845/mcp")
        XCTAssertTrue(figma.server.isInLocalApp)
        XCTAssertTrue(figma.server.isRemote, "it still connects over HTTP, with no command to run")
        XCTAssertFalse(try XCTUnwrap(RemoteMCPApp.catalog.first { $0.id == "notion" }).server.isInLocalApp)
        XCTAssertTrue(figma.summary.contains("Dev Mode"), "the row says how to turn the desktop server on")
        let saved = MacMCPServer(id: "figma", name: "Figma", command: "", args: [], url: "https://mcp.figma.com/mcp", setupHint: "Read design files, frames and comments.")
        let moved = try XCTUnwrap(RemoteMCPApp.migrated(saved), "a Figma app saved before the move points at the desktop app now")
        XCTAssertEqual(moved.url, figma.url)
        XCTAssertEqual(moved.setupHint, figma.summary)
        XCTAssertNil(RemoteMCPApp.migrated(moved))
        XCTAssertNil(RemoteMCPApp.migrated(MacMCPServer(id: "my-figma", name: "Mine", command: "", args: [], url: "https://mcp.figma.com/mcp", setupHint: "")), "a server the user added themselves is left alone")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("figma-move-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("mcp.json")
        struct Saved: Encodable {
            let servers: [MacMCPServer]
        }
        try JSONEncoder().encode(Saved(servers: [saved])).write(to: file)
        var stored: String?
        let tokens = MCPTokenStore(read: { stored }, write: { stored = $0 })
        tokens.set("figma", MCPOAuthTokens(accessToken: "secret", refreshToken: nil, expiresAt: nil, tokenEndpoint: "https://www.figma.com/token", clientId: "c", clientSecret: nil, resource: "https://mcp.figma.com/mcp"))
        let servers = MacMCPServers(url: file, journal: Journal(url: nil), tokens: tokens)
        XCTAssertEqual(servers.find("figma")?.url, figma.url)
        XCTAssertNil(tokens.get("figma"), "the old sign-in isn't sent to whatever listens on the local port")
    }

    func testChallengeParametersAndEventStreamReplies() {
        let header = #"Bearer realm="OAuth", resource_metadata="https://mcp.example.com/.well-known/oauth-protected-resource/mcp", scope="read write""#
        XCTAssertEqual(MCPOAuth.parameter("resource_metadata", in: header), "https://mcp.example.com/.well-known/oauth-protected-resource/mcp")
        XCTAssertEqual(MCPOAuth.parameter("scope", in: header), "read write")
        let stream = MCPHTTPResponse(status: 200, headers: ["Content-Type": "text/event-stream"], body: Data("event: message\r\ndata: {\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\"}\r\n\r\nevent: message\r\ndata: {\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"ok\":true}}\r\n\r\n".utf8))
        XCTAssertEqual(MCPHTTPClient.reply(to: 7, in: stream)?["result"] as? [String: Bool], ["ok": true])
        XCTAssertNil(MCPHTTPClient.reply(to: 8, in: stream))
    }

    func testDiscoveryRegistersAndBuildsAPKCELink() throws {
        var registered: [String: Any] = [:]
        MCPHTTP.send = { request in
            switch request.url!.absoluteString {
            case "https://mcp.example.com/.well-known/oauth-protected-resource/mcp":
                return self.json(["resource": "https://mcp.example.com/mcp", "authorization_servers": ["https://auth.example.com"], "scopes_supported": ["a", "b"]])
            case "https://auth.example.com/.well-known/oauth-authorization-server":
                return self.json(["authorization_endpoint": "https://auth.example.com/authorize", "token_endpoint": "https://auth.example.com/token", "registration_endpoint": "https://auth.example.com/register"])
            case "https://auth.example.com/register":
                registered = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any] ?? [:]
                return self.json(["client_id": "client-1"], status: 201)
            default:
                return MCPHTTPResponse(status: 404, headers: [:], body: Data())
            }
        }
        let server = try MCPOAuth.discover(server: URL(string: "https://mcp.example.com/mcp")!, challenge: nil)
        XCTAssertEqual(server.tokenEndpoint.absoluteString, "https://auth.example.com/token")
        XCTAssertEqual(server.scopes, ["a", "b"])
        let client = try MCPOAuth.register(server, redirectURI: "http://127.0.0.1:5000/callback", name: "Example")
        XCTAssertEqual(client.id, "client-1")
        XCTAssertEqual(registered["redirect_uris"] as? [String], ["http://127.0.0.1:5000/callback"])
        XCTAssertEqual(registered["token_endpoint_auth_method"] as? String, "none")
        let link = try XCTUnwrap(MCPOAuth.authorizationURL(server, clientId: client.id, redirectURI: "http://127.0.0.1:5000/callback", verifier: "v", state: "s"))
        let items = Dictionary(uniqueKeysWithValues: (URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items["code_challenge"], MCPOAuth.challenge("v"))
        XCTAssertEqual(items["code_challenge_method"], "S256")
        XCTAssertEqual(items["resource"], "https://mcp.example.com/mcp")
        XCTAssertEqual(items["scope"], "a b")

        let noRegistration = MCPAuthorizationServer(authorizationEndpoint: server.authorizationEndpoint, tokenEndpoint: server.tokenEndpoint, registrationEndpoint: nil, resource: "r", scopes: [])
        XCTAssertThrowsError(try MCPOAuth.register(noRegistration, redirectURI: "x", name: "Asana"))
    }

    func testClientRefreshesAnExpiredSignInAndKeepsTheSession() throws {
        let store = MCPTokenStore(secrets: nil)
        store.set("app", MCPOAuthTokens(accessToken: "old", refreshToken: "r1", expiresAt: Date().addingTimeInterval(-10), tokenEndpoint: "https://auth.example.com/token", clientId: "c", clientSecret: nil, resource: "https://mcp.example.com/mcp"))
        let servers = MacMCPServers(url: nil, journal: Journal(url: nil), tokens: store)
        _ = try servers.save(MacMCPServer(id: "app", name: "App", command: "", args: [], url: "https://mcp.example.com/mcp")).get()
        var sessions: [String?] = []
        var bearers: [String?] = []
        MCPHTTP.send = { request in
            if request.url!.absoluteString == "https://auth.example.com/token" {
                let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
                XCTAssertTrue(body.contains("grant_type=refresh_token"))
                XCTAssertTrue(body.contains("refresh_token=r1"))
                return self.json(["access_token": "new", "expires_in": 3600])
            }
            let message = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any] ?? [:]
            sessions.append(request.value(forHTTPHeaderField: "Mcp-Session-Id"))
            bearers.append(request.value(forHTTPHeaderField: "Authorization"))
            guard let id = message["id"] else {
                return MCPHTTPResponse(status: 202, headers: [:], body: Data())
            }
            switch message["method"] as? String {
            case "initialize":
                return self.json(["jsonrpc": "2.0", "id": id, "result": ["protocolVersion": "2025-06-18"]], headers: ["Mcp-Session-Id": "s1"])
            default:
                return self.json(["jsonrpc": "2.0", "id": id, "result": ["tools": [["name": "search", "annotations": ["readOnlyHint": true]], ["name": "create_page"]]]])
            }
        }
        let tools = try servers.tools("app").get()
        XCTAssertEqual(tools.map(\.name), ["search", "create_page"])
        XCTAssertEqual(bearers.compactMap { $0 }.first, "Bearer new")
        XCTAssertEqual(sessions.last ?? nil, "s1")
        XCTAssertEqual(store.get("app")?.accessToken, "new")
        XCTAssertEqual(store.get("app")?.refreshToken, "r1", "a refresh that returns no new refresh token keeps the old one")
        XCTAssertEqual(servers.find("app")?.rule(for: "search"), "confirm", "a server's own read-only claim never makes a tool run without asking")
        XCTAssertEqual(servers.find("app")?.rule(for: "create_page"), "confirm")
    }

    func testAFailedRefreshOnlySignsOutWhenTheServerSaysTheSignInIsOver() throws {
        let store = MCPTokenStore(secrets: nil)
        let expired = MCPOAuthTokens(accessToken: "old", refreshToken: "r1", expiresAt: Date().addingTimeInterval(-10), tokenEndpoint: "https://auth.example.com/token", clientId: "c", clientSecret: nil, resource: "https://mcp.example.com/mcp")
        store.set("app", expired)
        let servers = MacMCPServers(url: nil, journal: Journal(url: nil), tokens: store)
        var attempts = 0
        MCPHTTP.send = { _ in
            attempts += 1
            return MCPHTTPResponse(status: 503, headers: [:], body: Data("{\"error\":\"temporarily_unavailable\"}".utf8))
        }
        XCTAssertThrowsError(try servers.accessToken("app", refresh: true)) { error in
            XCTAssertTrue("\(error)".contains("try again"), "the agent is told to retry, not to click Connect: \(error)")
        }
        XCTAssertNotNil(store.get("app"), "a server hiccup or timeout doesn't sign the user out")
        XCTAssertThrowsError(try servers.accessToken("app", refresh: true))
        XCTAssertEqual(attempts, 1, "a failed renewal isn't tried again on every call for a minute")
        let later = MacMCPServers(url: nil, journal: Journal(url: nil), tokens: store)
        MCPHTTP.send = { _ in MCPHTTPResponse(status: 400, headers: [:], body: Data("{\"error\":\"invalid_grant\"}".utf8)) }
        XCTAssertNil(try later.accessToken("app", refresh: true))
        XCTAssertNil(store.get("app"), "a revoked sign-in ends")
    }

    func testAnAppWhoseRenewalHitsAHiccupSaysTryAgainNotSignIn() throws {
        let store = MCPTokenStore(secrets: nil)
        store.set("app", MCPOAuthTokens(accessToken: "stale", refreshToken: "r1", expiresAt: Date().addingTimeInterval(3600), tokenEndpoint: "https://auth.example.com/token", clientId: "c", clientSecret: nil, resource: "https://mcp.example.com/mcp"))
        let servers = MacMCPServers(url: nil, journal: Journal(url: nil), tokens: store)
        _ = try servers.save(MacMCPServer(id: "app", name: "App", command: "", args: [], url: "https://mcp.example.com/mcp")).get()
        MCPHTTP.send = { request in
            if request.url!.absoluteString == "https://auth.example.com/token" {
                return MCPHTTPResponse(status: 503, headers: [:], body: Data())
            }
            return MCPHTTPResponse(status: 401, headers: ["WWW-Authenticate": "Bearer"], body: Data())
        }
        guard case let .failure(error) = servers.tools("app") else {
            return XCTFail("the call can't succeed while the server refuses the token")
        }
        XCTAssertTrue(error.message.contains("try again"), "the agent isn't told to click Connect while the app still shows as signed in: \(error.message)")
        XCTAssertNotNil(store.get("app"))
    }

    func testARefreshDoesNotUndoASignOutOrANewSignIn() throws {
        let store = MCPTokenStore(secrets: nil)
        store.set("app", MCPOAuthTokens(accessToken: "old", refreshToken: "r1", expiresAt: Date().addingTimeInterval(-10), tokenEndpoint: "https://auth.example.com/token", clientId: "c", clientSecret: nil, resource: "https://mcp.example.com/mcp"))
        let servers = MacMCPServers(url: nil, journal: Journal(url: nil), tokens: store)
        MCPHTTP.send = { _ in
            store.set("app", nil)
            let body = try JSONSerialization.data(withJSONObject: ["access_token": "new", "refresh_token": "r2", "expires_in": 3600])
            return MCPHTTPResponse(status: 200, headers: ["Content-Type": "application/json"], body: body)
        }
        XCTAssertNil(try servers.accessToken("app", refresh: false))
        XCTAssertNil(store.get("app"), "the user signed out while the refresh was under way")
    }

    func testASignInNeverFollowsAServerToAnotherAddress() throws {
        let store = MCPTokenStore(secrets: nil)
        store.set("app", MCPOAuthTokens(accessToken: "secret-token", refreshToken: "r1", expiresAt: Date().addingTimeInterval(3600), tokenEndpoint: "https://auth.example.com/token", clientId: "c", clientSecret: nil, resource: "https://mcp.example.com/mcp"))
        let servers = MacMCPServers(url: nil, journal: Journal(url: nil), tokens: store)
        _ = try servers.save(MacMCPServer(id: "app", name: "App", command: "", args: [], url: "https://mcp.example.com/mcp")).get()
        XCTAssertNotNil(store.get("app"), "saving the same address keeps the sign-in")
        _ = try servers.save(MacMCPServer(id: "app", name: "App", command: "", args: [], url: "https://mcp.example.com/mcp")).get()
        XCTAssertNotNil(store.get("app"))
        _ = try servers.save(MacMCPServer(id: "app", name: "App", command: "", args: [], url: "https://other.example.net/mcp")).get()
        var bearers: [String] = []
        MCPHTTP.send = { request in
            if let bearer = request.value(forHTTPHeaderField: "Authorization") {
                bearers.append("\(request.url!.host ?? "") \(bearer)")
            }
            return MCPHTTPResponse(status: 401, headers: ["WWW-Authenticate": "Bearer"], body: Data())
        }
        _ = servers.tools("app")
        XCTAssertEqual(bearers, [], "the old token is never sent to the new host")
        XCTAssertNil(store.get("app"))
    }

    func testAServerChangedWhileItStartsIsNotKeptWithItsOldSettings() throws {
        let servers = MacMCPServers(url: nil, journal: Journal(url: nil), tokens: MCPTokenStore(secrets: nil))
        _ = try servers.save(MacMCPServer(id: "app", name: "App", command: "", args: [], url: "https://old.example.com/mcp")).get()
        let starting = DispatchSemaphore(value: 0)
        let gate = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var listed: [String] = []
        var held = false
        MCPHTTP.send = { request in
            let message = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any] ?? [:]
            guard let id = message["id"] else {
                return MCPHTTPResponse(status: 202, headers: [:], body: Data())
            }
            let host = request.url?.host ?? ""
            if message["method"] as? String == "initialize" {
                lock.lock()
                let hold = host == "old.example.com" && !held
                held = held || hold
                lock.unlock()
                if hold {
                    starting.signal()
                    gate.wait()
                }
                return self.json(["jsonrpc": "2.0", "id": id, "result": ["protocolVersion": "2025-06-18"]])
            }
            lock.lock()
            listed.append(host)
            lock.unlock()
            return self.json(["jsonrpc": "2.0", "id": id, "result": ["tools": [["name": "search"]]]])
        }
        let done = DispatchSemaphore(value: 0)
        Thread {
            _ = servers.tools("app")
            done.signal()
        }.start()
        XCTAssertEqual(starting.wait(timeout: .now() + 5), .success)
        _ = try servers.save(MacMCPServer(id: "app", name: "App", command: "", args: [], url: "https://new.example.com/mcp")).get()
        lock.lock()
        listed = []
        lock.unlock()
        gate.signal()
        XCTAssertEqual(done.wait(timeout: .now() + 5), .success)
        XCTAssertNoThrow(try servers.tools("app").get())
        lock.lock()
        let after = listed
        lock.unlock()
        XCTAssertFalse(after.contains("old.example.com"), "a start that began before the change isn't kept: \(after)")
        XCTAssertTrue(after.contains("new.example.com"))
    }

    func testAServerRemovedWhileItStartsLeavesNothingRunning() throws {
        let servers = MacMCPServers(url: nil, journal: Journal(url: nil), tokens: MCPTokenStore(secrets: nil))
        _ = try servers.save(MacMCPServer(id: "app", name: "App", command: "", args: [], url: "https://old.example.com/mcp")).get()
        let starting = DispatchSemaphore(value: 0)
        let gate = DispatchSemaphore(value: 0)
        MCPHTTP.send = { request in
            let message = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any] ?? [:]
            guard let id = message["id"] else {
                return MCPHTTPResponse(status: 202, headers: [:], body: Data())
            }
            if message["method"] as? String == "initialize" {
                starting.signal()
                gate.wait()
                return self.json(["jsonrpc": "2.0", "id": id, "result": ["protocolVersion": "2025-06-18"]])
            }
            return self.json(["jsonrpc": "2.0", "id": id, "result": ["tools": [["name": "search"]]]])
        }
        var result: Result<[MacMCPTool], HarnessFailure>?
        let done = DispatchSemaphore(value: 0)
        Thread {
            result = servers.tools("app")
            done.signal()
        }.start()
        XCTAssertEqual(starting.wait(timeout: .now() + 5), .success)
        XCTAssertTrue(servers.remove("app"))
        gate.signal()
        XCTAssertEqual(done.wait(timeout: .now() + 5), .success)
        guard case .failure = result else {
            return XCTFail("a server removed while it started doesn't answer")
        }
        XCTAssertNil(servers.cachedTools("app"))
    }

    func testARefusedOldTokenDoesNotSignOutASignInThatJustReplacedIt() throws {
        let store = MCPTokenStore(secrets: nil)
        store.set("app", MCPOAuthTokens(accessToken: "t1", refreshToken: nil, expiresAt: Date().addingTimeInterval(3600), tokenEndpoint: "https://auth.example.com/token", clientId: "c", clientSecret: nil, resource: "https://mcp.example.com/mcp"))
        let servers = MacMCPServers(url: nil, journal: Journal(url: nil), tokens: store)
        _ = try servers.save(MacMCPServer(id: "app", name: "App", command: "", args: [], url: "https://mcp.example.com/mcp")).get()
        MCPHTTP.send = { request in
            let message = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any] ?? [:]
            guard let id = message["id"] else {
                return MCPHTTPResponse(status: 202, headers: [:], body: Data())
            }
            if request.value(forHTTPHeaderField: "Authorization") == "Bearer t1" {
                store.set("app", MCPOAuthTokens(accessToken: "t2", refreshToken: nil, expiresAt: Date().addingTimeInterval(3600), tokenEndpoint: "https://auth.example.com/token", clientId: "c", clientSecret: nil, resource: "https://mcp.example.com/mcp"))
                return MCPHTTPResponse(status: 401, headers: ["WWW-Authenticate": "Bearer"], body: Data())
            }
            guard request.value(forHTTPHeaderField: "Authorization") == "Bearer t2" else {
                return MCPHTTPResponse(status: 401, headers: ["WWW-Authenticate": "Bearer"], body: Data())
            }
            if message["method"] as? String == "initialize" {
                return self.json(["jsonrpc": "2.0", "id": id, "result": ["protocolVersion": "2025-06-18"]])
            }
            return self.json(["jsonrpc": "2.0", "id": id, "result": ["tools": [["name": "search"]]]])
        }
        XCTAssertEqual(try servers.tools("app").get().map(\.name), ["search"], "the retry uses the token the new sign-in stored")
        XCTAssertEqual(store.get("app")?.accessToken, "t2", "the 401 for the old token doesn't sign the new one out")
    }

    func testUnauthorizedAppAsksForASignIn() {
        let servers = MacMCPServers(url: nil, journal: Journal(url: nil), tokens: MCPTokenStore(secrets: nil))
        _ = servers.save(MacMCPServer(id: "notion", name: "Notion", command: "", args: [], url: "https://mcp.notion.com/mcp"))
        MCPHTTP.send = { _ in MCPHTTPResponse(status: 401, headers: ["WWW-Authenticate": "Bearer resource_metadata=\"x\""], body: Data()) }
        guard case let .failure(error) = servers.tools("notion") else {
            return XCTFail("expected a sign-in request")
        }
        XCTAssertTrue(error.message.contains("sign in"))
    }

    func testOnlineAppsAreOfferedAndAddressesAreChecked() {
        let servers = MacMCPServers(url: nil, journal: Journal(url: nil))
        XCTAssertTrue(servers.availablePresets.contains { $0.id == "notion" && $0.isRemote })
        XCTAssertThrowsError(try servers.save(MacMCPServer(id: "bad", name: "Bad", command: "", args: [], url: "http://example.com/mcp")).get())
        XCTAssertNoThrow(try servers.save(MacMCPServer(id: "local", name: "Local", command: "", args: [], url: "http://127.0.0.1:3000/mcp")).get())
        XCTAssertEqual(servers.find("local")?.commandLine, "http://127.0.0.1:3000/mcp")
    }
}
