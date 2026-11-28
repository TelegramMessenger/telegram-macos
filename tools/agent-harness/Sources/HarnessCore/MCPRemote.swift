import CryptoKit
import Foundation

public protocol MCPConnection: AnyObject {
    var isRunning: Bool { get }
    var lastError: String { get }
    func start(timeout: TimeInterval) throws
    func stop()
    func tools(timeout: TimeInterval) throws -> [MacMCPTool]
    func call(tool: String, arguments: [String: Any], timeout: TimeInterval) throws -> (text: String, isError: Bool)
}

extension MCPConnection {
    func start() throws {
        try start(timeout: 60)
    }

    func tools() throws -> [MacMCPTool] {
        try tools(timeout: 30)
    }

    func call(tool: String, arguments: [String: Any]) throws -> (text: String, isError: Bool) {
        try call(tool: tool, arguments: arguments, timeout: 300)
    }
}

enum MCPResults {
    static func tools(_ result: [String: Any]) -> [MacMCPTool] {
        return (result["tools"] as? [[String: Any]] ?? []).compactMap { tool in
            guard let name = tool["name"] as? String else { return nil }
            let annotations = tool["annotations"] as? [String: Any] ?? [:]
            return MacMCPTool(name: name, description: tool["description"] as? String ?? "", inputSchema: tool["inputSchema"] as? [String: Any] ?? ["type": "object"], readOnly: annotations["readOnlyHint"] as? Bool ?? MacMCPTool.looksSafe(name))
        }
    }

    static func call(_ result: [String: Any]) -> (text: String, isError: Bool) {
        let content = result["content"] as? [[String: Any]] ?? []
        var parts = content.map { item -> String in
            if let text = item["text"] as? String {
                return text
            }
            if let resource = item["resource"] as? [String: Any], let text = resource["text"] as? String {
                return text
            }
            if let type = item["type"] as? String {
                return "[\(type) content]"
            }
            return ""
        }.filter { !$0.isEmpty }
        if parts.isEmpty, let structured = result["structuredContent"], let data = try? JSONSerialization.data(withJSONObject: structured, options: [.sortedKeys]) {
            parts = [String(decoding: data, as: UTF8.self)]
        }
        return (parts.joined(separator: "\n"), result["isError"] as? Bool ?? false)
    }
}

public struct MCPHTTPResponse {
    public let status: Int
    public let headers: [String: String]
    public let body: Data

    public func header(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
}

public enum MCPHTTP {
    public static var send: (URLRequest) throws -> MCPHTTPResponse = { request in
        let semaphore = DispatchSemaphore(value: 0)
        var outcome: Result<MCPHTTPResponse, Error> = .failure(HarnessFailure("no response"))
        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            if let error {
                outcome = .failure(HarnessFailure(error.localizedDescription))
            } else if let http = response as? HTTPURLResponse {
                var headers: [String: String] = [:]
                for (key, value) in http.allHeaderFields {
                    headers["\(key)"] = "\(value)"
                }
                outcome = .success(MCPHTTPResponse(status: http.statusCode, headers: headers, body: data ?? Data()))
            }
            semaphore.signal()
        }
        task.resume()
        if semaphore.wait(timeout: .now() + request.timeoutInterval + 5) == .timedOut {
            task.cancel()
            throw HarnessFailure("\(request.url?.host ?? "the server") didn't answer in time")
        }
        return try outcome.get()
    }

    static func json(_ response: MCPHTTPResponse) -> [String: Any]? {
        return (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any]
    }

    static func get(_ url: URL, timeout: TimeInterval = 15) -> [String: Any]? {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let response = try? send(request), response.status == 200 else {
            return nil
        }
        return json(response)
    }

    static func form(_ values: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return Data(values.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.value)" }.joined(separator: "&").utf8)
    }
}

public struct MCPOAuthTokens: Codable, Equatable {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresAt: Date?
    public var tokenEndpoint: String
    public var clientId: String
    public var clientSecret: String?
    public var resource: String

    public var isExpired: Bool {
        guard let expiresAt else { return false }
        return expiresAt.timeIntervalSinceNow < 60
    }
}

