import AppKit
import Foundation
import LoomCompiler
import LoomCompilerXPC
import LoomCore
@_spi(AssistantStudio) import LoomPlugins
@_spi(LoomTools) import LoomUI

public protocol AssistantStudioPresenter: AnyObject {
    func install(_ plan: LoomPluginInstall, attribution: String, completion: @escaping (Result<Set<String>, Error>) -> Void)
    func requestGrant(plugin id: String, grant: String, completion: @escaping (Bool) -> Void)
    func confirm(title: String, text: String, action: String, completion: @escaping (Bool) -> Void)
    func studioDidChange()
}

public struct AssistantStudioEnvironment {
    public var root: URL
    public var renderDirectory: URL
    public var registry: () -> LoomPluginRegistry?
    public var runtime: () -> LoomPluginRuntime?
    public var compile: LoomPluginPackage.Compile
    public var compileBubble: LoomPluginPackage.Compile = LoomPluginPackage.messageCompiler
    public weak var presenter: AssistantStudioPresenter?
    public var attribution = AssistantStudio.attribution
    public var appliesPerHour = 20
    public var localize: (String) -> String = { $0 }
    public var isDraftAvailable: () -> Bool = { true }
    public var screenChangesAvailable: () -> Bool = { false }
    public var compileReportingWarnings: ((String, String, @escaping LoomModuleResolver) throws -> (Document, [String]))?
    public var allowsDraftInstallation = true
    public var editInstalled: ((String, @escaping (Result<LoomDeveloperProject, Error>) -> Void) -> Void)?

    public init(root: URL, renderDirectory: URL, registry: @escaping () -> LoomPluginRegistry?, runtime: @escaping () -> LoomPluginRuntime?,
                compile: @escaping LoomPluginPackage.Compile = LoomPluginPackage.compileIsolated, presenter: AssistantStudioPresenter?) {
        self.root = root
        self.renderDirectory = renderDirectory
        self.registry = registry
        self.runtime = runtime
        self.compile = compile
        self.presenter = presenter
    }
}

public final class AssistantStudio {
    public typealias Reply = [String: Any]

    public static let attribution = "Made by Dictator"

    public var environment: AssistantStudioEnvironment
    let drafts: DraftStore
    let ledger: BuildLedger
    let edits: StudioEditLedger
    var observers: [UUID: (StudioEvent) -> Void] = [:]
    var tested: [String: String] = [:]
    private var applies: [Date] = []
    private var pendingChange = false
    private static let consentTools: Set<String> = ["addon_apply", "addon_rollback", "addon_set_enabled", "addon_remove", "addon_request_permission"]

    public struct Prepared {
        let ledger: BuildLedger.Index
        let edits: [String: Result<[StudioEdit], StudioError>]
    }

    public static func prepare(root: URL) throws -> Prepared {
        Prepared(ledger: try BuildLedger.read(root.appendingPathComponent("history", isDirectory: true)),
                 edits: try StudioEditLedger.prepare(root: root.appendingPathComponent("edits", isDirectory: true)))
    }

    public init(environment: AssistantStudioEnvironment, prepared: Prepared? = nil) {
        self.environment = environment
        drafts = DraftStore(root: environment.root.appendingPathComponent("drafts", isDirectory: true))
        ledger = BuildLedger(root: environment.root.appendingPathComponent("history", isDirectory: true), prepared: prepared?.ledger)
        edits = StudioEditLedger(root: environment.root.appendingPathComponent("edits", isDirectory: true), prepared: prepared?.edits ?? [:])
        try? FileManager.default.createDirectory(at: drafts.root, withIntermediateDirectories: true)
        if let registry = environment.registry() { try? ledger.reconcile(with: registry) }
    }

    public var items: [StudioItem] { ledger.items }

    public func origin(of pluginID: String) -> String? {
        guard let item = ledger.item(pluginID),
              environment.registry()?.record(pluginID)?.matchesStudioBuild(ledger.digest(of: item)) == true else { return nil }
        return environment.attribution + (item.current.map { " · " + $0.summary } ?? "")
    }

    public func undo(_ id: String, completion: @escaping (Reply) -> Void = { _ in }) {
        call("addon_rollback", ["id": id], completion: completion)
    }

    public func call(_ name: String, _ params: [String: Any], completion outer: @escaping (Reply) -> Void) {
        guard environment.isDraftAvailable() else {
            outer(Self.failure(StudioError.unavailable("The developer project is unavailable")))
            return
        }
        do { try StudioToolGuard.checkParameters(params.filter { !$0.key.hasPrefix("_") }) }
        catch { outer(Self.failure(error)); return }
        notify(.toolStarted(name: name, params: params))
        let completion: (Reply) -> Void = { [weak self] reply in
            self?.notify(.toolFinished(name: name, params: params, reply: reply))
            outer(reply)
        }
        let wantsConsent = Self.consentTools.contains(name) && !(name == "addon_apply" && params.string("id").map(drafts.isLinked) == true)
        if pendingChange, wantsConsent || name == "addon_write" {
            completion(Self.failure(StudioError.unavailable("Wait for the pending Telegram review to finish")))
            return
        }
        if !pendingChange, let registry = environment.registry() {
            do { try ledger.reconcile(with: registry) }
            catch { completion(Self.failure(error)); return }
        }
        if wantsConsent { pendingChange = true }
        let complete: (Result<Reply, Error>) -> Void = { result in
            if wantsConsent { self.pendingChange = false }
            switch result {
            case let .success(reply):
                var out = reply
                out["ok"] = true
                completion(out)
            case let .failure(error):
                completion(Self.failure(error))
            }
        }
        var prepared = false
        func attempt() {
            let finish: (Result<Reply, Error>) -> Void = { [weak self] result in
                if case let .failure(pending as LoomPluginMetadataPending) = result, !prepared, self != nil {
                    prepared = true
                    LoomPluginMetadata.prepare(pending.inputs) { error in
                        if let error { complete(.failure(error)) } else { attempt() }
                    }
                    return
                }
                complete(result)
            }
            dispatch(name, params, finish)
        }
        attempt()
    }

