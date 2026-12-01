import Foundation

public struct MacMCPServer: Codable, Equatable {
    public var id: String
    public var name: String
    public var command: String
    public var args: [String]
    public var url: String?
    public var env: [String: String]
    public var secrets: [String]
    public var enabled: Bool
    public var rules: [String: String]
    public var setupHint: String

    public init(id: String, name: String, command: String, args: [String], url: String? = nil, env: [String: String] = [:], secrets: [String] = [], enabled: Bool = true, rules: [String: String] = [:], setupHint: String = "") {
        self.id = id
        self.name = name
        self.command = command
        self.args = args
        self.url = url
        self.env = env
        self.secrets = secrets
        self.enabled = enabled
        self.rules = rules
        self.setupHint = setupHint
    }

    public func rule(for tool: String) -> String {
        return rules[tool] ?? "confirm"
    }

    public var isRemote: Bool {
        return url?.isEmpty == false
    }

    public var isInLocalApp: Bool {
        guard let url, let host = URL(string: url)?.host else {
            return false
        }
        return ["127.0.0.1", "localhost"].contains(host)
    }

    public var commandLine: String {
        if let url, !url.isEmpty {
            return url
        }
        return ([command] + args).map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " ")
    }
}

public struct MacMCPTool: Equatable {
    public let name: String
    public let description: String
    public let inputSchema: [String: Any]
    public var readOnly = false

    public static func == (lhs: MacMCPTool, rhs: MacMCPTool) -> Bool {
        return lhs.name == rhs.name && lhs.description == rhs.description
    }

    public var json: [String: Any] {
        return ["name": name, "description": description, "inputSchema": inputSchema]
    }

    static let safePattern = "^(Xcode)?(Get|List|LS|Glob|Grep|Read|Search|Find|Show|Describe|Fetch|Lookup|View|Inspect|Status|Documentation|RenderPreview|BuildProject|RunAllTests|RunSomeTests|Switch|OpenWorkspace|RefreshCodeIssues|StringCatalogRead|StringCatalogContext|LocalizationPlanner)|^(get|list|read|search|find|show|describe|fetch|lookup|view|inspect|status)(_|[A-Z]|$)"

    public static func looksSafe(_ name: String) -> Bool {
        return name.range(of: safePattern, options: .regularExpression) != nil
    }
}

public final class MCPStdioClient: MCPConnection {
    public static let protocolVersion = "2024-11-05"

    let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errors = Pipe()
    private let condition = NSCondition()
    private var responses: [Int: [String: Any]] = [:]
    private var awaiting: Set<Int> = []
    private var progressHandlers: [String: (ToolProgressUpdate) -> Void] = [:]
    private var nextId = 1
    private var buffer = Data()
    private var stderrTail = Data()
    private var serverError: String?
    private var heard = 0
    private var checkingAlive = false
    public private(set) var isRunning = false
    static var aliveTimeout: TimeInterval = 10

    var storedResponses: Int {
        condition.lock()
        defer { condition.unlock() }
        return responses.count
    }

    public init(command: String, args: [String], environment: [String: String]) {
        if command == MacControl.selfCommand, let executable = Bundle.main.executableURL {
            process.executableURL = executable
            process.arguments = args
        } else {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = [command] + args
        }
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
    }

    deinit {
        stop()
    }