public final class MCPTokenStore {
    private let read: () throws -> String?
    private let write: (String?) throws -> Void
    private let keepUnreadable: (String) -> Void
    private let lock = NSLock()
    private var cache: [String: MCPOAuthTokens]?

    public convenience init(secrets: SecretStore?) {
        self.init(read: { try secrets?.get(.mcp) }, write: { value in
            if let value {
                try secrets?.set(.mcp, value: value)
            } else {
                try secrets?.remove(.mcp)
            }
        }, keepUnreadable: { text in
            try? secrets?.set(account: MCPTokenStore.unreadableAccount, value: text)
        })
    }

    init(read: @escaping () throws -> String?, write: @escaping (String?) throws -> Void, keepUnreadable: @escaping (String) -> Void = { _ in }) {
        self.read = read
        self.write = write
        self.keepUnreadable = keepUnreadable
    }

    private var unsaved: [String: MCPOAuthTokens?] = [:]
    static let unreadableAccount = "mcp-unreadable"

    private func loadLocked() throws -> [String: MCPOAuthTokens] {
        if let cache {
            return cache
        }
        guard let text = try read() else {
            cache = [:]
            return [:]
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let loaded = try? decoder.decode([String: MCPOAuthTokens].self, from: Data(text.utf8)) else {
            keepUnreadable(text)
            cache = [:]
            return [:]
        }
        cache = loaded
        return loaded
    }

    public func get(_ id: String) -> MCPOAuthTokens? {
        lock.lock()
        defer { lock.unlock() }
        if let pending = unsaved[id] {
            return pending
        }
        return (try? loadLocked())?[id]
    }

    public func set(_ id: String, _ tokens: MCPOAuthTokens?) {
        lock.lock()
        defer { lock.unlock() }
        guard var all = try? loadLocked() else {
            unsaved[id] = .some(tokens)
            return
        }
        for (pending, value) in unsaved {
            all[pending] = value
        }
        all[id] = tokens
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        do {
            try write(all.isEmpty ? nil : String(decoding: try encoder.encode(all), as: UTF8.self))
            cache = all
            unsaved.removeAll()
        } catch {
            unsaved[id] = .some(tokens)
        }
    }
}

public struct MCPAuthorizationServer {
    public let authorizationEndpoint: URL
    public let tokenEndpoint: URL
    public let registrationEndpoint: URL?
    public let resource: String
    public let scopes: [String]
}

public enum MCPOAuth {
    public static let callbackPath = "/callback"
    public static let clientName = "Dictator"

    static func parameter(_ name: String, in header: String) -> String? {
        guard let range = header.range(of: "\(name)=\"([^\"]*)\"", options: .regularExpression) else {
            return nil
        }
        let match = String(header[range])
        return String(match.dropFirst(name.count + 2).dropLast())
    }

    static func wellKnown(_ base: URL, _ name: String, suffix: Bool) -> URL? {
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            return nil
        }
        let path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.path = "/.well-known/\(name)" + (suffix && !path.isEmpty ? "/" + path : "")
        components.query = nil
        return components.url
    }