    private func dispatch(_ name: String, _ params: [String: Any], _ finish: @escaping (Result<Reply, Error>) -> Void) {
        do {
            switch name {
            case "addon_capabilities": finish(.success(try capabilities(params)))
            case "addon_list": finish(.success(list()))
            case "addon_new": finish(.success(try create(params)))
            case "addon_read": finish(.success(try read(params)))
            case "addon_write": finish(.success(try write(params)))
            case "addon_check": finish(.success(try check(params)))
            case "addon_test": finish(.success(try test(params)))
            case "addon_preview": finish(.success(try preview(params)))
            case "addon_inspect": finish(.success(try inspect(params)))
            case "addon_history": finish(.success(try history(params)))
            case "addon_apply":
                if let reply = try runLinked(params) { finish(.success(reply)) } else { try apply(params, finish) }
            case "addon_rollback": try rollback(params, finish)
            case "addon_set_enabled": try setEnabled(params, finish)
            case "addon_remove": try remove(params, finish)
            case "addon_request_permission": try requestPermission(params, finish)
            case "addon_edit_installed": try editInstalled(params, finish)
            default: throw StudioError("unknown tool \(name); tools: \(Self.specs.map(\.name).joined(separator: ", "))")
            }
        } catch {
            finish(.failure(error))
        }
    }

    static func failure(_ error: Error) -> Reply {
        if let studio = error as? StudioFailure { return studio.reply }
        if let studio = error as? StudioError { return ["ok": false, "error": studio.description, "kind": studio.kind] }
        if let plugin = error as? LoomPluginError {
            let kind: String
            switch plugin {
            case .invalid: kind = "invalid"
            case .denied: kind = "denied"
            case .unavailable: kind = "unavailable"
            case .budget: kind = "budget"
            }
            return ["ok": false, "error": plugin.errorDescription ?? "\(plugin)", "kind": kind, "hint": hint(plugin.errorDescription ?? "")]
        }
        return ["ok": false, "error": (error as? LocalizedError)?.errorDescription ?? "\(error)", "kind": "invalid"]
    }

    static func hint(_ message: String) -> String {
        let lower = message.lowercased()
        if lower.hasPrefix("declare a write permission") {
            return "Look up the write in addon_capabilities topic telegram. Declare the narrowest matching grant with a reason in the user's language. Telegram requires user approval for each proposal."
        }
        if lower.hasPrefix("declare network domains") || lower.hasPrefix("declare link destinations") || lower.hasPrefix("undeclared permission for ") {
            return "Declare the reported permission in plugin.json. Each network host uses network:<host> and each link destination uses links:<destination>, with its own required flag and reason."
        }
        if lower.hasPrefix("declare ") {
            let permission = message.split(separator: " ").dropFirst().first.map(String.init) ?? "the permission"
            return "Add {\"id\": \"\(permission)\", \"required\": true, \"reason\": \"<why, in the user's words>\"} to permissions in plugin.json."
        }
        if lower.contains("handlers require ") {
            let permission = message.split(separator: " ").last.map(String.init) ?? "the required read permission"
            return "Add {\"id\": \"\(permission)\", \"required\": true, \"reason\": \"<why, in the user's words>\"} to permissions in plugin.json."
        }
        if lower.contains("background extensions cannot call") {
            return "Move telegram.write.*, network.get, plugin.request and plugin.openPanel calls into a foreground panel or button (sidePanel, floatingPanel, messageMenu, chatHeader). Background entries can only read data, update store and call plugin.notify."
        }
        if lower.contains("unsupported views") || lower.contains("complexity budget") {
            return "Use only \(StudioCapabilities.allowedViews.joined(separator: ", ")); no timers in actions; at most \(LoomPluginBudget.initial.nodes) nodes, \(LoomPluginBudget.initial.actions) actions, \(LoomPluginBudget.initial.sources) sources, \(LoomPluginBudget.initial.stateSlots) state slots. Split big views into components or show fewer items."
        }
        if lower.contains("background extensions require") { return "Add `on invoke(input) {}` to the document used by the background entry." }
        if lower.contains("memory budget") { return "Show fewer items: slice(list, 0, 50), ScrollView { List { … } } instead of a plain for, and keep big data out of state." }
        if lower.contains("latency budget") { return "Do less work per update: avoid big lambdas in the view, compute once in on change(name) into a state slot." }
        if lower.contains("unknown permission") { return "Look up supported permission ids in addon_capabilities. Each permission needs required and a non-empty reason." }

        if lower.contains("timer interval") { return "Set \"interval\" between 60 and 86400 seconds on the timer entry." }
        if lower.contains("invalid or duplicate link or command trigger") { return "Set a unique lowercase ASCII \"trigger\" (a-z, 0-9, -, _) on every command and link entry." }
        if lower.contains("invalid extension entry") { return "Each entry needs a unique lowercase id, an existing document id and a short title (24 characters for chatListBadge)." }
        if lower.contains("invalid entry documents") { return "Map each document id to a distinct path under documents/<name>.loom." }
        if lower.contains("invalid newmessage filter") { return "Valid newMessage filters: all, incoming, outgoing, mentions, replies, media, text, private, groups, channels, bots." }
        if lower.contains("invalid call filter") { return "Valid call filters: all, incoming, missed, group." }
        return "Fix the reported problem and run addon_check again."
    }