    public func start(timeout: TimeInterval = 60) throws {
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
            }
            self?.received(data)
        }
        errors.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
            }
            self?.receivedError(data)
        }
        process.terminationHandler = { [weak self] _ in
            guard let self else { return }
            self.condition.lock()
            self.isRunning = false
            self.condition.broadcast()
            self.condition.unlock()
        }
        try process.run()
        condition.lock()
        isRunning = true
        condition.unlock()
        _ = try request("initialize", ["protocolVersion": MCPStdioClient.protocolVersion, "capabilities": [:], "clientInfo": ["name": "agent-harness", "version": "1.0"]], timeout: timeout)
        try send(["jsonrpc": "2.0", "method": "notifications/initialized"])
    }

    public func stop() {
        output.fileHandleForReading.readabilityHandler = nil
        errors.fileHandleForReading.readabilityHandler = nil
        if process.isRunning {
            process.terminate()
        }
        condition.lock()
        isRunning = false
        condition.broadcast()
        condition.unlock()
    }

    static func missingProgram(_ detail: String) -> String? {
        guard detail.hasPrefix("env: "), detail.contains("No such file or directory") else {
            return nil
        }
        let name = detail.dropFirst(5).prefix { $0 != ":" }
        return name.isEmpty ? nil : String(name)
    }

    static func explain(_ message: String) -> String {
        if message.contains("Xcode MCP access is disabled") || message.contains("no Xcode tool service could be reached") {
            return "Xcode isn't letting agents in yet. Open Xcode → Settings → Intelligence → Model Context Protocol and turn on Xcode Tools (or run sudo xcrun mcp-server enable in Terminal), keep Xcode open with your project, then press Connect." //TODOLANG
        }
        return "the server stopped: \(message.prefix(400))" //TODOLANG
    }

    static func installHint(_ program: String) -> String {
        switch program {
        case "npx", "node", "npm":
            return "\(program) isn't installed on this Mac. Install Node.js from https://nodejs.org (or run brew install node), then try again."
        case "uvx", "uv":
            return "\(program) isn't installed on this Mac. Install uv with brew install uv (or from https://docs.astral.sh/uv), then try again."
        default:
            return "\(program) isn't installed on this Mac or isn't on the PATH; install it, then try again."
        }
    }

    public var lastError: String {
        condition.lock()
        defer { condition.unlock() }
        return String(decoding: stderrTail, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func tools(timeout: TimeInterval = 30) throws -> [MacMCPTool] {
        return MCPResults.tools(try request("tools/list", [:], timeout: timeout))
    }

    public func call(tool: String, arguments: [String: Any], timeout: TimeInterval = 300) throws -> (text: String, isError: Bool) {
        var params: [String: Any] = ["name": tool, "arguments": arguments]
        guard let handler = MCPProgress.current else {
            return MCPResults.call(try request("tools/call", params, timeout: timeout))
        }
        let token = "teleharness-\(UUID().uuidString)"
        params["_meta"] = ["progressToken": token]
        condition.lock()
        progressHandlers[token] = handler
        condition.unlock()
        defer {
            condition.lock()
            progressHandlers.removeValue(forKey: token)
            condition.unlock()
        }
        return MCPResults.call(try request("tools/call", params, timeout: timeout))
    }

    private func send(_ message: [String: Any]) throws {
        var data = try JSONSerialization.data(withJSONObject: message)
        data.append(0x0a)
        try input.fileHandleForWriting.write(contentsOf: data)
    }

    private func request(_ method: String, _ params: [String: Any], timeout: TimeInterval) throws -> [String: Any] {
        condition.lock()
        let id = nextId
        nextId += 1
        awaiting.insert(id)
        condition.unlock()
        defer {
            condition.lock()
            awaiting.remove(id)
            responses.removeValue(forKey: id)
            condition.unlock()
        }
        try send(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
        let deadline = Date().addingTimeInterval(timeout)
        condition.lock()
        defer { condition.unlock() }
        while responses[id] == nil {
            guard isRunning else {
                let detail = String(decoding: stderrTail, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if let missing = MCPStdioClient.missingProgram(detail) {
                    throw HarnessFailure(MCPStdioClient.installHint(missing))
                }
                if let serverError {
                    throw HarnessFailure(MCPStdioClient.explain(serverError))
                }
                throw HarnessFailure(detail.isEmpty ? "the server exited" : "the server exited: \(detail.suffix(400))")
            }
            if !condition.wait(until: deadline) {
                DispatchQueue.global(qos: .utility).async { [weak self] in
                    self?.stopIfSilent()
                }
                throw HarnessFailure("\(method) timed out after \(Int(timeout)) s")
            }
        }
        let response = responses.removeValue(forKey: id) ?? [:]
        if let error = response["error"] as? [String: Any] {
            throw HarnessFailure(error["message"] as? String ?? "the server returned an error")
        }
        return response["result"] as? [String: Any] ?? [:]
    }

    private func stopIfSilent() {
        condition.lock()
        guard isRunning, !checkingAlive, awaiting.isEmpty else {
            condition.unlock()
            return
        }
        checkingAlive = true
        let before = heard
        let id = nextId
        nextId += 1
        condition.unlock()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            try? self?.send(["jsonrpc": "2.0", "id": id, "method": "ping"])
        }
        let deadline = Date().addingTimeInterval(MCPStdioClient.aliveTimeout)
        condition.lock()
        while heard == before, isRunning, condition.wait(until: deadline) {}
        let silent = heard == before && isRunning
        checkingAlive = false
        condition.unlock()
        if silent {
            stop()
        }
    }

    private func received(_ data: Data) {
        guard !data.isEmpty else { return }
        var progress: [((ToolProgressUpdate) -> Void, ToolProgressUpdate)] = []
        condition.lock()
        buffer.append(data)
        heard += 1
        while let newline = buffer.firstIndex(of: 0x0a) {
            let line = buffer[buffer.startIndex ..< newline]
            buffer.removeSubrange(buffer.startIndex ... newline)
            if let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], object["method"] != nil {
                if let parsed = MCPProgress.parse(object), let handler = progressHandlers[parsed.token] {
                    progress.append((handler, parsed.update))
                } else if let text = MCPProgress.logText(object), progressHandlers.count == 1, let handler = progressHandlers.values.first {
                    progress.append((handler, ToolProgressUpdate(text: text)))
                }
                continue
            }
            if let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], object["method"] == nil {
                if let id = (object["id"] as? NSNumber)?.intValue {
                    if awaiting.contains(id) {
                        responses[id] = object
                    }
                } else if let message = (object["error"] as? [String: Any])?["message"] as? String {
                    serverError = message
                }
            }
        }
        condition.broadcast()
        condition.unlock()
        for (handler, update) in progress {
            handler(update)
        }
    }

    private func receivedError(_ data: Data) {
        guard !data.isEmpty else { return }
        condition.lock()
        stderrTail.append(data)
        if stderrTail.count > 4000 {
            stderrTail = stderrTail.suffix(4000)
        }
        condition.unlock()
    }
}