    public static func discover(server: URL, challenge: String?) throws -> MCPAuthorizationServer {
        var metadata: [String: Any]?
        if let link = challenge.flatMap({ parameter("resource_metadata", in: $0) }).flatMap(URL.init(string:)) {
            metadata = MCPHTTP.get(link)
        }
        if metadata == nil {
            metadata = [wellKnown(server, "oauth-protected-resource", suffix: true), wellKnown(server, "oauth-protected-resource", suffix: false)].compactMap { $0 }.lazy.compactMap { MCPHTTP.get($0) }.first
        }
        let issuer = (metadata?["authorization_servers"] as? [String])?.first.flatMap(URL.init(string:)) ?? URL(string: "/", relativeTo: server)!.absoluteURL
        let candidates = [
            wellKnown(issuer, "oauth-authorization-server", suffix: true),
            wellKnown(issuer, "openid-configuration", suffix: true),
            issuer.appendingPathComponent(".well-known/openid-configuration"),
            wellKnown(issuer, "oauth-authorization-server", suffix: false),
            wellKnown(issuer, "openid-configuration", suffix: false)
        ].compactMap { $0 }
        var seen = Set<URL>()
        var authorization: [String: Any]?
        for candidate in candidates where seen.insert(candidate).inserted {
            if let object = MCPHTTP.get(candidate), object["authorization_endpoint"] is String, object["token_endpoint"] is String {
                authorization = object
                break
            }
        }
        guard let authorization, let authorize = (authorization["authorization_endpoint"] as? String).flatMap(URL.init(string:)), let token = (authorization["token_endpoint"] as? String).flatMap(URL.init(string:)) else {
            throw HarnessFailure("\(server.host ?? "this server") doesn't say how to sign in")
        }
        let challenged = challenge.flatMap { parameter("scope", in: $0) }?.split(separator: " ").map(String.init)
        let scopes = challenged ?? (metadata?["scopes_supported"] as? [String] ?? [])
        return MCPAuthorizationServer(authorizationEndpoint: authorize, tokenEndpoint: token, registrationEndpoint: (authorization["registration_endpoint"] as? String).flatMap(URL.init(string:)), resource: metadata?["resource"] as? String ?? server.absoluteString, scopes: scopes)
    }