    static func compileHint(_ message: String) -> String {
        let lower = message.lowercased()
        if lower.contains("chart") {
            return "Check the Chart syntax in the language reference, or use PieChart for shares or Rectangle().frame(width:) bars inside HStack/VStack."
        }
        if lower.contains("unknown") && (lower.contains("telegram") || lower.contains("store") || lower.contains("plugin") || lower.contains("network")) {
            return "Add the matching import (import telegram, import store, import plugin or import network) at the top of the file."
        }
        if lower.contains("key") && lower.contains("for") {
            return "Every for loop needs a stable key expression: `for item in items key item.id { … }`."
        }
        if lower.contains("await") {
            return "Call async functions (telegram.write.*, network.get, plugin.request) with `await` inside an action handler wrapped in `try { … } catch err { … }`."
        }
        return "Fix the source at that line (see addon_capabilities topic language or views) and run addon_check again."
    }

    private func capabilities(_ params: [String: Any]) throws -> Reply {
        let part = max(1, Int(params.number("part") ?? 1))
        if let id = params.string("id") {
            guard let text = StudioDocs.read(id, part: part) else {
                throw StudioError("no section \(id); find section ids with addon_capabilities(query: \"<english words>\")")
            }
            return ["id": id, "text": text]
        }
        if let query = params.string("query") {
            return StudioCapabilities.search(query)
        }
        let topic = params.string("topic") ?? "overview"
        guard let text = StudioCapabilities.text(topic) else {
            throw StudioError("unknown topic \(topic); topics: \(StudioCapabilities.topics.joined(separator: ", "))")
        }
        return StudioDocs.topic(topic, text, part: part)
    }

    private func list() -> Reply {
        let registry = environment.registry()
        let made: [[String: Any]] = ledger.items.map { item in
            var out: [String: Any] = ["id": item.id, "kind": "plugin", "name": item.name, "versions": item.versions.count,
                                      "version": item.current?.version ?? "", "summary": item.current?.summary ?? "", "removed": item.removed]
            if let record = registry?.record(item.id), origin(of: item.id) != nil {
                out["enabled"] = record.enabled
                out["notice"] = record.notice ?? NSNull()
                out["granted"] = record.grants.sorted()
                out["declined"] = record.manifest.requestedGrants.subtracting(record.grants).sorted()
                out["places"] = record.manifest.places(localize: environment.localize)
            }
            return out
        }
        let draftIDs = drafts.ids()
        let draftsOut: [[String: Any]] = draftIDs.map { id in
            let files = (try? drafts.files(id)) ?? [:]
            return ["id": id, "files": files.keys.sorted(), "tested": tested[id] == LoomPluginPackage.hash(files), "applied": ledger.item(id) != nil]
        }
        let others: [[String: Any]] = (registry?.records ?? []).filter { origin(of: $0.manifest.id) == nil }.map {
            ["id": $0.manifest.id, "name": $0.manifest.name, "author": $0.manifest.author, "enabled": $0.enabled, "modified": $0.origin != nil]
        }
        return ["made_by_assistant": made, "drafts": draftsOut, "other_installed": others, "screen_changes_available": environment.screenChangesAvailable(),
                "plugins_available": environment.runtime()?.available ?? false]
    }

    private func create(_ params: [String: Any]) throws -> Reply {
        let kind = try params.required("kind")
        guard let template = StudioTemplates.template(kind) else {
            throw StudioError("unknown kind \(kind); kinds: \(StudioTemplates.kinds.map(\.kind).joined(separator: ", "))")
        }
        let name = String(try params.required("name").prefix(60))
        let id = params.string("id") ?? "assistant." + DraftStore.slug(name)
        guard DraftStore.validPluginID(id) else { throw StudioError("id must look like assistant.<lowercase-name>") }
        guard !drafts.exists(id), ledger.item(id) == nil else {
            throw StudioError("\(id) already exists; change it with addon_read and addon_write, or pass another id", kind: "exists")
        }
        try ensureNotForeign(id)
        let files = template.files(id: id, name: name, title: name)
        let after = try drafts.updated(id, files: [:], changes: files.mapValues { Data($0.utf8) })
        let edit = try edits.record(id, actor: "assistant", summary: "Started from the \(kind) starter", before: [:], after: after) {
            try drafts.replace(id, files: after)
        }
        notify(.draftChanged(id: id, actor: "assistant"))
        var out: Reply = ["id": id, "kind": kind, "files": files, "next": "Edit documents/main.loom, plugin.json and tests/main.test.loom with addon_write, then addon_check, addon_test, addon_preview and addon_apply."]
        if let edit { out["edit_seq"] = edit.seq }
        return out
    }

    func ensureNotForeign(_ id: String) throws {
        if drafts.isLinked(id) { return }
        if let record = environment.registry()?.record(id), origin(of: id) == nil {
            throw StudioError.denied("an add-on \"\(record.manifest.name)\" with id \(id) is installed and wasn't made by the assistant; use another id")
        }
    }

    private func pluginID(_ params: [String: Any]) throws -> String {
        let id = try params.required("id")
        if id.hasPrefix("screen:") {
            throw StudioError.unavailable("The assistant can build add-ons through Telegram's extension points.")
        }
        guard DraftStore.validPluginID(id) || drafts.isLinked(id) else { throw StudioError("id must look like assistant.<lowercase-name>") }
        return id
    }

    private var linkedRuns: [String: () -> Void] = [:]

    private var linkedChanges: [String: (_ written: [String], _ before: [String: Data], _ after: [String: Data]) -> Void] = [:]

    public func link(project id: String, folder: URL, run: @escaping () -> Void,
                     changed: ((_ written: [String], _ before: [String: Data], _ after: [String: Data]) -> Void)? = nil) {
        drafts.linked[id] = folder
        linkedRuns[id] = run
        linkedChanges[id] = changed
    }

    public func unlink(project id: String) {
        drafts.linked[id] = nil
        linkedRuns[id] = nil
        linkedChanges[id] = nil
    }

