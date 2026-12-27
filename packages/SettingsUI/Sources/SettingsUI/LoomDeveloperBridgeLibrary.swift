#if !APP_STORE
import Foundation
import AssistantStudio
import LoomUI; import PlatformServices
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomTools
import LoomDeveloperBridge
import LoomPlugins

protocol LoomDeveloperBridgeWorkspace: AnyObject {
    var projects: LoomDeveloperProjects { get }
    var runner: LoomDeveloperRunner { get }
    var key: String? { get }
    var dirty: Bool { get }
    var path: String { get set }
    var editingScreen: String? { get }
    func open(_ key: String, check: Bool)
    func load()
    func publish()
    func closeWindow()
    func chooseToolFolder(_ url: URL, completion: @escaping (URL?) -> Void) throws -> () -> Void
    func recordAssistantChange(_ written: [String], before: [String: Data], after: [String: Data], key: String)
}

extension LoomDeveloperWorkspace: LoomDeveloperBridgeWorkspace {
    var editingScreen: String? {
        guard kind == .screen, let key else { return nil }
        return LoomDeveloperKind.id(key)
    }

    func closeWindow() { LoomDeveloperWindow.discardAndClose(self) }

    func chooseToolFolder(_ url: URL, completion: @escaping (URL?) -> Void) throws -> () -> Void {
        let request = PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true, allowsMultipleSelection: false, directoryURL: url,
                                               message: L.loomDeveloper.toolsOpenFolder(url.path))
        Platform.current.application.requestUserAttention(.informational)
        let target: PlatformWindow = window ?? context.window
        let panel = Platform.current.filePanels.open(request, host: target.hasSheet ? .floating : .sheet(window: target)) { response in
            completion(response.value?.first)
        }
        return { panel.cancel() }
    }
}

struct LoomDeveloperPairingRequest: Equatable {
    let ticket: String
    let name: String
    let replacing: Bool
    let allowReady: Bool
}

enum LoomDeveloperPairingDecision {
    case allow
    case always
    case deny
}

final class LoomDeveloperBridgeLibrary {
    typealias Parser = (Data, @escaping (String?, String?, String?, [String: String]?) -> Void) -> Void
    private let resolveWorkspace: (Bool) -> LoomDeveloperBridgeWorkspace?
    private var workspace: LoomDeveloperBridgeWorkspace? { resolveWorkspace(true) }
    private let parse: Parser
    private let inspectionQueue: DispatchQueue
    private let compile: LoomPluginPackage.Compile
    private let pairings: DeveloperPairings
    private var listener: DeveloperListener?
    private var pending: [UUID: ([String: Any]) -> Void] = [:]
    private var pairing: (ticket: UUID, request: DeveloperRequest)?
    private let uptime: () -> TimeInterval
    private let schedule: (TimeInterval, @escaping () -> Void) -> Void
    private var allowReady = false
    private var nextPairing: TimeInterval = 0
    private var denials = 0
    private var folderRequest: UUID?
    private var cancelFolder: (() -> Void)?
    private var inspecting = false, active = true
    var onChange: (() -> Void)?
    var isLocked: () -> Bool = { false }