    static func register(_ server: MCPAuthorizationServer, redirectURI: String, name: String) throws -> (id: String, secret: String?) {
        guard let endpoint = server.registrationEndpoint else {
            throw HarnessFailure("\(name) doesn't let new apps sign in on their own yet, so it can't be connected with one click")
        }
        var request = URLRequest(url: endpoint, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var body: [String: Any] = ["client_name": clientName, "redirect_uris": [redirectURI], "grant_types": ["authorization_code", "refresh_token"], "response_types": ["code"], "token_endpoint_auth_method": "none", "application_type": "native"]
        if !server.scopes.isEmpty {
            body["scope"] = server.scopes.joined(separator: " ")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let response = try MCPHTTP.send(request)
        if response.status == 403 {
            throw HarnessFailure("\(name) only lets apps it has approved sign in this way, and Dictator isn't one of them yet") //TODOLANG
        }
        guard (200 ..< 300).contains(response.status), let object = MCPHTTP.json(response), let id = object["client_id"] as? String else {
            throw HarnessFailure("\(name) refused to register Dictator (HTTP \(response.status)): \(String(decoding: response.body.prefix(200), as: UTF8.self))")
        }
        return (id, object["client_secret"] as? String)
    }

    static func verifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URL(Data(bytes))
    }

    static func challenge(_ verifier: String) -> String {
        return base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func base64URL(_ data: Data) -> String {
        return data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    public static func authorizationURL(_ server: MCPAuthorizationServer, clientId: String, redirectURI: String, verifier: String, state: String) -> URL? {
        guard var components = URLComponents(url: server.authorizationEndpoint, resolvingAgainstBaseURL: false) else {
            return nil
        }
        var items = components.queryItems ?? []
        items += [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "code_challenge", value: challenge(verifier)),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "resource", value: server.resource)
        ]
        if !server.scopes.isEmpty {
            items.append(URLQueryItem(name: "scope", value: server.scopes.joined(separator: " ")))
        }
        components.queryItems = items
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }

    static func exchange(endpoint: URL, values: [String: String], clientId: String, clientSecret: String?, resource: String, previousRefresh: String? = nil) throws -> MCPOAuthTokens {
        var request = URLRequest(url: endpoint, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var form = values
        form["client_id"] = clientId
        form["resource"] = resource
        if let clientSecret {
            form["client_secret"] = clientSecret
        }
        request.httpBody = MCPHTTP.form(form)
        let response = try MCPHTTP.send(request)
        guard response.status == 200, let object = MCPHTTP.json(response), let access = object["access_token"] as? String else {
            let detail = MCPHTTP.json(response).flatMap { ($0["error_description"] ?? $0["error"]) as? String } ?? "HTTP \(response.status)"
            throw MCPOAuthRefusal(code: MCPHTTP.json(response)?["error"] as? String, detail: detail)
        }
        let lifetime = (object["expires_in"] as? NSNumber)?.doubleValue
        return MCPOAuthTokens(accessToken: access, refreshToken: object["refresh_token"] as? String ?? previousRefresh, expiresAt: lifetime.map { Date().addingTimeInterval($0) }, tokenEndpoint: endpoint.absoluteString, clientId: clientId, clientSecret: clientSecret, resource: resource)
    }

    public static func refresh(_ tokens: MCPOAuthTokens) throws -> MCPOAuthTokens {
        guard let refresh = tokens.refreshToken, let endpoint = URL(string: tokens.tokenEndpoint) else {
            throw HarnessFailure("the sign-in expired")
        }
        return try exchange(endpoint: endpoint, values: ["grant_type": "refresh_token", "refresh_token": refresh], clientId: tokens.clientId, clientSecret: tokens.clientSecret, resource: tokens.resource, previousRefresh: refresh)
    }

    public static func signIn(server url: URL, name: String, challenge: String?, openURL: (URL) -> Void, timeout: TimeInterval = 300, cancelled: @escaping () -> Bool = { false }) throws -> MCPOAuthTokens {
        let server = try discover(server: url, challenge: challenge)
        let loopback = try ChatGPTLoopback(preferredPort: nil, path: callbackPath, product: name)
        let client = try register(server, redirectURI: loopback.redirectURI, name: name)
        let verifier = verifier()
        let state = verifier.prefix(16).description
        guard let link = authorizationURL(server, clientId: client.id, redirectURI: loopback.redirectURI, verifier: verifier, state: state) else {
            throw HarnessFailure("couldn't build the sign-in link for \(name)")
        }
        openURL(link)
        guard let query = loopback.waitForCallback(timeout: timeout, cancelled: cancelled) else {
            throw HarnessFailure(cancelled() ? "sign-in cancelled" : "the \(name) sign-in wasn't finished in the browser")
        }
        guard query["state"] == state else {
            throw HarnessFailure("the \(name) sign-in came back for a different request")
        }
        if let error = query["error"] {
            throw HarnessFailure("\(name) said no: \(query["error_description"] ?? error)")
        }
        guard let code = query["code"] else {
            throw HarnessFailure("the \(name) sign-in came back without a code")
        }
        return try exchange(endpoint: server.tokenEndpoint, values: ["grant_type": "authorization_code", "code": code, "redirect_uri": loopback.redirectURI, "code_verifier": verifier], clientId: client.id, clientSecret: client.secret, resource: server.resource)
    }
}

public struct MCPOAuthRefusal: Error, CustomStringConvertible {
    public let code: String?
    public let detail: String
    public var description: String { "sign-in failed: \(detail)" }
}

public struct MCPSignInNeeded: Error, CustomStringConvertible {
    public let challenge: String?
    public var description: String { "sign in to connect" }
}

public final class MCPHTTPClient: MCPConnection {
    public static let protocolVersion = "2025-06-18"

    private let url: URL
    private let token: (_ refresh: Bool, _ rejected: String?) throws -> String?
    private let lock = NSLock()
    private var session: String?
    private var negotiated = MCPHTTPClient.protocolVersion
    private var nextId = 1
    private var started = false
    private var error = ""

    public init(url: URL, token: @escaping (_ refresh: Bool, _ rejected: String?) throws -> String?) {
        self.url = url
        self.token = token
    }

    public var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return started
    }

    public var lastError: String {
        lock.lock()
        defer { lock.unlock() }
        return error
    }

    public func start(timeout: TimeInterval) throws {
        lock.lock()
        session = nil
        lock.unlock()
        let result = try request("initialize", ["protocolVersion": MCPHTTPClient.protocolVersion, "capabilities": [:], "clientInfo": ["name": "teleharness", "version": "1.0"]], timeout: timeout, retry: false)
        lock.lock()
        negotiated = result["protocolVersion"] as? String ?? MCPHTTPClient.protocolVersion
        started = true
        lock.unlock()
        _ = try? post(["jsonrpc": "2.0", "method": "notifications/initialized"], timeout: 15, refresh: false).response
    }

    public func stop() {
        lock.lock()
        let current = session
        started = false
        session = nil
        lock.unlock()
        guard let current else { return }
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.httpMethod = "DELETE"
        request.setValue(current, forHTTPHeaderField: "Mcp-Session-Id")
        DispatchQueue.global().async { _ = try? MCPHTTP.send(request) }
    }

    public func tools(timeout: TimeInterval) throws -> [MacMCPTool] {
        var tools: [MacMCPTool] = []
        var cursor: String?
        var seen = Set<String>()
        var pages = 0
        repeat {
            let result = try request("tools/list", cursor.map { ["cursor": $0] } ?? [:], timeout: timeout, retry: true)
            tools += MCPResults.tools(result)
            cursor = result["nextCursor"] as? String
            pages += 1
            if let next = cursor, !seen.insert(next).inserted {
                break
            }
        } while cursor != nil && tools.count < 500 && pages < 50
        return tools
    }

    public func call(tool: String, arguments: [String: Any], timeout: TimeInterval) throws -> (text: String, isError: Bool) {
        return MCPResults.call(try request("tools/call", ["name": tool, "arguments": arguments], timeout: timeout, retry: true))
    }

    private func request(_ method: String, _ params: [String: Any], timeout: TimeInterval, retry: Bool) throws -> [String: Any] {
        lock.lock()
        let id = nextId
        nextId += 1
        lock.unlock()
        let message: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method, "params": params]
        let first = try post(message, timeout: timeout, refresh: false)
        var response = first.response
        if response.status == 401 {
            response = try post(message, timeout: timeout, refresh: true, rejected: first.bearer ?? "").response
            if response.status == 401 {
                throw MCPSignInNeeded(challenge: response.header("WWW-Authenticate"))
            }
        }
        if response.status == 404, retry, method != "initialize" {
            try start(timeout: 30)
            return try request(method, params, timeout: timeout, retry: false)
        }
        guard (200 ..< 300).contains(response.status) else {
            let detail = String(decoding: response.body.prefix(300), as: UTF8.self)
            remember("HTTP \(response.status) \(detail)")
            throw HarnessFailure("\(url.host ?? "the server") answered HTTP \(response.status)\(detail.isEmpty ? "" : ": \(detail)")")
        }
        if method == "initialize", let session = response.header("Mcp-Session-Id") {
            lock.lock()
            self.session = session
            lock.unlock()
        }
        guard let reply = MCPHTTPClient.reply(to: id, in: response) else {
            throw HarnessFailure("\(url.host ?? "the server") sent no answer to \(method)")
        }
        if let error = reply["error"] as? [String: Any] {
            throw HarnessFailure(error["message"] as? String ?? "the server returned an error")
        }
        return reply["result"] as? [String: Any] ?? [:]
    }