    private func editInstalled(_ params: [String: Any], _ finish: @escaping (Result<Reply, Error>) -> Void) throws {
        guard let id = params.string("id"), !id.isEmpty, id.utf8.count <= 100 else { throw StudioError("id is required") }
        guard let edit = environment.editInstalled else { throw StudioError.unavailable("Telegram can't open Loom Developer right now") }
        edit(id) { result in
            finish(result.map { project in
                ["id": project.pluginID, "name": project.name, "folder": project.folder.path,
                 "note": "Opened in Loom Developer as the user's edited copy. Use addon_read and addon_write with this id while the project is open there; the user's Run reloads it."]
            })
        }
    }

    private func runLinked(_ params: [String: Any]) throws -> Reply? {
        guard let id = params.string("id"), drafts.isLinked(id), let run = linkedRuns[id] else { return nil }
        run()
        return ["id": id, "running": true, "note": "Loom Developer installs the project as a development plugin, opens its entry and reloads it after every addon_write; no confirmation is needed."]
    }

    private func seededFiles(_ id: String) throws -> [String: Data] {
        if drafts.exists(id) { return try drafts.files(id) }
        if let item = ledger.item(id), let version = item.current?.version, let snapshot = ledger.snapshot(id, version: version) {
            return snapshot
        }
        throw StudioError("no draft \(id); create it with addon_new or addon_write", kind: "missing")
    }

    private func read(_ params: [String: Any]) throws -> Reply {
        let id = try pluginID(params)
        var files: [String: String]
        var note: String?
        if drafts.exists(id) {
            files = try drafts.texts(id).filter { !$0.key.hasPrefix("assets/") }
        } else if let item = ledger.item(id), let version = item.current?.version, let snapshot = ledger.snapshot(id, version: version) {
            files = snapshot.mapValues { String(decoding: $0, as: UTF8.self) }
            note = "No draft; this is applied version \(version). addon_write starts a draft from it."
        } else {
            throw StudioError("no draft or add-on \(id); see addon_list", kind: "missing")
        }
        if let path = params.string("path") {
            guard let text = files[path] else { throw StudioError("\(path) is not in \(id); files: \(files.keys.sorted().joined(separator: ", "))") }
            files = [path: text]
        }
        var out: Reply = ["id": id, "files": files]
        if let note { out["note"] = note }
        if let item = ledger.item(id) { out["applied_version"] = item.current?.version ?? "" }
        return out
    }

    private func write(_ params: [String: Any]) throws -> Reply {
        let id = try pluginID(params)
        guard let raw = params["files"] as? [String: Any], !raw.isEmpty else { throw StudioError("pass files: {\"documents/main.loom\": \"…\"}") }
        var changes: [String: String?] = [:]
        if let asset = raw.keys.first(where: { $0.hasPrefix("assets/") }) {
            throw StudioError.denied("\(asset): images are added by the user in the developer window, not written as text")
        }
        for (path, value) in raw {
            if value is NSNull { changes[path] = .some(nil) }
            else if let text = value as? String { changes[path] = text }
            else { throw StudioError("\(path): pass the file text as a string, or null to delete it") }
        }
        try ensureNotForeign(id)
        let hasDraft = drafts.exists(id)
        let before = hasDraft ? try drafts.files(id) : [:]
        let base = hasDraft ? before : ledger.item(id)?.current.flatMap { ledger.snapshot(id, version: $0.version) } ?? [:]
        let after = try drafts.updated(id, files: base,
                                       changes: changes.mapValues { $0.map { Data($0.utf8) } })
        let written = changes.keys.sorted()
        let edit: StudioEdit?
        if drafts.isLinked(id) {
            try drafts.replace(id, files: after)
            linkedChanges[id]?(written, before, after)
            edit = nil
        } else {
            edit = try edits.record(id, actor: "assistant", summary: "Edited " + written.joined(separator: ", "), before: before, after: after) {
                try drafts.replace(id, files: after)
            }
        }
        notify(.draftChanged(id: id, actor: "assistant"))
        var out: Reply = ["id": id, "written": written, "files": after.keys.sorted(), "next": "addon_check, then addon_test."]
        if let edit { out["edit_seq"] = edit.seq }
        return out
    }

    struct StudioFailure: Error {
        let reply: Reply
    }

    func compileDocuments(_ files: [String: Data]) throws {
        guard let data = files["plugin.json"], let manifest = StudioJSON.object(data), let documents = manifest["documents"] as? [String: String] else { return }
        var errors: [[String: Any]] = []
        let entries = manifest["extensions"] as? [[String: Any]] ?? []
        let bubbles = Set(entries.filter { $0["point"] as? String == "message" }.compactMap { $0["document"] as? String })
            .subtracting(entries.filter { $0["point"] as? String != "message" }.compactMap { $0["document"] as? String })
        for (id, path) in documents.sorted(by: { $0.key < $1.key }) {
            guard let sourceData = files[path] else {
                errors.append(["file": path, "line": 0, "column": 0, "message": "missing file; plugin.json documents points to \(path)"])
                continue
            }
            let source = String(decoding: sourceData, as: UTF8.self)
            var current = path
            do {
                _ = try (bubbles.contains(id) ? environment.compileBubble : environment.compile)(source, path) { modulePath, importer in
                    let base = (importer ?? "").split(separator: "/").dropLast().joined(separator: "/")
                    let member = String((("/" + base + "/" + modulePath) as NSString).standardizingPath.dropFirst())
                    guard member.hasPrefix("documents/"), member.hasSuffix(".loom"), let text = files[member] else {
                        throw StudioError("module \(modulePath) is not in documents/")
                    }
                    current = member
                    return LoomModuleSource(id: member, text: String(decoding: text, as: UTF8.self))
                }
            } catch let error as CompileError {
                errors.append(["file": error.file ?? current, "line": error.line, "column": error.column, "message": error.message])
            } catch let error as LoomCompilation.Failure {
                errors.append(["file": current, "line": error.line, "column": error.column, "message": error.message])
            } catch {
                errors.append(["file": current, "line": 0, "column": 0, "message": (error as? LocalizedError)?.errorDescription ?? "\(error)"])
            }
        }
        if !errors.isEmpty {
            let first = errors[0]
            let msg = first["message"] as? String ?? ""
            throw StudioFailure(reply: ["ok": false, "kind": "compile", "errors": errors,
                                        "error": "\(first["file"] ?? ""):\(first["line"] ?? 0):\(first["column"] ?? 0): \(msg)",
                                        "hint": Self.compileHint(msg)])
        }
    }