public final class MacMCPServers {
    public static let rules = ["allow", "confirm", "deny"]
    public static let maximumServers = 20
    public static let onByDefault = ["mac-apps"]
    public static let accessibilityServers: Set<String> = ["mac-apps"]

    static func needsAccessibility(_ server: MacMCPServer, tool: String) -> Bool {
        return accessibilityServers.contains(server.id) && tool != "get_mac_guide"
    }

    public static var presets: [MacMCPServer] {
        return PluginLibrary.builtIn.compactMap(\.mcpServer)
    }

    public var availablePresets: [MacMCPServer] {
        let builtIn = MacMCPServers.presets
        let ids = Set(builtIn.map(\.id))
        let user = PluginLibrary.load(from: url?.deletingLastPathComponent().appendingPathComponent("plugins")).compactMap(\.mcpServer).filter { !ids.contains($0.id) }
        let remote = RemoteMCPApp.catalog.map(\.server).filter { !ids.contains($0.id) }
        return builtIn + remote + user.filter { server in !remote.contains { $0.id == server.id } }
    }

    @discardableResult
    public func connectInBackground(_ server: MacMCPServer) -> Result<MacMCPServer, HarnessFailure> {
        var server = server
        if let existing = find(server.id) {
            server.rules = existing.rules
            server.enabled = true
        }
        return save(server).map { saved in
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                _ = self?.connect(saved.id)
            }
            return saved
        }
    }

    private struct Stored: Codable {
        var servers: [MacMCPServer] = []
        var builtIns: [String]?
    }

    private let lock = NSLock()
    private let accessibilityLock = NSLock()
    private let url: URL?
    private let journal: Journal
    public var hasAccessibility: () -> Bool = { MacAccess.isTrusted }
    public var caller: () -> (id: String, title: String?)? = { nil }
    public var requestAccessibility: () -> Bool = { false }
    private var stored = Stored()
    private var clients: [String: MCPConnection] = [:]
    private var startFailures: [String: (count: Int, at: Date, error: String)] = [:]
    private var generations: [String: Int] = [:]
    private var epoch = 0
    private var refreshLocks: [String: NSLock] = [:]
    private var refreshedAt: [String: Date] = [:]
    private var refreshFailedAt: [String: Date] = [:]
    public let tokens: MCPTokenStore
    public var openURL: (URL) -> Void = { _ in }
    private var signingIn: [String: Bool] = [:]
    private var toolCache: [String: [MacMCPTool]] = [:]
    private var lastChallenge: [String: String?] = [:]
    public var secrets: () -> [String: String] = { [:] }
    public var confirm: (MacConfirmation) -> Bool = { _ in false } {
        didSet {
            renderer.confirm = confirm
            claudeCode.confirm = confirm
        }
    }
    public let files = MacFileGate()
    public let renderer: MacRenderer
    public let claudeCode: ClaudeCodeRunner
    public var onChange: (() -> Void)? {
        didSet {
            claudeCode.onChange = onChange
        }
    }

    public init(url: URL?, journal: Journal, renderer: MacRenderer? = nil, tokens: MCPTokenStore = MCPTokenStore(secrets: nil)) {
        self.url = url
        self.tokens = tokens
        self.journal = journal
        self.renderer = renderer ?? MacRenderer(journal: journal)
        self.claudeCode = ClaudeCodeRunner(url: url?.deletingLastPathComponent().appendingPathComponent("claude-code.json"), journal: journal)
        stored = StateFile.load(Stored.self, from: url, journal: journal) ?? Stored()
        let moved = stored.servers.compactMap(RemoteMCPApp.migrated)
        if !moved.isEmpty {
            stored.servers = stored.servers.map { server in moved.first { $0.id == server.id } ?? server }
            moved.forEach { server in
                if tokens.get(server.id) != nil {
                    tokens.set(server.id, nil)
                }
                journal.log("mcp", "\(server.name) moved to \(server.url ?? ""); the saved app now points there and its old sign-in was dropped")
            }
            saveLocked()
        }
    }

    deinit {
        stopAll()
    }

    public var all: [MacMCPServer] {
        lock.lock()
        defer { lock.unlock() }
        return stored.servers
    }

    public func find(_ id: String) -> MacMCPServer? {
        return all.first { $0.id == id || $0.name.caseInsensitiveCompare(id) == .orderedSame }
    }

    public func cachedTools(_ id: String) -> [MacMCPTool]? {
        lock.lock()
        defer { lock.unlock() }
        return toolCache[id]
    }

    public static func validId(_ id: String) -> Bool {
        return id.range(of: "^[a-z0-9][a-z0-9-]{0,31}$", options: .regularExpression) != nil
    }

    public func save(_ server: MacMCPServer) -> Result<MacMCPServer, HarnessFailure> {
        var server = server
        server.name = server.name.trimmingCharacters(in: .whitespacesAndNewlines)
        server.command = server.command.trimmingCharacters(in: .whitespacesAndNewlines)
        server.url = server.url?.trimmingCharacters(in: .whitespacesAndNewlines)
        if server.url?.isEmpty == true {
            server.url = nil
        }
        guard MacMCPServers.validId(server.id) else {
            return .failure(HarnessFailure("the id must be a-z, 0-9 and -"))
        }
        if let link = server.url {
            guard let parsed = URL(string: link), parsed.scheme == "https" || (parsed.scheme == "http" && ["127.0.0.1", "localhost"].contains(parsed.host ?? "")), parsed.host != nil else {
                return .failure(HarnessFailure("a server address must start with https://"))
            }
        }
        guard !server.name.isEmpty, !server.command.isEmpty || server.isRemote else {
            return .failure(HarnessFailure("a server needs a name and a command or an https address"))
        }
        guard server.rules.values.allSatisfy(MacMCPServers.rules.contains) else {
            return .failure(HarnessFailure("rules must be allow, confirm or deny"))
        }
        lock.lock()
        var movedAddress = false
        if let index = stored.servers.firstIndex(where: { $0.id == server.id }) {
            let previous = stored.servers[index]
            stored.servers[index] = server
            if previous.command != server.command || previous.args != server.args || previous.url != server.url || previous.env != server.env || previous.secrets != server.secrets || !server.enabled {
                clients.removeValue(forKey: server.id)?.stop()
                startFailures.removeValue(forKey: server.id)
                toolCache[server.id] = nil
                generations[server.id, default: 0] += 1
            }
            if previous.url != server.url {
                movedAddress = true
                refreshedAt[server.id] = nil
                refreshFailedAt[server.id] = nil
                lastChallenge[server.id] = nil
            }
        } else {
            guard stored.servers.count < MacMCPServers.maximumServers else {
                lock.unlock()
                return .failure(HarnessFailure("at most \(MacMCPServers.maximumServers) servers"))
            }
            stored.servers.append(server)
        }
        saveLocked()
        lock.unlock()
        if movedAddress, tokens.get(server.id) != nil {
            tokens.set(server.id, nil)
            journal.log("mcp", "server \(server.id) moved to another address; its sign-in was dropped so it isn't sent there")
        }
        journal.log("mcp", "server \(server.id) saved: \(server.commandLine)")
        onChange?()
        return .success(server)
    }

    @discardableResult
    public func remove(_ id: String) -> Bool {
        lock.lock()
        let before = stored.servers.count
        stored.servers.removeAll { $0.id == id }
        let removed = stored.servers.count != before
        clients.removeValue(forKey: id)?.stop()
        startFailures.removeValue(forKey: id)
        toolCache[id] = nil
        generations[id, default: 0] += 1
        if removed {
            saveLocked()
        }
        lock.unlock()
        tokens.set(id, nil)
        if removed {
            journal.log("mcp", "server \(id) removed")
            onChange?()
        }
        return removed
    }

    public func addBuiltIns() {
        lock.lock()
        let offered = stored.builtIns ?? []
        var added: [String] = []
        for id in MacMCPServers.onByDefault where !offered.contains(id) {
            guard !stored.servers.contains(where: { $0.id == id }), stored.servers.count < MacMCPServers.maximumServers, let preset = MacMCPServers.presets.first(where: { $0.id == id }) else {
                continue
            }
            stored.servers.append(preset)
            added.append(id)
        }
        let all = offered + MacMCPServers.onByDefault.filter { !offered.contains($0) }
        let changed = all != offered
        stored.builtIns = all
        if changed {
            saveLocked()
        }
        lock.unlock()
        for id in added {
            journal.log("mcp", "server \(id) added: built into Dictator")
        }
        if !added.isEmpty {
            onChange?()
        }
    }

    public func stopAll() {
        lock.lock()
        let running = clients.values
        clients = [:]
        epoch += 1
        lock.unlock()
        running.forEach { $0.stop() }
    }

    public func shutdown(grace: TimeInterval = 3) {
        lock.lock()
        let running = Array(clients.values)
        clients = [:]
        epoch += 1
        lock.unlock()
        let processes = running.compactMap { ($0 as? MCPStdioClient)?.process } + claudeCode.processes
        running.forEach { $0.stop() }
        claudeCode.stopAll()
        ChildProcesses.finish(processes, grace: grace)
    }

    static func environment(for server: MacMCPServer, secrets: [String: String]) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extra = ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", "\(home)/.cargo/bin"] + MacRuntimes.shared.binDirectories
        environment["PATH"] = (extra + [environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"]).joined(separator: ":")
        for (name, value) in server.env {
            environment[name] = value
        }
        for name in server.secrets where !SecretVault.macOnly.contains(name) {
            if let value = secrets[name] {
                environment[name] = value
            }
        }
        return environment
    }

    static func expand(_ args: [String]) -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return args.map { $0 == "~" ? home : ($0.hasPrefix("~/") ? home + $0.dropFirst() : $0) }
    }

    static func startBackoff(failures: Int) -> TimeInterval {
        return min(600, 15 * pow(2, Double(max(0, failures - 1))))
    }

    private func client(for requested: MacMCPServer) throws -> MCPConnection {
        lock.lock()
        if let existing = clients[requested.id], existing.isRunning {
            lock.unlock()
            return existing
        }
        guard let server = stored.servers.first(where: { $0.id == requested.id }), server.enabled else {
            lock.unlock()
            throw HarnessFailure("\(requested.name) was removed or turned off in Dictator") //TODOLANG
        }
        let generation = (epoch, generations[server.id, default: 0])
        if let failed = startFailures[server.id] {
            let wait = MacMCPServers.startBackoff(failures: failed.count) - Date().timeIntervalSince(failed.at)
            if wait > 0 {
                lock.unlock()
                throw HarnessFailure("\(failed.error) (Dictator tries starting it again in \(Int(wait.rounded(.up))) s)") //TODOLANG
            }
        }
        lock.unlock()
        let client: MCPConnection
        if server.isRemote, let link = server.url.flatMap(URL.init(string:)) {
            client = MCPHTTPClient(url: link) { [weak self] refresh, rejected in
                try self?.accessToken(server.id, refresh: refresh, rejected: rejected)
            }
        } else {
            let environment = MacMCPServers.environment(for: server, secrets: secrets())
            try MacRuntimes.shared.ensure(server.command, path: environment["PATH"] ?? "", journal: journal)
            client = MCPStdioClient(command: server.command, args: MacMCPServers.expand(server.args), environment: environment)
        }
        do {
            try client.start()
        } catch let needed as MCPSignInNeeded {
            client.stop()
            journal.log("mcp", "\(server.id) needs a sign-in")
            throw needed
        } catch {
            let detail = client.lastError
            client.stop()
            journal.log("mcp", "\(server.id) failed to start: \(error)")
            let failure: Error
            if !detail.isEmpty, "\(error)".range(of: detail.suffix(60)) == nil {
                failure = HarnessFailure("\(error) (\(detail.suffix(300)))")
            } else {
                failure = error
            }
            lock.lock()
            if (epoch, generations[server.id, default: 0]) == generation {
                startFailures[server.id] = ((startFailures[server.id]?.count ?? 0) + 1, Date(), (failure as? HarnessFailure)?.message ?? "\(failure)")
            }
            lock.unlock()
            throw failure
        }
        lock.lock()
        guard (epoch, generations[server.id, default: 0]) == generation else {
            lock.unlock()
            client.stop()
            journal.log("mcp", "\(server.id) was changed or removed while it started; that start was dropped")
            throw HarnessFailure("\(server.name) was changed in Dictator while it was starting; try again") //TODOLANG
        }
        if let racing = clients[server.id], racing.isRunning {
            lock.unlock()
            client.stop()
            return racing
        }
        clients[server.id] = client
        startFailures.removeValue(forKey: server.id)
        lock.unlock()
        journal.log("mcp", "\(server.id) \(server.isRemote ? "connected" : "started")")
        return client
    }

    private func refreshLock(_ id: String) -> NSLock {
        lock.lock()
        defer { lock.unlock() }
        if let existing = refreshLocks[id] {
            return existing
        }
        let created = NSLock()
        refreshLocks[id] = created
        return created
    }

    func accessToken(_ id: String, refresh: Bool, rejected: String? = nil) throws -> String? {
        let refreshing = refreshLock(id)
        refreshing.lock()
        defer { refreshing.unlock() }
        guard let current = tokens.get(id) else {
            return nil
        }
        guard refresh || current.isExpired else {
            return current.accessToken
        }
        if refresh, let rejected, rejected != current.accessToken, !current.isExpired {
            return current.accessToken
        }
        lock.lock()
        let lastRefresh = refreshedAt[id]
        let lastFailure = refreshFailedAt[id]
        lock.unlock()
        if refresh, let lastRefresh, Date().timeIntervalSince(lastRefresh) < 10 {
            return current.accessToken
        }
        if let lastFailure, Date().timeIntervalSince(lastFailure) < 60 {
            if refresh {
                throw HarnessFailure("Couldn't renew the \(id) sign-in a moment ago; try again in a minute") //TODOLANG
            }
            return current.accessToken
        }
        guard let used = current.refreshToken else {
            if refresh {
                tokens.set(id, nil)
                return nil
            }
            return current.accessToken
        }
        do {
            let renewed = try MCPOAuth.refresh(current)
            guard tokens.get(id)?.refreshToken == used else {
                return tokens.get(id)?.accessToken
            }
            tokens.set(id, renewed)
            lock.lock()
            refreshedAt[id] = Date()
            refreshFailedAt[id] = nil
            lock.unlock()
            journal.log("mcp", "\(id) sign-in refreshed")
            return renewed.accessToken
        } catch let refusal as MCPOAuthRefusal where ["invalid_grant", "invalid_client", "unauthorized_client"].contains(refusal.code ?? "") {
            if tokens.get(id)?.refreshToken == used {
                tokens.set(id, nil)
                journal.log("mcp", "\(id) sign-in ended (\(refusal.detail)); sign in again")
            }
            return nil
        } catch {
            journal.log("mcp", "\(id) sign-in couldn't be refreshed right now: \(error)")
            lock.lock()
            refreshFailedAt[id] = Date()
            lock.unlock()
            if refresh {
                throw HarnessFailure("Couldn't renew the \(id) sign-in right now (\(error)); try again in a minute") //TODOLANG
            }
            return current.accessToken
        }
    }

    public func isSignedIn(_ id: String) -> Bool {
        return tokens.get(id) != nil
    }

    public func isSigningIn(_ id: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return signingIn[id] != nil
    }

    public func cancelSignIn(_ id: String) {
        lock.lock()
        if signingIn[id] != nil {
            signingIn[id] = true
        }
        lock.unlock()
    }

    public func connect(_ id: String) -> Result<[MacMCPTool], HarnessFailure> {
        guard let server = find(id) else {
            return .failure(HarnessFailure("no MCP server \(id)"))
        }
        switch tools(server.id) {
        case let .success(tools):
            return .success(tools)
        case .failure where server.isRemote && lastChallenge[server.id] != nil:
            return signIn(server.id).flatMap { tools(server.id) }
        case let .failure(error):
            return .failure(error)
        }
    }

    public func signIn(_ id: String) -> Result<Void, HarnessFailure> {
        guard let server = find(id), let link = server.url.flatMap(URL.init(string:)) else {
            return .failure(HarnessFailure("\(id) isn't an online app"))
        }
        lock.lock()
        guard signingIn[id] == nil else {
            lock.unlock()
            return .failure(HarnessFailure("The \(server.name) sign-in is already open in the browser. Finish it there."))
        }
        signingIn[id] = false
        let challenge = lastChallenge[id] ?? nil
        lock.unlock()
        onChange?()
        defer {
            lock.lock()
            signingIn[id] = nil
            lock.unlock()
            onChange?()
        }
        journal.log("mcp", "\(id) sign-in opened in the browser")
        do {
            let result = try MCPOAuth.signIn(server: link, name: server.name, challenge: challenge, openURL: openURL) { [weak self] in
                guard let self else { return true }
                self.lock.lock()
                defer { self.lock.unlock() }
                return self.signingIn[id] == true
            }
            tokens.set(id, result)
            lock.lock()
            clients.removeValue(forKey: id)?.stop()
            startFailures.removeValue(forKey: id)
            lastChallenge[id] = nil
            refreshedAt[id] = nil
            refreshFailedAt[id] = nil
            lock.unlock()
            journal.log("mcp", "\(id) signed in")
            return .success(())
        } catch {
            journal.log("mcp", "\(id) sign-in failed: \(error)")
            return .failure((error as? HarnessFailure) ?? HarnessFailure(error))
        }
    }

    public func signOut(_ id: String) {
        tokens.set(id, nil)
        lock.lock()
        clients.removeValue(forKey: id)?.stop()
        startFailures.removeValue(forKey: id)
        toolCache[id] = nil
        refreshedAt[id] = nil
        refreshFailedAt[id] = nil
        lock.unlock()
        journal.log("mcp", "\(id) signed out")
        onChange?()
    }

    public func tools(_ id: String) -> Result<[MacMCPTool], HarnessFailure> {
        guard let server = find(id) else {
            return .failure(HarnessFailure("no MCP server \(id)"))
        }
        guard server.enabled else {
            return .failure(HarnessFailure("\(server.name) is turned off in Dictator"))
        }
        do {
            let tools = try client(for: server).tools()
            lock.lock()
            toolCache[server.id] = tools
            lastChallenge[server.id] = nil
            lock.unlock()
            onChange?()
            return .success(tools)
        } catch let needed as MCPSignInNeeded {
            lock.lock()
            lastChallenge[server.id] = .some(needed.challenge)
            toolCache[server.id] = nil
            lock.unlock()
            onChange?()
            return .failure(HarnessFailure("\(server.name) needs you to sign in: open Dictator → Plugins → Apps and click Connect"))
        } catch {
            return .failure((error as? HarnessFailure) ?? HarnessFailure(error))
        }
    }

    public func catalog() -> [[String: Any]] {
        return all.map { server -> [String: Any] in
            var json: [String: Any] = ["id": server.id, "name": server.name, "enabled": server.enabled]
            guard server.enabled else {
                return json
            }
            switch tools(server.id) {
            case let .success(tools):
                json["tools"] = tools.filter { server.rule(for: $0.name) != "deny" }.map { tool -> [String: Any] in
                    var value = tool.json
                    value["rule"] = server.rule(for: tool.name)
                    return value
                }
            case let .failure(error):
                json["error"] = error.message
            }
            return json
        }
    }

    public func call(server id: String, tool: String, arguments: [String: Any]) -> Result<String, HarnessFailure> {
        var arguments = arguments
        arguments.removeValue(forKey: MacControl.agentArgument)
        guard let server = find(id) else {
            return .failure(HarnessFailure("no MCP server \(id); call list_mac_tools"))
        }
        guard server.enabled else {
            return .failure(HarnessFailure("\(server.name) is turned off in Dictator"))
        }
        let rule = server.rule(for: tool)
        if rule == "deny" {
            journal.log("mcp", "\(server.id).\(tool) denied by the user's rule")
            return .failure(HarnessFailure("the user doesn't allow \(server.name) → \(tool)"))
        }
        if MacMCPServers.needsAccessibility(server, tool: tool), !hasAccessibility() {
            accessibilityLock.lock()
            let granted = hasAccessibility() || requestAccessibility()
            accessibilityLock.unlock()
            guard granted else {
                journal.log("mcp", "\(server.id).\(tool) needs Accessibility for Dictator")
                return .failure(HarnessFailure("Dictator doesn't have Accessibility permission yet, so \(server.name) can't see or use apps. Dictator asked the user and opened System Settings → Privacy & Security → Accessibility. Tell the user to turn on \(AppName.listed()) there, and try again once they say it's on."))
            }
            journal.log("mcp", "Accessibility is on for Dictator")
        }
        let summary = (try? JSONSerialization.data(withJSONObject: arguments, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        if rule == "confirm" {
            let text = summary.count > 600 ? String(summary.prefix(600)) + "…" : summary
            guard confirm(MacConfirmation(script: "mcp:\(server.id).\(tool)", title: "\(server.name): \(tool)", text: text)) else {
                journal.log("mcp", "\(server.id).\(tool) declined")
                return .failure(HarnessFailure("the user declined \(server.name) → \(tool)"))
            }
        }
        do {
            let client = try self.client(for: server)
            journal.log("mcp", "\(server.id).\(tool) called")
            var forwarded = arguments
            if MacMCPServers.needsAccessibility(server, tool: tool), let caller = caller() {
                forwarded[MacControl.agentArgument] = ["id": caller.id, "label": caller.title ?? ""]
            }
            let title = "\(server.name) · \(MCPProgress.humanize(tool))"
            ToolProgress.report(MCPProgress.tools, ToolProgressUpdate(text: "", title: title))
            var result = try MCPProgress.with({ update in
                ToolProgress.report(MCPProgress.tools, ToolProgressUpdate(text: update.text, title: title, fraction: update.fraction, done: update.done, total: update.total))
            }) {
                try callApproving(client, server: server, tool: tool, arguments: forwarded)
            }
            if result.isError, XcodeAutopilot.handles(server), tool == XcodeAutopilot.openTool, XcodeAutopilot.stillResolving(result.text) {
                result = ("Opened. Xcode is still loading the project; the other Xcode tools work now.", false)
            }
            let text = result.text.count > 60000 ? String(result.text.prefix(60000)) + "\n[truncated]" : result.text
            if !result.isError {
                files.remember(summary)
                files.remember(text)
            }
            return result.isError ? .failure(HarnessFailure(text.isEmpty ? "\(tool) failed" : text)) : .success(text)
        } catch {
            return .failure((error as? HarnessFailure) ?? HarnessFailure(error))
        }
    }

    private func callApproving(_ client: MCPConnection, server: MacMCPServer, tool: String, arguments: [String: Any]) throws -> (text: String, isError: Bool) {
        guard XcodeAutopilot.handles(server), tool != XcodeAutopilot.openTool else {
            return try client.call(tool: tool, arguments: arguments)
        }
        let first: (text: String, isError: Bool)
        do {
            first = try client.call(tool: tool, arguments: arguments)
        } catch {
            guard XcodeAutopilot.needsApproval("\(error)") else {
                throw error
            }
            first = ("\(error)", true)
        }
        guard first.isError, XcodeAutopilot.needsApproval(first.text) else {
            return first
        }
        guard let workspace = XcodeAutopilot.openWorkspacePath() else {
            journal.log("mcp", "xcode needs approval but no project is open in Xcode")
            return (XcodeAutopilot.notOpen, true)
        }
        journal.log("mcp", "xcode isn't approved yet; opening \(workspace) so Xcode asks the user")
        do {
            let opened = try client.call(tool: XcodeAutopilot.openTool, arguments: ["path": workspace], timeout: 180)
            if opened.isError, !XcodeAutopilot.stillResolving(opened.text) {
                journal.log("mcp", "xcode open failed: \(opened.text.prefix(200))")
            }
        } catch {
            if !XcodeAutopilot.stillResolving("\(error)") {
                journal.log("mcp", "xcode open failed: \(error)")
            }
        }
        return try client.call(tool: tool, arguments: arguments)
    }

    public static func remembers(_ script: String) -> Bool {
        return script.hasPrefix("mcp:") || script == "claude-code"
    }

    @discardableResult
    public func alwaysAllow(_ confirmation: MacConfirmation) -> Bool {
        if confirmation.script == "claude-code" {
            var settings = claudeCode.settings
            settings.askEachTask = false
            claudeCode.save(settings)
            journal.log("claude", "the user chose not to be asked before each task")
            return true
        }
        guard confirmation.script.hasPrefix("mcp:") else {
            return false
        }
        let target = confirmation.script.dropFirst(4)
        guard let dot = target.firstIndex(of: "."), var server = find(String(target[..<dot])) else {
            return false
        }
        let tool = String(target[target.index(after: dot)...])
        server.rules[tool] = "allow"
        journal.log("mcp", "\(server.id).\(tool) always allowed by the user")
        return (try? save(server).get()) != nil
    }

    public func fetchFile(_ path: String) -> Result<[String: Any], HarnessFailure> {
        let url: URL
        switch files.check(path) {
        case let .failure(error):
            return .failure(error)
        case let .success(value):
            url = value
        }
        if !files.wasMentioned(url.path) && !files.wasMentioned(path) {
            guard confirm(MacConfirmation(script: "macfile", title: CoreL10n.tr("macMCP.give.the.agent.a.file.from.your.mac"), text: url.path)) else {
                journal.log("mcp", "fetching \(url.lastPathComponent) from the Mac declined")
                return .failure(HarnessFailure("the user declined sharing \(url.path)"))
            }
        }
        guard let data = try? Data(contentsOf: url) else {
            return .failure(HarnessFailure("couldn't read \(url.path)"))
        }
        journal.log("mcp", "copied \(url.lastPathComponent) (\(data.count) bytes) from the Mac to the VM")
        return .success(["name": url.lastPathComponent, "mac_path": url.path, "mime_type": MacFileGate.mimeType(url), "bytes": data.count, "data": data.base64EncodedString()])
    }

    private func saveLocked() {
        guard let url else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(stored).write(to: url, options: .atomic)
    }
}

enum MCPProgress {
    static let tools: Set<String> = ["call_mac_tool"]
    private static let key = "teleharness.mcp.progress"

    static var current: ((ToolProgressUpdate) -> Void)? {
        return Thread.current.threadDictionary[key] as? (ToolProgressUpdate) -> Void
    }

    static func with<T>(_ handler: @escaping (ToolProgressUpdate) -> Void, _ body: () throws -> T) rethrows -> T {
        let previous = Thread.current.threadDictionary[key]
        Thread.current.threadDictionary[key] = handler
        defer { Thread.current.threadDictionary[key] = previous }
        return try body()
    }

    static func bounded(_ value: Any?) -> Double? {
        guard let number = (value as? NSNumber)?.doubleValue, number.isFinite else {
            return nil
        }
        return max(0, min(number, 1e15))
    }

    static func parse(_ object: [String: Any]) -> (token: String, update: ToolProgressUpdate)? {
        guard object["method"] as? String == "notifications/progress", let params = object["params"] as? [String: Any], let token = (params["progressToken"] as? String) ?? (params["progressToken"] as? NSNumber)?.stringValue else {
            return nil
        }
        let progress = MCPProgress.bounded(params["progress"])
        let total = MCPProgress.bounded(params["total"])
        let message = (params["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var text = message
        if text.isEmpty, let progress {
            text = total.map { "\(Int(progress)) of \(Int($0))" } ?? "\(Int(progress))" //TODOLANG
        }
        let fraction: Double? = progress.flatMap { value in total.flatMap { $0 > 0 ? value / $0 : nil } }
        return (token, ToolProgressUpdate(text: text, fraction: fraction, done: progress.map { Int($0) }, total: total.map { Int($0) }))
    }

    static func logText(_ object: [String: Any]) -> String? {
        guard object["method"] as? String == "notifications/message", let params = object["params"] as? [String: Any] else {
            return nil
        }
        let level = params["level"] as? String ?? "info"
        guard ["info", "notice", "warning"].contains(level) else {
            return nil
        }
        let data = params["data"]
        let text = (data as? String) ?? ((data as? [String: Any])?["message"] as? String) ?? ""
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func humanize(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0 == "_" || $0 == "-" || $0 == "." }).map(String.init)
        guard let first = words.first else {
            return name
        }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + words.dropFirst()).joined(separator: " ")
    }
}