    private func post(_ message: [String: Any], timeout: TimeInterval, refresh: Bool, rejected: String? = nil) throws -> (response: MCPHTTPResponse, bearer: String?) {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        lock.lock()
        let session = self.session
        let version = negotiated
        let initialized = started
        lock.unlock()
        if let session {
            request.setValue(session, forHTTPHeaderField: "Mcp-Session-Id")
        }
        if initialized {
            request.setValue(version, forHTTPHeaderField: "MCP-Protocol-Version")
        }
        let bearer = try token(refresh, rejected)
        if let bearer {
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: message)
        return (try MCPHTTP.send(request), bearer)
    }

    private func remember(_ text: String) {
        lock.lock()
        error = text
        lock.unlock()
    }

    static func reply(to id: Int, in response: MCPHTTPResponse) -> [String: Any]? {
        let matches: (Any) -> [String: Any]? = { value in
            if let object = value as? [String: Any], (object["id"] as? NSNumber)?.intValue == id {
                return object
            }
            return (value as? [[String: Any]])?.first { ($0["id"] as? NSNumber)?.intValue == id }
        }
        if (response.header("Content-Type") ?? "").contains("text/event-stream") {
            let text = String(decoding: response.body, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
            for event in text.components(separatedBy: "\n\n") {
                let data = event.split(separator: "\n").filter { $0.hasPrefix("data:") }.map { $0.dropFirst(5).trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
                if let value = try? JSONSerialization.jsonObject(with: Data(data.utf8)), let found = matches(value) {
                    return found
                }
            }
            return nil
        }
        return (try? JSONSerialization.jsonObject(with: response.body)).flatMap(matches)
    }
}

public struct RemoteMCPApp: Equatable {
    public let id: String
    public let name: String
    public let url: String
    public let summary: String

    public var server: MacMCPServer {
        return MacMCPServer(id: id, name: name, command: "", args: [], url: url, setupHint: summary)
    }

    public static let moved: [String: String] = ["https://mcp.figma.com/mcp": "figma"]

    public static func migrated(_ server: MacMCPServer) -> MacMCPServer? {
        guard let url = server.url, let id = moved[url], server.id == id, let app = catalog.first(where: { $0.id == id }), app.url != url else {
            return nil
        }
        var server = server
        server.url = app.url
        server.setupHint = app.summary
        return server
    }

    public static let catalog: [RemoteMCPApp] = [
        RemoteMCPApp(id: "notion", name: "Notion", url: "https://mcp.notion.com/mcp", summary: "Search, read and write pages and databases."),
        RemoteMCPApp(id: "linear", name: "Linear", url: "https://mcp.linear.app/mcp", summary: "Issues, projects and cycles."),
        RemoteMCPApp(id: "todoist", name: "Todoist", url: "https://ai.todoist.net/mcp", summary: "Tasks, projects and due dates."),
        RemoteMCPApp(id: "airtable", name: "Airtable", url: "https://mcp.airtable.com/mcp", summary: "Bases, tables and records."),
        RemoteMCPApp(id: "monday", name: "monday.com", url: "https://mcp.monday.com/mcp", summary: "Boards, items and updates."),
        RemoteMCPApp(id: "atlassian", name: "Jira and Confluence", url: "https://mcp.atlassian.com/v1/mcp", summary: "Jira issues and Confluence pages."),
        RemoteMCPApp(id: "granola", name: "Granola", url: "https://mcp.granola.ai/mcp", summary: "Your meeting notes and transcripts."),
        RemoteMCPApp(id: "canva", name: "Canva", url: "https://mcp.canva.com/mcp", summary: "Find, create and export designs."),
        RemoteMCPApp(id: "figma", name: "Figma", url: "http://127.0.0.1:3845/mcp", summary: "Read design files, frames and variables from the Figma desktop app. In a design file, switch to Dev Mode and turn on Connect to AI agent (needs a Dev or Full seat), then connect here."), //TODOLANG
        RemoteMCPApp(id: "intercom", name: "Intercom", url: "https://mcp.intercom.com/mcp", summary: "Conversations and customers."),
        RemoteMCPApp(id: "stripe", name: "Stripe", url: "https://mcp.stripe.com", summary: "Payments, customers and invoices."),
        RemoteMCPApp(id: "paypal", name: "PayPal", url: "https://mcp.paypal.com/mcp", summary: "Invoices, orders and transactions."),
        RemoteMCPApp(id: "vercel", name: "Vercel", url: "https://mcp.vercel.com", summary: "Projects, deployments and logs."),
        RemoteMCPApp(id: "supabase", name: "Supabase", url: "https://mcp.supabase.com/mcp", summary: "Projects, databases and SQL."),
        RemoteMCPApp(id: "sentry", name: "Sentry", url: "https://mcp.sentry.dev/mcp", summary: "Errors, issues and releases."),
        RemoteMCPApp(id: "cloudflare", name: "Cloudflare", url: "https://mcp.cloudflare.com/mcp", summary: "Workers, DNS and account settings."),
        RemoteMCPApp(id: "webflow", name: "Webflow", url: "https://mcp.webflow.com/mcp", summary: "Sites, pages and CMS collections."),
        RemoteMCPApp(id: "huggingface", name: "Hugging Face", url: "https://huggingface.co/mcp", summary: "Search models, datasets and Spaces.")
    ]
}