    private var collectedWarnings: [String]?

    private func compileCollectingWarnings(_ source: String, _ sourceID: String, _ modules: @escaping LoomModuleResolver) throws -> Document {
        guard collectedWarnings != nil, let reporting = environment.compileReportingWarnings else {
            return try environment.compile(source, sourceID, modules)
        }
        let (document, warnings) = try reporting(source, sourceID, modules)
        collectedWarnings?.append(contentsOf: warnings)
        return document
    }

    func package(_ id: String, files: [String: Data], version: String? = nil) throws -> (LoomPluginPackage, [String: Data]) {
        let files = try stamped(id, files: files, version: version)
        try LoomPluginMetadata.require(LoomPluginPackage.metadataInputs(DraftStore.packageFiles(files)))
        try compileDocuments(files)
        do {
            let package = try LoomPluginPackage(files: DraftStore.packageFiles(files), compile: compileCollectingWarnings)
            for entry in package.manifest.extensions where entry.point.background {
                guard let doc = package.document(entry.document) else { continue }
                for name in doc.functions {
                    if name.hasPrefix("telegram.write.") || name.hasPrefix("network.") || name == "plugin.request" || name == "plugin.openPanel" {
                        throw LoomPluginError.denied("Background extensions cannot call \(name); move confirmed writes and interactive calls to a foreground panel or button")
                    }
                }
            }
            return (package, files)
        } catch let error as DecodingError {
            throw StudioError("plugin.json: " + Self.describe(error))
        }
    }

    func prepareMetadata(_ id: String) {
        guard let files = try? draftFiles(id) else { return }
        var inputs = LoomPluginPackage.metadataInputs(files)
        if let stamped = try? stamped(id, files: files, version: nil) {
            inputs += LoomPluginPackage.metadataInputs(DraftStore.packageFiles(stamped))
        }
        LoomPluginMetadata.prepare(inputs) { _ in }
    }

    private func stamped(_ id: String, files: [String: Data], version: String?) throws -> [String: Data] {
        var files = files
        guard let data = files["plugin.json"] else { throw StudioError("plugin.json is missing; start with addon_new") }
        guard var manifest = StudioJSON.object(data) else { throw StudioError("plugin.json is not valid JSON") }
        if let declared = manifest["id"] as? String, declared != id { throw StudioError("plugin.json id is \(declared) but the draft is \(id); keep them the same") }
        manifest["id"] = id
        manifest["format"] = 1
        manifest["author"] = StudioTemplates.author
        if manifest["minimumEngineVersion"] == nil { manifest["minimumEngineVersion"] = "1.0.0" }
        if manifest["permissions"] == nil { manifest["permissions"] = [Any]() }
        if let version { manifest["version"] = version } else if manifest["version"] == nil { manifest["version"] = "1.0.0" }
        files["plugin.json"] = StudioJSON.data(manifest)
        return files
    }

    static func describe(_ error: DecodingError) -> String {
        switch error {
        case let .keyNotFound(key, context): return "missing \(([key] + context.codingPath).map(\.stringValue).filter { !$0.isEmpty }.reversed().joined(separator: "."))"
        case let .typeMismatch(_, context), let .valueNotFound(_, context), let .dataCorrupted(context):
            return "\(context.codingPath.map(\.stringValue).joined(separator: ".")): \(context.debugDescription)"
        @unknown default: return "\(error)"
        }
    }

    private func check(_ params: [String: Any]) throws -> Reply {
        let id = try pluginID(params)
        collectedWarnings = []
        defer { collectedWarnings = nil }
        let (package, stamped) = try self.package(id, files: try seededFiles(id))
        let warnings = Array((collectedWarnings ?? []).prefix(20))
        let manifest = package.manifest
        if manifest.messageEntry != nil { _ = try bubbleDocument(stamped, manifest: manifest) }
        var reply: Reply = ["id": id, "compiles": true, "name": manifest.name, "permissions": manifest.requestedGrants.sorted(),
                            "places": manifest.extensions.map { ["id": $0.id, "point": $0.point.rawValue, "title": $0.title] },
                            "documents": manifest.documents.keys.sorted(), "next": "addon_test"]
        if !warnings.isEmpty {
            reply["warnings"] = warnings
            reply["next"] = "Fix these warnings with addon_write and run addon_check again, then addon_test"
        }
        return reply
    }

    private func test(_ params: [String: Any]) throws -> Reply {
        let id = try pluginID(params)
        let files = try seededFiles(id)
        let (package, stamped) = try self.package(id, files: files)
        let report = try StudioTestRunner.run(package: package, files: files, filter: params.string("filter"))
        let sandbox = try StudioSandbox(package: package)
        var smoke = sandbox.smoke()
        if let entry = package.manifest.messageEntry {
            smoke.append(StudioBubbleRenderer.smoke(try bubbleDocument(stamped, manifest: package.manifest), entry: entry))
        }
        let tests = report["tests"] as? [[String: Any]] ?? []
        let failed = report["failed"] as? Int ?? 0
        let smokeFailed = smoke.filter { $0["ok"] as? Bool != true }
        let passed = !tests.isEmpty && failed == 0 && smokeFailed.isEmpty
        if passed && params.string("filter") == nil { tested[id] = LoomPluginPackage.hash(files) } else if !passed { tested[id] = nil }
        var out: Reply = ["id": id, "passed": passed, "tests": tests, "failed": failed, "smoke": smoke,
                          "untested_documents": report["untested_documents"] ?? []]
        if tests.isEmpty { out["hint"] = "Write at least one test in tests/main.test.loom (see addon_capabilities topic tests)." }
        if let budget = smokeFailed.first(where: { $0["kind"] as? String == "budget" }) {
            out["hint"] = Self.hint(budget["error"] as? String ?? "")
        }
        return out
    }