    init(workspace: @escaping (_ create: Bool) -> LoomDeveloperBridgeWorkspace?, pairings: DeveloperPairings? = nil, endpoint: URL? = nil,
         parse: @escaping Parser = LoomCompilerClient.shared.parseDeveloperRequest,
         inspectionQueue: DispatchQueue = .global(qos: .userInitiated), compile: @escaping LoomPluginPackage.Compile = LoomPluginPackage.compileIsolated,
         uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void = { delay, action in
             DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: action)
         }) throws {
        self.parse = parse
        self.inspectionQueue = inspectionQueue
        self.compile = compile
        self.uptime = uptime
        self.schedule = schedule
        resolveWorkspace = workspace
        let endpoint = try endpoint ?? DeveloperEndpoint.server()
        weak var bridge: LoomDeveloperBridgeLibrary?
        listener = try DeveloperListener(url: endpoint) { bytes, reply in
            guard let bridge else { return reply(DeveloperWire.failure(id: nil, Self.closed)) }
            bridge.receive(bytes, reply: reply)
        }
        self.pairings = try pairings ?? DeveloperPairings(folder: DeveloperDirectory.privateFolder(endpoint.deletingLastPathComponent()))
        bridge = self
    }

    private static var closed: DeveloperBridgeError {
        DeveloperBridgeError("closed", "AI tools are off in Telegram. Turn on Allow AI Tools in Settings > General > Connect AI Tools and try again.")
    }

    private static var locked: DeveloperBridgeError {
        DeveloperBridgeError("locked", "Telegram is locked with a passcode. Unlock Telegram and try again.")
    }

    var pairingRequest: LoomDeveloperPairingRequest? {
        guard let pairing else { return nil }
        let name = pairing.request.params["name"] ?? ""
        return LoomDeveloperPairingRequest(ticket: pairing.ticket.uuidString, name: name, replacing: pairings.tools.contains { $0.name == name }, allowReady: allowReady)
    }

    private func changed() { onChange?() }

    func resetDenials() {
        denials = 0
        nextPairing = 0
    }

    func cancelPairing() {
        guard let pairing else { return }
        finish(pairing.ticket, response: DeveloperWire.failure(id: pairing.request.id, Self.locked))
    }

    func stop() {
        guard active else { return }
        active = false
        let hadPairing = pairing != nil
        pairing = nil
        cancelFolder?()
        cancelFolder = nil
        let replies = pending.values
        pending.removeAll()
        for reply in replies { reply(DeveloperWire.failure(id: nil, Self.closed)) }
        listener?.stop()
        listener = nil
        if hadPairing { changed() }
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
            changed()
        }
        if folderRequest == ticket {
            folderRequest = nil
            cancelFolder?()
            cancelFolder = nil
        }
        reply(response)
    }

    private func complete(_ ticket: UUID, _ request: DeveloperRequest, authorize: Bool = true, _ result: () throws -> Any) {
        guard active, pending[ticket] != nil else { return }
        do {
            if authorize { _ = try pairings.authorize(request) }
            finish(ticket, response: DeveloperWire.response(id: request.id, result: try result()))
        } catch { finish(ticket, response: DeveloperWire.failure(id: request.id, error)) }
    }

    func decidePairing(ticket: String, decision: LoomDeveloperPairingDecision) {
        guard let pairing, pairing.ticket.uuidString == ticket else { return }
        let response: [String: Any]
        do {
            guard decision != .deny else {
                denials += 1
                nextPairing = uptime() + 60
                throw DeveloperBridgeError("denied", "Pairing was denied.")
            }
            guard allowReady else { return }
            let token = try pairings.allow(pairing.request.params["name"] ?? "", remember: decision == .always)
            response = DeveloperWire.response(id: pairing.request.id, result: ["token": token])
        } catch { response = DeveloperWire.failure(id: pairing.request.id, error) }
        finish(pairing.ticket, response: response)
    }

    func remove(_ name: String) throws {
        defer { changed() }
        try pairings.remove(name)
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
        if operation != .hello && isLocked() { throw Self.locked }
        if operation == .hello {
            return finish(ticket, response: DeveloperWire.response(id: request.id, result: ["version": 1, "name": "Loom Developer", "requestLimit": DeveloperWire.frameLimit, "fileLimit": DeveloperWire.fileLimit]))
        }
        if operation == .pair { return try pair(request, ticket: ticket) }
        if operation == .check, request.params["project"] == nil, request.params["skin"] == nil { return try checkDocument(request, ticket: ticket) }
        if DeveloperMethod.skinMethods.contains(operation) || operation == .check && request.params["skin"] != nil {
            let drafts = try pairings.skinDrafts(for: request.token)
            try TelegramSkins.shared.perform(operation == .check ? .skin_validate : operation, params: request.params.filter { operation != .check || $0.key == "skin" }, drafts: drafts) { [weak self] result in
                guard let self else { return }
                self.complete(ticket, request) {
                    guard !self.isLocked() else { throw Self.locked }
                    return try result()
                }
            }
            return
        }
        if DeveloperMethod.lookupMethods.contains(operation) {
            if operation == .docs { docs(request, ticket: ticket) } else { lookup(operation, request: request, ticket: ticket) }
            return
        }
        if DeveloperMethod.appMethods.contains(operation) { return try dispatchTool(operation, request: request, ticket: ticket, app: true) }
        if DeveloperMethod.screenMethods.contains(operation) || (operation == .tree && request.params["screen"] != nil) { return try dispatchTool(operation, request: request, ticket: ticket, app: false) }
        guard let workspace else { throw Self.closed }
        let params = request.params
        let key = params["project"] ?? ""
        if [.create_project, .open_folder, .run].contains(operation), workspace.dirty {
            throw DeveloperBridgeError("unsaved_changes", "Save the open editor before switching projects from a tool.")
        }
        if operation.required.contains("project") || operation == .check {
            try checkAccess(key, token: request.token)
            _ = try project(key)
        }
        let result: Any
        switch operation {
        case .hello, .pair, .docs, .examples, .component, .api,
             .skin_create, .skin_list, .skin_read, .skin_set_tokens, .skin_override, .skin_add_screen,
             .skin_preview, .skin_screenshot, .skin_validate, .skin_export, .skin_reset, .skin_import, .skin_contracts, .skin_delete, .skin_history, .skin_undo, .skin_redo, .skin_goto:
            return
        case .list_projects:
            let tool = try pairings.tool(for: request.token)
            let projects = try visibleProjects(for: tool)
            workspace.projects.afterPreparingManifests(projects) { [weak self] in
                guard let self else { return }
                self.complete(ticket, request) { try self.visibleProjects(for: tool).map(self.describe) }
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
            guard bytes != nil else { return finish(ticket, response: DeveloperWire.response(id: request.id, result: ["project": key, "path": path])) }
            return try checkProject(request, ticket: ticket, path: path)
        case .check:
            return try checkProject(request, ticket: ticket)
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
        case .why, .diff, .query, .budget, .graph, .record_start, .record_stop, .replay, .step, .ast, .previews, .contract_test, .task, .list_screens, .current_screen, .read_screen, .edit_screen, .write_screen, .revert_screen,
             .read_components, .write_components, .history, .undo, .redo, .goto, .design_review,
             .list_apps, .create_app, .read_app, .write_app, .run_app, .stop_app, .inspect_app:
            return
        }
        finish(ticket, response: DeveloperWire.response(id: request.id, result: result))
    }

    private func pair(_ request: DeveloperRequest, ticket: UUID) throws {
        guard pairing == nil, folderRequest == nil else { throw DeveloperBridgeError("busy", "A user decision is already pending.") }
        guard denials < 3 else { throw DeveloperBridgeError("cooldown", "Open Loom Developer, or turn Allow AI Tools off and on in Settings > General > Connect AI Tools, to pair another tool.") }
        guard uptime() >= nextPairing else { throw DeveloperBridgeError("cooldown", "Wait one minute after denying a pairing.") }
        pairing = (ticket, request)
        allowReady = false
        changed()
        schedule(1) { [weak self] in
            guard let self, self.pairing?.ticket == ticket else { return }
            self.allowReady = true
            self.changed()
        }
    }

    private func docs(_ request: DeveloperRequest, ticket: UUID) {
        let query = request.params["query"] ?? ""
        let fallback = { LoomDocs.lookup(query) ?? LoomDocs.lookup("search " + query) ?? "No matching Loom documentation." }
        guard let tool = LoomDeveloperHooks.screenTool else {
            return finish(ticket, response: DeveloperWire.response(id: request.id, result: fallback()))
        }
        tool("loom_docs", ["topic": query]) { [weak self] output in
            self?.complete(ticket, request, authorize: false) { output["text"] as? String ?? fallback() }
        }
    }

    private func lookup(_ operation: DeveloperMethod, request: DeveloperRequest, ticket: UUID) {
        let params = request.params
        inspectionQueue.async { [weak self] in
            let output = Self.lookup(operation, params)
            DispatchQueue.main.async {
                self?.complete(ticket, request, authorize: false) { output }
            }
        }
    }

    static func lookup(_ operation: DeveloperMethod, _ params: [String: String]) -> [String: Any] {
        let limit = params["limit"].flatMap { Int($0) }
        switch operation {
        case .examples: return LoomAgentDocs.examples(params["query"] ?? "", limit: limit ?? 12)
        case .component: return LoomAgentDocs.component(params["name"] ?? "")
        default: return LoomAgentDocs.api(params["query"] ?? "", limit: min(20, limit ?? 8))
        }
    }

    static func screenArguments(_ operation: DeveloperMethod, _ params: [String: String]) throws -> [String: Any] {
        var arguments: [String: Any] = [:]
        for (key, value) in params {
            switch key {
            case "anonymize", "discard", "dry_run": arguments[key] = value == "true"
            case "budget", "seconds", "step", "limit", "offset", "to", "points", "color", "tokens", "width", "steps", "version":
                guard let number = Int(value) else { throw DeveloperBridgeError("invalid_params", "\(key) must be a whole number.") }
                arguments[key] = number
            case "variants", "edits":
                guard let decoded = LoomJSON.decodeUTF8(Data(value.utf8), maxBytes: DeveloperWire.screenLimit, maxNodes: 4096, maxDepth: 8),
                      let items = decoded.json as? [[String: Any]], (1...(key == "variants" ? 12 : 64)).contains(items.count) else {
                    throw DeveloperBridgeError("invalid_params", "Expected a bounded list of objects.")
                }
                if key == "edits" {
                    guard let edits = items as? [[String: String]], edits.allSatisfy({ $0["op"] != nil || ($0["old"] != nil && Set($0.keys).isSubset(of: ["old", "new"])) }) else {
                        throw DeveloperBridgeError("invalid_params", "Use structural operations or old/new text pairs.")
                    }
                }
                arguments[key] = items
            default: arguments[key] = value
            }
        }
        if operation == .task { arguments["id"] = arguments["screen"] }
        if operation == .ast || operation == .edit_screen || operation == .write_screen { arguments["apply"] = true }
        return arguments
    }

    private func dispatchTool(_ operation: DeveloperMethod, request: DeveloperRequest, ticket: UUID, app: Bool) throws {
        let kind = app ? "app" : "screen"
        guard let tool = app ? LoomDeveloperHooks.appTool : LoomDeveloperHooks.screenTool else {
            throw DeveloperBridgeError("unavailable", "The \(kind) tool is unavailable.")
        }
        let arguments: [String: Any] = try app ? request.params : Self.screenArguments(operation, request.params)
        if operation.changesScreen, let id = arguments["id"] as? String { try requireSaved(screen: id) }
        tool("loom_" + operation.rawValue, arguments) { [weak self] output in
            self?.complete(ticket, request) { try Self.answer(output, kind) }
        }
    }

    private static func answer(_ output: [String: Any], _ kind: String) throws -> [String: Any] {
        if output["ok"] as? Bool == false {
            throw DeveloperBridgeError("\(kind)_refused", String((output["error"] as? String ?? "The \(kind) tool failed.").prefix(1500)))
        }
        var result = output
        result["ok"] = nil
        guard JSONSerialization.isValidJSONObject(result) else { throw DeveloperBridgeError("invalid_response", "The \(kind) tool returned a non-JSON value.") }
        return result
    }

    private func checkDocument(_ request: DeveloperRequest, ticket: UUID) throws {
        let kind = request.params["app"] == nil ? "screen" : "app", target = kind == "app" ? "app" : "id"
        let id = request.params[kind] ?? "", writes = request.params["fix"] == "true" && request.params["dry_run"] != "true"
        guard let tool = kind == "app" ? LoomDeveloperHooks.appTool : LoomDeveloperHooks.screenTool else { throw DeveloperBridgeError("unavailable", "The \(kind) tool is unavailable.") }
        tool("loom_check", [target: id, "fix": request.params["fix"] == "true"]) { [weak self] output in
            guard let self else { return }
            var found = output
            let source = found.removeValue(forKey: "source") as? String
            guard writes, output["ok"] as? Bool != false, let source, (output["repaired"] as? [Any])?.isEmpty == false else {
                return self.complete(ticket, request) { try Self.answer(found, kind) }
            }
            do {
                _ = try self.pairings.authorize(request)
                guard !self.isLocked() else { throw Self.locked }
                if kind == "screen" { try self.requireSaved(screen: id) }
            } catch { return self.complete(ticket, request) { throw error } }
            tool("loom_write_" + kind, [target: id, "source": source, "request": "Repair what loom_check found", "apply": true]) { [weak self] written in
                self?.complete(ticket, request) { try Self.answer(found, kind).merging(Self.answer(written, kind)) { _, written in written } }
            }
        }
    }

    private func checkProject(_ request: DeveloperRequest, ticket: UUID, path: String? = nil) throws {
        guard let workspace else { throw Self.closed }
        let key = request.params["project"] ?? "", fix = request.params["fix"] == "true", files = try workspace.projects.files(key)
        inspectionQueue.async { [weak self, compile] in
            let check = LoomProjectCheck(files, fix: fix, compile: compile)
            DispatchQueue.main.async {
                self?.complete(ticket, request) {
                    guard let self else { throw Self.closed }
                    try self.checkAccess(key, token: request.token)
                    if let path { return ["project": key, "path": path, "findings": check.issues.filter { $0.file == path }.map(\.dictionary)] }
                    if request.params["dry_run"] != "true" { try self.write(check.changed, to: key, checked: files, token: request.token) }
                    return check.answer.merging(["project": key]) { own, _ in own }
                }
            }
        }
    }

    private func write(_ changed: [String: Data], to key: String, checked: [String: Data], token: String?) throws {
        guard let workspace, !changed.isEmpty else { return }
        guard !isLocked() else { throw Self.locked }
        let now = try workspace.projects.files(key)
        guard changed.keys.allSatisfy({ now[$0] == checked[$0] }) else { throw DeveloperBridgeError("changed", "The project changed during the check. Check it again.") }
        for (path, bytes) in changed.sorted(by: { $0.key < $1.key }) {
            try workspace.projects.changeToolFile(key, path: path, bytes: bytes) { try prepareMutation(key, token: token) }
        }
        workspace.recordAssistantChange(changed.keys.sorted(), before: checked, after: checked.merging(changed) { _, new in new }, key: key)
    }

    private func requireSaved(screen id: String) throws {
        if let workspace = resolveWorkspace(false), workspace.editingScreen == id, workspace.dirty {
            throw DeveloperBridgeError("unsaved_changes", "Save or discard the open editor's changes to \(id) before changing it from a tool.")
        }
    }

    private func openFolder(_ request: DeveloperRequest, ticket: UUID) throws {
        guard let workspace else { throw Self.closed }
        guard folderRequest == nil, pairing == nil else { throw DeveloperBridgeError("busy", "A user decision is already pending.") }
        guard let path = request.params["path"], PlatformShareMessage.isAbsolutePath(path) else { throw DeveloperBridgeError("invalid_path", "Supply an absolute folder path.") }
        let url = try workspace.projects.toolFolder(URL(fileURLWithPath: path, isDirectory: true))
        folderRequest = ticket
        cancelFolder = try workspace.chooseToolFolder(url) { [weak self, weak workspace] selected in
            guard let self, self.folderRequest == ticket else { return }
            self.folderRequest = nil
            self.cancelFolder = nil
            guard let workspace else { return }
            self.complete(ticket, request) {
                guard let selected, try workspace.projects.toolFolder(selected).path == url.path else {
                    throw DeveloperBridgeError("denied", "Select the requested project folder to allow access.")
                }
                guard !workspace.dirty else { throw DeveloperBridgeError("unsaved_changes", "Save the open editor before opening another project.") }
                let linked = try workspace.projects.link(selected, forTool: true)
                _ = try self.project(linked.key)
                try workspace.projects.grantFolder(linked.key, to: self.pairings.tool(for: request.token), paired: Set(self.pairings.tools.map(\.identifier)))
                workspace.open(linked.key, check: true)
                return self.describe(linked)
            }
        }
    }

    private func inspect(_ operation: DeveloperMethod, request: DeveloperRequest, ticket: UUID) throws {
        guard let workspace else { throw Self.closed }
        guard !inspecting else { throw DeveloperBridgeError("busy", "A project inspection is already running.") }
        let key = request.params["project"] ?? ""
        let files = try workspace.projects.files(key)
        inspecting = true
        inspectionQueue.async { [weak self, compile] in
            let result: Result<Any, Error> = Result {
                if operation == .diagnostics { return LoomProjectCheck(files, compile: compile).issues.map(\.dictionary) }
                return try LoomPluginPackage(files: LoomDeveloperProjects.packageFiles(files), development: true, compile: compile)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                defer { self.inspecting = false }
                self.complete(ticket, request) {
                    try self.checkAccess(key, token: request.token)
                    let value = try result.get()
                    let output: Any
                    if let package = value as? LoomPluginPackage {
                        output = try LoomDeveloperInspection.preview(package, screenshot: operation == .screenshot, params: request.params)
                    } else { output = value }
                    _ = try self.pairings.authorize(request)
                    return output
                }
            }
        }
    }
}
#endif
