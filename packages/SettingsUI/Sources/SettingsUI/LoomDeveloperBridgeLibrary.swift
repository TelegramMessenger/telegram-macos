#if !APP_STORE
import AppKit
import AssistantStudio
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomDeveloperBridge
import LoomPlugins

protocol LoomDeveloperBridgeWorkspace: AnyObject {
    var projects: LoomDeveloperProjects { get }
    var runner: LoomDeveloperRunner { get }
    var key: String? { get }
    var dirty: Bool { get }
    var path: String { get set }
    var notice: String { get set }
    var editingScreen: String? { get }
    func open(_ key: String, check: Bool)
    func load()
    func publish()
    func chooseToolFolder(_ url: URL, completion: @escaping (URL?) -> Void) throws -> () -> Void
}

extension LoomDeveloperWorkspace: LoomDeveloperBridgeWorkspace {
    var editingScreen: String? {
        guard kind == .screen, let key else { return nil }
        return LoomDeveloperKind.id(key)
    }

    func chooseToolFolder(_ url: URL, completion: @escaping (URL?) -> Void) throws -> () -> Void {
        guard let window else { throw DeveloperBridgeError("closed", "Loom Developer is closed.") }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = url
        panel.message = L.loomDeveloper.toolsOpenFolder(url.path)
        panel.beginSheetModal(for: window) { response in completion(response == .OK ? panel.url : nil) }
        return { panel.cancel(nil) }
    }
}

final class LoomDeveloperBridgeLibrary {
    typealias Parser = (Data, @escaping (String?, String?, String?, [String: String]?) -> Void) -> Void
    private weak var workspace: LoomDeveloperBridgeWorkspace?
    private let parse: Parser
    private let inspectionQueue: DispatchQueue
    private let pairings: DeveloperPairings
    private var listener: DeveloperListener?
    private var pending: [UUID: ([String: Any]) -> Void] = [:]
    private var pairing: (ticket: UUID, request: DeveloperRequest)?
    private let uptime: () -> TimeInterval
    private let schedule: (TimeInterval, @escaping () -> Void) -> Void
    private var allowReady = false
    private var nextPairing: TimeInterval = 0
    private var denials = 0
    private static let date = ISO8601DateFormatter()
    private var folderRequest: UUID?
    private var cancelFolder: (() -> Void)?
    private var inspecting = false
    private var active = true