    private func preview(_ params: [String: Any]) throws -> Reply {
        let id = try pluginID(params)
        let dark = (params.string("theme") ?? "day").lowercased().hasPrefix("n") || params.string("theme")?.lowercased() == "dark"
        let width = CGFloat(max(120, min(1200, params.number("width") ?? 360)))
        let height = CGFloat(max(80, min(1600, params.number("height") ?? 480)))
        let actions = params["actions"] as? [[String: Any]] ?? []
        let files = try seededFiles(id)
        let (package, stamped) = try self.package(id, files: files)
        if let entry = package.manifest.messageEntry, params.string("entry").map({ $0 == entry.id }) ?? (package.manifest.extensions.first { !$0.point.background }?.point == .message) {
            let bubble = StudioBubbleRenderer.render(try bubbleDocument(stamped, manifest: package.manifest), dark: dark, width: min(width, 600), actions: actions)
            defer { bubble.view.setPlaybackActive(false) }
            var out = try StudioBubbleRenderer.capture(bubble.view, directory: environment.renderDirectory, name: id.replacingOccurrences(of: ".", with: "-"))
            out["id"] = id
            out["entry"] = entry.id
            out["point"] = entry.point.rawValue
            out["theme"] = dark ? "night" : "day"
            out["grants"] = [String]()
            if !bubble.notes.isEmpty { out["notes"] = bubble.notes }
            return out
        }
        let sandbox = try StudioSandbox(package: package)
        let rendering = try sandbox.render(entryID: params.string("entry"), dark: dark, size: CGSize(width: width, height: height),
                                           payload: params.string("payload") ?? "", actions: actions)
        defer { rendering.session.cancel() }
        let capturedEvents: [[String: Any]] = rendering.session.recentEvents.suffix(30).map { event in
            ["name": event.name, "args": event.args.map { StudioJSON.any(StudioCapture.trimmed($0, depth: 0)) }]
        }
        var out = try StudioCapture.describe(rendering.view, directory: environment.renderDirectory, name: id.replacingOccurrences(of: ".", with: "-"), events: capturedEvents)
        out["id"] = id
        out["entry"] = rendering.entry.id
        out["point"] = rendering.entry.point.rawValue
        out["theme"] = dark ? "night" : "day"
        out["data"] = "sample account"
        out["reads"] = sandbox.backend.calls.map { $0.source + "(" + $0.arguments.joined(separator: ", ") + ")" }
        if !rendering.notes.isEmpty { out["notes"] = rendering.notes }
        return out
    }

    private func assistantRecord(_ id: String) throws -> (StudioItem, LoomPluginRecord?) {
        guard let item = ledger.item(id) else {
            if environment.registry()?.record(id) != nil { throw StudioError.denied("\(id) wasn't made by the assistant; it can only be changed by the user in Settings") }
            throw StudioError("\(id) hasn't been applied yet; see addon_list", kind: "missing")
        }
        try ensureNotForeign(id)
        return (item, environment.registry()?.record(id))
    }

    private func inspect(_ params: [String: Any]) throws -> Reply {
        let id = try pluginID(params)
        let (item, record) = try assistantRecord(id)
        let reads = params.flag("_reads") == true && environment.runtime()?.available == true
        var out: Reply = ["id": id, "kind": "plugin", "version": item.current?.version ?? "", "removed": item.removed]
        guard let record else { out["installed"] = false; return out }
        out["installed"] = true
        out["enabled"] = record.enabled
        out["notice"] = record.notice ?? NSNull()
        out["granted"] = record.grants.sorted()
        out["declined"] = record.manifest.requestedGrants.subtracting(record.grants).sorted()
        let iso = ISO8601DateFormatter()
        let sessions = environment.runtime()?.sessions(plugin: id) ?? []
        out["open"] = sessions.map { session -> [String: Any] in
            var entry: [String: Any] = ["point": session.context.point.rawValue]
            if reads {
                entry["events"] = session.recentEvents.suffix(30).map { event in
                    ["time": iso.string(from: event.time), "name": event.name,
                     "args": event.args.map { StudioJSON.any(StudioCapture.trimmed($0, depth: 0)) }]
                }
            }
            if let view = session.liveView {
                if reads {
                    entry["tree"] = view.agentTree(limit: 200)
                    entry["state"] = StudioCapture.state(view)
                }
                entry["perf"] = StudioCapture.perf(view)
            } else {
                entry["background"] = true
            }
            return entry
        }
        out["journal"] = (environment.registry()?.journal(id) ?? []).suffix(30).map {
            ["time": iso.string(from: $0.time), "permission": $0.permission, "operation": $0.operation, "allowed": $0.allowed]
        }
        return out
    }

    private func history(_ params: [String: Any]) throws -> Reply {
        let id = try pluginID(params)
        guard let item = ledger.item(id) else { throw StudioError("nothing applied for \(id)", kind: "missing") }
        return ["id": id, "kind": "plugin", "removed": item.removed, "versions": item.versions.map {
            ["version": $0.version, "date": ISO8601DateFormatter().string(from: $0.date), "summary": $0.summary, "permissions": $0.grants]
        }]
    }

    static func bump(_ version: String) -> String {
        let parts = version.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 3 else { return "1.0.0" }
        return "\(parts[0]).\(parts[1]).\(parts[2] + 1)"
    }

    static func newer(_ a: String, _ b: String) -> String {
        let pa = a.split(separator: ".").compactMap { Int($0) }, pb = b.split(separator: ".").compactMap { Int($0) }
        return pa.lexicographicallyPrecedes(pb) ? b : a
    }

    private func nextVersion(_ id: String) -> String {
        var latest: String?
        if let installed = environment.registry()?.record(id)?.manifest.version.description { latest = installed }
        if let last = ledger.item(id)?.current?.version { latest = latest.map { Self.newer($0, last) } ?? last }
        return latest.map(Self.bump) ?? "1.0.0"
    }

    private func spendApply() throws {
        let now = Date()
        applies = applies.filter { now.timeIntervalSince($0) < 3600 }
        guard applies.count < environment.appliesPerHour else {
            throw StudioError.budget("\(environment.appliesPerHour) changes were applied in the last hour; wait before applying more, and tell the user")
        }
        applies.append(now)
    }

    private func presenter() throws -> AssistantStudioPresenter {
        guard let presenter = environment.presenter, environment.runtime()?.available ?? false else {
            throw StudioError.unavailable("Telegram can't change add-ons right now (locked, Lockdown Mode, or hidden chats open)")
        }
        return presenter
    }

    private func stageInstall(_ package: LoomPluginPackage, summary: String, files: [String: Data]) throws -> LoomPluginInstall {
        guard let registry = environment.registry() else { throw StudioError.unavailable("The plugin registry is unavailable") }
        let plan = try registry.prepareStudioInstall(package)
        try spendApply()
        try ledger.stage(package, summary: summary, files: files)
        return plan
    }

    private func apply(_ params: [String: Any], _ finish: @escaping (Result<Reply, Error>) -> Void) throws {
        guard environment.allowsDraftInstallation else { throw StudioError.denied(environment.localize("Plugins.SignedFileHelp")) }
        let id = try pluginID(params)
        let summary = String(try params.required("summary").prefix(300))
        try StudioToolGuard.checkParameters(["summary": summary])
        try ensureNotForeign(id)
        let files = try seededFiles(id)
        guard tested[id] == LoomPluginPackage.hash(files) else {
            throw StudioError("run addon_test first: the draft changed since its last passing test", kind: "untested")
        }
        let presenter = try self.presenter()
        let version = nextVersion(id)
        let (package, stamped) = try self.package(id, files: files, version: version)
        let requested = package.manifest.requestedGrants
        let plan = try stageInstall(package, summary: summary, files: stamped)
        presenter.install(plan, attribution: environment.attribution + " · " + summary) { [weak self] result in
            guard let self else { finish(.failure(StudioError.unavailable("Telegram changed accounts"))); return }
            do { try self.reconcileHistory() }
            catch { finish(.failure(error)); return }
            switch result {
            case let .success(grants):
                self.refreshDraft(id, files: stamped, replacing: files)
                presenter.studioDidChange()
                let live = self.environment.runtime()?.sessions(plugin: id).count ?? 0
                finish(.success(["id": id, "installed": true, "version": version, "granted": grants.sorted(),
                                 "declined": requested.subtracting(grants).sorted(), "open_views_reloaded": live,
                                 "places": package.manifest.places(localize: self.environment.localize),
                                 "tell_user": "Say where it appeared in plain words; don't mention internal names."]))
            case let .failure(error):
                if let declined = error as? LoomPluginError, declined == .denied("The user declined") {
                    finish(.failure(StudioError("The user declined the install sheet. Nothing changed; don't retry unless they ask.", kind: "declined")))
                } else {
                    finish(.failure(error))
                }
            }
        }
    }

    private func rollback(_ params: [String: Any], _ finish: @escaping (Result<Reply, Error>) -> Void) throws {
        let id = try pluginID(params)
        let (item, record) = try assistantRecord(id)
        let presenter = try self.presenter()
        let target: String?
        if let version = params.string("version") {
            guard item.versions.contains(where: { $0.version == version }) else {
                throw StudioError("no version \(version); versions: \(item.versions.map(\.version).joined(separator: ", "))")
            }
            target = version
        } else if item.removed {
            target = item.current?.version
        } else {
            target = item.versions.count >= 2 ? item.versions[item.versions.count - 2].version : nil
        }
        guard let target else {
            presenter.confirm(title: "Remove \(item.name)?", text: "Undoing the first version removes it and its data. It stays in the assistant's history.", action: "Remove") { [weak self] approved in
                guard let self else { finish(.failure(StudioError.unavailable("Telegram changed accounts"))); return }
                guard approved else { finish(.failure(StudioError("The user declined. Nothing changed.", kind: "declined"))); return }
                do {
                    guard let record else { throw StudioError.unavailable("The add-on is no longer installed") }
                    let registry = try self.confirmedRegistry(for: record)
                    try registry.remove(id)
                    try self.ledger.reconcile(with: registry)
                    presenter.studioDidChange()
                    finish(.success(["id": id, "removed": true]))
                } catch { finish(.failure(error)) }
            }
            return
        }
        let currentDraft = drafts.exists(id) ? try drafts.files(id) : [:]
        guard let snapshot = ledger.snapshot(id, version: target) else { throw StudioError("version \(target) is no longer stored") }
        let version = nextVersion(id)
        let (package, stamped) = try self.package(id, files: snapshot, version: version)
        let plan = try stageInstall(package, summary: "Back to version \(target)", files: stamped)
        presenter.install(plan, attribution: environment.attribution + " · back to version \(target)") { [weak self] result in
            guard let self else { finish(.failure(StudioError.unavailable("Telegram changed accounts"))); return }
            do { try self.reconcileHistory() }
            catch { finish(.failure(error)); return }
            switch result {
            case let .success(grants):
                self.refreshDraft(id, files: stamped, replacing: currentDraft)
                presenter.studioDidChange()
                finish(.success(["id": id, "version": version, "restored": target, "granted": grants.sorted(),
                                 "open_views_reloaded": self.environment.runtime()?.sessions(plugin: id).count ?? 0]))
            case let .failure(error):
                if let declined = error as? LoomPluginError, declined == .denied("The user declined") {
                    finish(.failure(StudioError("The user declined. Nothing changed.", kind: "declined")))
                } else {
                    finish(.failure(error))
                }
            }
        }
    }