    init(workspace: LoomDeveloperBridgeWorkspace, endpoint: URL? = nil,
         parse: @escaping Parser = LoomCompilerClient.shared.parseDeveloperRequest,
         inspectionQueue: DispatchQueue = .global(qos: .userInitiated),
         uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void = { delay, action in
             DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: action)
         }) throws {
        self.parse = parse
        self.inspectionQueue = inspectionQueue
        self.uptime = uptime
        self.schedule = schedule
        self.workspace = workspace
        let endpoint = try endpoint ?? DeveloperEndpoint.server()
        weak var bridge: LoomDeveloperBridgeLibrary?
        listener = try DeveloperListener(url: endpoint) { bytes, reply in
            guard let bridge else { return reply(DeveloperWire.failure(id: nil, Self.closed)) }
            bridge.receive(bytes, reply: reply)
        }
        pairings = try DeveloperPairings(folder: DeveloperDirectory.privateFolder(endpoint.deletingLastPathComponent()))
        bridge = self
    }

    private static var closed: DeveloperBridgeError { DeveloperBridgeError("closed", "Loom Developer is closed.") }

    var state: Value {
        .record([
            "available": .bool(true),
            "pairing": .string(pairing?.request.params["name"] ?? ""),
            "allowReady": .bool(pairing != nil && allowReady),
            "replacing": .bool(pairings.tools.contains { $0.name == pairing?.request.params["name"] }),
            "ticket": .string(pairing?.ticket.uuidString ?? ""),
            "claudeDesktop": .bool(LoomDeveloperMCPLaunch.claudeDesktopInstalled),
            "claudeAdded": .bool(LoomDeveloperMCPLaunch.claudeAdded),
            "tools": .list(pairings.tools.map { tool in
                .record(["name": .string(tool.name), "date": .string(Self.date.string(from: tool.date))])
            })
        ])
    }

    func stop() {
        guard active else { return }
        active = false
        pairing = nil
        cancelFolder?()
        cancelFolder = nil
        let replies = pending.values
        pending.removeAll()
        for reply in replies { reply(DeveloperWire.failure(id: nil, Self.closed)) }
        listener?.stop()
        listener = nil
    }

    deinit { stop() }

    func receive(_ bytes: Data, reply: @escaping ([String: Any]) -> Void) {
        guard active, pending.count < 4 else {
            reply(DeveloperWire.failure(id: nil, DeveloperBridgeError("busy", "The bridge is busy.")))
            return
        }
        let ticket = UUID()
        let started = uptime()
        pending[ticket] = reply
        schedule(120) { [weak self] in
            self?.finish(ticket, response: DeveloperWire.failure(id: nil, DeveloperBridgeError("timeout", "The request timed out.")))
        }
        parse(bytes) { [weak self] id, method, token, params in
            DispatchQueue.main.async {
                guard let self, self.active, self.pending[ticket] != nil else { return }
                guard let id, let method, let params else {
                    self.finish(ticket, response: DeveloperWire.failure(id: nil, DeveloperBridgeError("invalid_request", "Expected a bounded version 1 request.")))
                    return
                }
                let request = DeveloperRequest(id: id, method: method, token: token, params: params)
                do {
                    let operation = try self.pairings.authorize(request)
                    if operation == .pair {
                        let remaining = 110 - (self.uptime() - started)
                        guard remaining > 0 else { throw DeveloperBridgeError("timeout", "Pairing timed out.") }
                        self.schedule(remaining) { [weak self] in
                            self?.finish(ticket, response: DeveloperWire.failure(id: id, DeveloperBridgeError("timeout", "Pairing timed out.")))
                        }
                    }
                    try self.perform(operation, request: request, ticket: ticket)
                } catch {
                    self.finish(ticket, response: DeveloperWire.failure(id: id, error))
                }
            }
        }
    }

    private func finish(_ ticket: UUID, response: [String: Any]) {
        guard let reply = pending.removeValue(forKey: ticket) else { return }
        if pairing?.ticket == ticket {
            pairing = nil
            workspace?.publish()
        }
        if folderRequest == ticket {
            folderRequest = nil
            cancelFolder?()
            cancelFolder = nil
        }
        reply(response)
    }

    func decidePairing(ticket: String, allowed: Bool) {
        guard let pairing, pairing.ticket.uuidString == ticket else { return }
        let response: [String: Any]
        do {
            guard allowed else {
                denials += 1
                nextPairing = uptime() + 60
                throw DeveloperBridgeError("denied", "Pairing was denied.")
            }
            guard allowReady else { return }
            let token = try pairings.allow(pairing.request.params["name"] ?? "")
            response = DeveloperWire.response(id: pairing.request.id, result: ["token": token])
        } catch { response = DeveloperWire.failure(id: pairing.request.id, error) }
        finish(pairing.ticket, response: response)
    }

    func remove(_ name: String) {
        do { try pairings.remove(name) }
        catch { workspace?.notice = error.localizedDescription }
        workspace?.publish()
    }

    private func project(_ key: String) throws -> LoomDeveloperProject {
        guard let workspace, let project = workspace.projects.toolProject(key), !workspace.runner.isEditedCopy(key) else {
            throw DeveloperBridgeError("unknown_project", "Select a Loom Developer folder project. Installed plugins are not exposed; change Telegram's own screens with the screen tools.")
        }
        _ = try DeveloperDirectory(project.folder)
        return project
    }

    private func describe(_ project: LoomDeveloperProject) -> [String: Any] {
        ["project": project.key, "name": project.name, "pluginID": project.pluginID, "linked": project.linked]
    }

    private func prepareMutation(_ key: String, token: String?) throws {
        guard let workspace else { throw Self.closed }
        if workspace.key == key && workspace.dirty {
            throw DeveloperBridgeError("unsaved_changes", "Save the open editor before changing this project from a tool.")
        }
        let stopPreviousRun = workspace.runner.runningKey == key && (workspace.runner.phase == .installing || !workspace.projects.runSettings(key).toolManaged)
        let tool = try pairings.tool(for: token)
        try workspace.projects.requireToolConsent(key, tool: tool)
        if stopPreviousRun { workspace.runner.stop() }
    }

    private func hasAccess(_ key: String, token: String?) throws -> Bool {
        let tool = try pairings.tool(for: token)
        return try workspace?.projects.checkedRunSettings(key).toolIDs.contains(tool.identifier) == true
    }

    private func visibleProjects(for tool: DeveloperPairings.Tool) throws -> [LoomDeveloperProject] {
        guard let workspace else { throw Self.closed }
        return try workspace.projects.toolProjects { key in
            try workspace.projects.checkedRunSettings(key).toolIDs.contains(tool.identifier) && !workspace.runner.isEditedCopy(key)
        }
    }

    private func checkAccess(_ key: String, token: String?) throws {
        guard try hasAccess(key, token: token) else { throw DeveloperBridgeError("scope", "Use loom dev open to request access to this folder.") }
    }

    private func perform(_ operation: DeveloperMethod, request: DeveloperRequest, ticket: UUID) throws {
        guard let workspace else { throw Self.closed }
        let params = request.params
        let key = params["project"] ?? ""
        if [.create_project, .open_folder, .run].contains(operation), workspace.dirty {
            throw DeveloperBridgeError("unsaved_changes", "Save the open editor before switching projects from a tool.")
        }
        if operation.required.contains("project") {
            try checkAccess(key, token: request.token)
            _ = try project(key)
        }
        let result: Any
        switch operation {
        case .hello:
            result = ["version": 1, "name": "Loom Developer", "requestLimit": DeveloperWire.frameLimit, "fileLimit": DeveloperWire.fileLimit]
        case .pair:
            guard pairing == nil, folderRequest == nil else { throw DeveloperBridgeError("busy", "A user decision is already pending.") }
            guard denials < 3 else { throw DeveloperBridgeError("cooldown", "Reopen Loom Developer to pair another tool.") }
            guard uptime() >= nextPairing else { throw DeveloperBridgeError("cooldown", "Wait one minute after denying a pairing.") }
            pairing = (ticket, request)
            allowReady = false
            workspace.publish()
            schedule(1) { [weak self] in
                guard self?.pairing?.ticket == ticket else { return }
                self?.allowReady = true
                self?.workspace?.publish()
            }
            NSApp?.requestUserAttention(.informationalRequest)
            return
        case .list_projects:
            let tool = try pairings.tool(for: request.token)
            let projects = try visibleProjects(for: tool)
            workspace.projects.afterPreparingManifests(projects) { [weak self] in
                guard let self, self.active, self.pending[ticket] != nil else { return }
                do {
                    _ = try self.pairings.authorize(request)
                    let result = try self.visibleProjects(for: tool).map(self.describe)
                    self.finish(ticket, response: DeveloperWire.response(id: request.id, result: result))
                } catch { self.finish(ticket, response: DeveloperWire.failure(id: request.id, error)) }
            }
            return
        case .create_project:
            guard workspace.projects.managedCount < 128 else { throw DeveloperBridgeError("project_limit", "The workspace already holds 128 projects.") }
            let created = try workspace.projects.create(kind: params["kind"] == "screen" ? "page" : "empty", name: params["name"] ?? "")
            try workspace.projects.grantFolder(created.key, to: pairings.tool(for: request.token), paired: Set(pairings.tools.map(\.identifier)))
            try prepareMutation(created.key, token: request.token)
            workspace.open(created.key, check: true)
            result = describe(created)
        case .open_folder:
            try openFolder(request, ticket: ticket)
            return
        case .list_files:
            result = try workspace.projects.files(key).keys.sorted()
        case .read_file:
            let bytes = try workspace.projects.toolFile(key, path: params["path"] ?? "")
            if let text = String(data: bytes, encoding: .utf8) { result = ["text": text, "bytes": bytes.count] as [String: Any] }
            else { result = ["base64": bytes.base64EncodedString(), "bytes": bytes.count] as [String: Any] }
        case .write_file, .delete_file:
            let path = params["path"] ?? ""
            let bytes: Data?
            if operation == .delete_file { bytes = nil }
            else if let text = params["text"] { bytes = Data(text.utf8) }
            else if let encoded = params["base64"], let decoded = Data(base64Encoded: encoded) { bytes = decoded }
            else { throw DeveloperBridgeError("invalid_params", "Invalid base64 file contents.") }
            try workspace.projects.changeToolFile(key, path: path, bytes: bytes) { try prepareMutation(key, token: request.token) }
            if workspace.key == key {
                if operation == .delete_file && workspace.path == path { workspace.path = "plugin.json" }
                workspace.load()
            }
            workspace.publish()
            result = ["project": key, "path": path]
        case .run:
            if let running = workspace.runner.runningKey, running != key {
                guard try workspace.projects.checkedRunSettings(running).toolManaged && hasAccess(running, token: request.token) else {
                    throw DeveloperBridgeError("busy", "Stop the current run in Loom Developer first.")
                }
            }
            try prepareMutation(key, token: request.token)
            if workspace.key != key { workspace.open(key, check: false) }
            workspace.runner.run(key)
            result = ["project": key, "phase": workspace.runner.phase.rawValue]
        case .stop:
            if let running = workspace.runner.runningKey {
                try checkAccess(running, token: request.token)
                guard !workspace.runner.isEditedCopy(running), workspace.projects.runSettings(running).toolManaged else {
                    throw DeveloperBridgeError("scope", "Only a tool-managed project can be stopped by the bridge.")
                }
                workspace.runner.stop()
            }
            result = ["phase": "stopped"]
        case .diagnostics, .screenshot, .tree:
            try inspect(operation, request: request, ticket: ticket)
            return
        case .logs:
            let since = Double(params["since"] ?? "0") ?? 0
            result = workspace.runner.log.filter { $0.projectKey == key && $0.time.timeIntervalSince1970 > since }.map {
                ["time": $0.time.timeIntervalSince1970, "text": $0.text, "error": $0.isError] as [String: Any]
            }
        case .docs:
            docs(request, ticket: ticket)
            return
        case .list_screens, .current_screen, .read_screen, .edit_screen, .write_screen, .revert_screen,
             .read_components, .write_components, .history, .undo, .redo, .goto:
            try screen(operation, request: request, ticket: ticket)
            return
        }
        finish(ticket, response: DeveloperWire.response(id: request.id, result: result))
    }

    private func docs(_ request: DeveloperRequest, ticket: UUID) {
        let query = request.params["query"] ?? ""
        let fallback = { LoomDocs.lookup(query) ?? LoomDocs.lookup("search " + query) ?? "No matching Loom documentation." }
        guard let tool = LoomDeveloperHooks.screenTool else {
            return finish(ticket, response: DeveloperWire.response(id: request.id, result: fallback()))
        }
        tool("loom_docs", ["topic": query]) { [weak self] output in
            guard let self, self.active, self.pending[ticket] != nil else { return }
            self.finish(ticket, response: DeveloperWire.response(id: request.id, result: output["text"] as? String ?? fallback()))
        }
    }

    static func screenArguments(_ operation: DeveloperMethod, _ params: [String: String]) throws -> [String: Any] {
        var arguments: [String: Any] = [:]
        for (key, value) in params {
            switch key {
            case "dry_run": arguments[key] = value == "true"
            case "steps", "version":
                guard let number = Int(value) else { throw DeveloperBridgeError("invalid_params", "\(key) must be a whole number.") }
                arguments[key] = number
            case "edits":
                guard let decoded = LoomJSON.decodeUTF8(Data(value.utf8), maxBytes: DeveloperWire.screenLimit, maxNodes: 1024, maxDepth: 4),
                      case let .list(items) = decoded, !items.isEmpty, items.count <= 64 else {
                    throw DeveloperBridgeError("invalid_params", "edits is a list of {\"old\": text, \"new\": text}.")
                }
                arguments[key] = try items.map { item -> [String: Any] in
                    guard case let .record(fields) = item, case let .string(old)? = fields["old"], Set(fields.keys).isSubset(of: ["old", "new"]) else {
                        throw DeveloperBridgeError("invalid_params", "Every edit is {\"old\": text, \"new\": text}.")
                    }
                    guard let replacement = fields["new"] else { return ["old": old] }
                    guard case let .string(new) = replacement else { throw DeveloperBridgeError("invalid_params", "Every edit is {\"old\": text, \"new\": text}.") }
                    return ["old": old, "new": new]
                }
            default: arguments[key] = value
            }
        }
        if operation == .edit_screen || operation == .write_screen { arguments["apply"] = true }
        return arguments
    }

    private func screen(_ operation: DeveloperMethod, request: DeveloperRequest, ticket: UUID) throws {
        guard let workspace else { throw Self.closed }
        guard let tool = LoomDeveloperHooks.screenTool else {
            throw DeveloperBridgeError("unavailable", "This Telegram build can't change its own screens.")
        }
        let arguments = try Self.screenArguments(operation, request.params)
        if operation.changesScreen, let id = arguments["id"] as? String, workspace.editingScreen == id, workspace.dirty {
            throw DeveloperBridgeError("unsaved_changes", "Save or discard the open editor's changes to \(id) before changing it from a tool.")
        }
        tool("loom_" + operation.rawValue, arguments) { [weak self] output in
            guard let self, self.active, self.pending[ticket] != nil else { return }
            do {
                _ = try self.pairings.authorize(request)
                if output["ok"] as? Bool == false {
                    throw DeveloperBridgeError("screen_refused", String((output["error"] as? String ?? "The screen tool failed.").prefix(1500)))
                }
                var result = output
                result["ok"] = nil
                guard JSONSerialization.isValidJSONObject(result) else { throw DeveloperBridgeError("invalid_response", "The screen tool returned a non-JSON value.") }
                self.finish(ticket, response: DeveloperWire.response(id: request.id, result: result))
            } catch { self.finish(ticket, response: DeveloperWire.failure(id: request.id, error)) }
        }
    }

    private func openFolder(_ request: DeveloperRequest, ticket: UUID) throws {
        guard let workspace else { throw Self.closed }
        guard folderRequest == nil, pairing == nil else { throw DeveloperBridgeError("busy", "A user decision is already pending.") }
        guard let path = request.params["path"], path.hasPrefix("/") else { throw DeveloperBridgeError("invalid_path", "Supply an absolute folder path.") }
        let url = try workspace.projects.toolFolder(URL(fileURLWithPath: path, isDirectory: true))
        folderRequest = ticket
        cancelFolder = try workspace.chooseToolFolder(url) { [weak self, weak workspace] selected in
            guard let self, self.folderRequest == ticket else { return }
            self.folderRequest = nil
            self.cancelFolder = nil
            guard let workspace, self.active, self.pending[ticket] != nil else { return }
            do {
                _ = try self.pairings.authorize(request)
                guard let selected, try workspace.projects.toolFolder(selected).path == url.path else {
                    throw DeveloperBridgeError("denied", "Select the requested project folder to allow access.")
                }
                guard !workspace.dirty else { throw DeveloperBridgeError("unsaved_changes", "Save the open editor before opening another project.") }
                let linked = try workspace.projects.link(selected, forTool: true)
                _ = try self.project(linked.key)
                try workspace.projects.grantFolder(linked.key, to: self.pairings.tool(for: request.token), paired: Set(self.pairings.tools.map(\.identifier)))
                workspace.open(linked.key, check: true)
                self.finish(ticket, response: DeveloperWire.response(id: request.id, result: self.describe(linked)))
            } catch { self.finish(ticket, response: DeveloperWire.failure(id: request.id, error)) }
        }
    }

    private func inspect(_ operation: DeveloperMethod, request: DeveloperRequest, ticket: UUID) throws {
        guard let workspace else { throw Self.closed }
        guard !inspecting else { throw DeveloperBridgeError("busy", "A project inspection is already running.") }
        let key = request.params["project"] ?? ""
        let files = try workspace.projects.files(key)
        inspecting = true
        inspectionQueue.async { [weak self] in
            let result: Result<Any, Error> = Result {
                if operation == .diagnostics { return LoomDeveloperInspection.diagnostics(files) }
                return try LoomPluginPackage(files: LoomDeveloperProjects.packageFiles(files), development: true, compile: LoomPluginPackage.compileIsolated)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                defer { self.inspecting = false }
                guard self.active, self.pending[ticket] != nil else { return }
                do {
                    _ = try self.pairings.authorize(request)
                    try self.checkAccess(key, token: request.token)
                    let value = try result.get()
                    let output: Any
                    if let package = value as? LoomPluginPackage {
                        output = try LoomDeveloperInspection.preview(package, screenshot: operation == .screenshot)
                    } else { output = value }
                    _ = try self.pairings.authorize(request)
                    self.finish(ticket, response: DeveloperWire.response(id: request.id, result: output))
                } catch { self.finish(ticket, response: DeveloperWire.failure(id: request.id, error)) }
            }
        }
    }
}
#endif