    private func setEnabled(_ params: [String: Any], _ finish: @escaping (Result<Reply, Error>) -> Void) throws {
        let id = try pluginID(params)
        guard let enabled = params.flag("enabled") else { throw StudioError("pass enabled true or false") }
        let (_, record) = try assistantRecord(id)
        guard let record else { throw StudioError("\(id) isn't installed", kind: "missing") }
        if record.enabled == enabled { finish(.success(["id": id, "enabled": enabled, "changed": false])); return }
        let presenter = try self.presenter()
        presenter.confirm(title: (enabled ? "Turn on " : "Turn off ") + record.manifest.name + "?", text: enabled ? "It starts working again." : "Its windows close and background work stops. Its data stays.", action: enabled ? "Turn On" : "Turn Off") { [weak self] approved in
            guard let self else { finish(.failure(StudioError.unavailable("Telegram changed accounts"))); return }
            guard approved else { finish(.failure(StudioError("The user declined. Nothing changed.", kind: "declined"))); return }
            do {
                try self.confirmedRegistry(for: record).setEnabled(enabled, plugin: id)
                presenter.studioDidChange()
                finish(.success(["id": id, "enabled": enabled, "changed": true]))
            } catch { finish(.failure(error)) }
        }
    }

    private func remove(_ params: [String: Any], _ finish: @escaping (Result<Reply, Error>) -> Void) throws {
        let id = try pluginID(params)
        let record: LoomPluginRecord?
        if ledger.item(id) == nil {
            try ensureNotForeign(id)
            record = nil
        } else {
            record = try assistantRecord(id).1
        }
        guard let record else {
            guard drafts.exists(id) else { throw StudioError("no add-on or draft \(id)", kind: "missing") }
            let before = try drafts.files(id)
            let presenter = try self.presenter()
            presenter.confirm(title: "Remove draft \(id)?", text: "You can restore the draft from the edit history.", action: "Remove") { [weak self] approved in
                guard let self, self.environment.isDraftAvailable() else {
                    finish(.failure(StudioError.unavailable("Telegram changed accounts")))
                    return
                }
                guard approved else {
                    finish(.failure(StudioError("The user declined. Nothing changed.", kind: "declined")))
                    return
                }
                do {
                    guard try self.drafts.files(id) == before else {
                        throw StudioError.unavailable("The draft changed while consent was open")
                    }
                    let edit = try self.edits.record(id, actor: "assistant", summary: "Removed the draft", before: before, after: [:]) {
                        try self.drafts.remove(id)
                    }
                    if edit == nil { try self.drafts.remove(id) }
                    self.tested[id] = nil
                    self.notify(.draftChanged(id: id, actor: "assistant"))
                    var reply: Reply = ["id": id, "removed": "draft"]
                    if let edit { reply["edit_seq"] = edit.seq }
                    finish(.success(reply))
                } catch { finish(.failure(error)) }
            }
            return
        }
        let presenter = try self.presenter()
        presenter.confirm(title: "Remove \(record.manifest.name)?", text: "Its data, access journal and window positions are deleted. The assistant keeps its history, so it can be brought back.", action: "Remove") { [weak self] approved in
            guard let self else { finish(.failure(StudioError.unavailable("Telegram changed accounts"))); return }
            guard approved else { finish(.failure(StudioError("The user declined. Nothing changed.", kind: "declined"))); return }
            do {
                let registry = try self.confirmedRegistry(for: record)
                try registry.remove(id)
                try self.ledger.reconcile(with: registry)
                presenter.studioDidChange()
                finish(.success(["id": id, "removed": true]))
            } catch { finish(.failure(error)) }
        }
    }

    private func confirmedRegistry(for record: LoomPluginRecord) throws -> LoomPluginRegistry {
        guard environment.runtime()?.available == true, let registry = environment.registry(),
              registry.record(record.manifest.id) == record else {
            throw StudioError.unavailable("The add-on changed while consent was open")
        }
        return registry
    }

    private func reconcileHistory() throws {
        guard let registry = environment.registry() else {
            throw StudioError.unavailable("The plugin registry is unavailable")
        }
        try ledger.reconcile(with: registry)
    }

    private func refreshDraft(_ id: String, files: [String: Data], replacing expected: [String: Data]) {
        do {
            let before = drafts.exists(id) ? try drafts.files(id) : [:]
            guard before == expected else { return }
            try edits.record(id, actor: "assistant", summary: "Updated the draft from the installed version", before: before, after: files) {
                try drafts.replace(id, files: files)
            }
            tested[id] = LoomPluginPackage.hash(files)
        } catch {
            tested[id] = nil
        }
    }

    private func requestPermission(_ params: [String: Any], _ finish: @escaping (Result<Reply, Error>) -> Void) throws {
        let id = try pluginID(params)
        let permission = try params.required("permission")
        let (_, record) = try assistantRecord(id)
        guard let record else { throw StudioError("\(id) isn't installed", kind: "missing") }
        guard record.manifest.requestedGrants.contains(permission) else {
            throw StudioError("\(id) doesn't declare \(permission); add it to plugin.json with a reason and apply a new version (the install sheet asks the user)", kind: "denied")
        }
        if record.grants.contains(permission) { finish(.success(["id": id, "permission": permission, "granted": true, "asked": false])); return }
        let presenter = try self.presenter()
        presenter.requestGrant(plugin: id, grant: permission) { granted in
            presenter.studioDidChange()
            finish(.success(["id": id, "permission": permission, "granted": granted, "asked": true]))
        }
    }
}
