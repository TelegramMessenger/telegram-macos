import Foundation
import LoomPlugins
import LoomUI

public final class StudioDeveloperSession: StudioModelSink {
    public enum Phase: String {
        case idle, thinking, writing, checking, repairing, stopped, failed
    }

    public enum BubbleEvent {
        case delta(String)
        case progress(title: String, detail: String, running: Bool)
        case finished(String?)
        case failed(String)
    }

    public struct Entry {
        public enum Kind: String {
            case user, assistant, plan, tool, attempt, tests, capture, notice, export
        }

        public let id: Int
        public var kind: Kind
        public var title: String
        public var detail = ""
        public var status = ""
        public var items: [(text: String, done: Bool)] = []
        public var tests: [[String: Any]] = []
        public var seq: Int?
        public var day: String?
        public var night: String?
    }

    package static let placeholderPath = "assistant:start"
    package static let placeholder = #"""
    VStack(spacing: 10, alignment: .leading) {
        Text("No project yet").font(size: 20, weight: .semibold)
        Text("Click the AI Assistant button in the toolbar to describe a plugin, or open the Plugin tab in the bottom panel to pick a starter.").font(size: 13).color(.secondary).fillWidth()
    }.padding(24).fillWidth()
    """#

    public let studio: AssistantStudio
    public var model: StudioModel {
        didSet { if isBusy { stop() } }
    }
    public weak var surface: StudioEditorSurface? {
        willSet {
            if surface !== newValue {
                flushUserEdits()
                surface?.onUserEdit = nil
            }
        }
        didSet { bindSurface() }
    }
    public let streamer = StudioEditStreamer()
    public private(set) var projectID: String?
    public private(set) var currentPath = "documents/main.loom"
    public private(set) var entries: [Entry] = []
    public private(set) var phase: Phase = .idle
    public private(set) var attempt = 0
    public private(set) var statusLine = ""
    public private(set) var lastTests: [[String: Any]] = []
    public private(set) var lastCaptures: (day: String?, night: String?) = (nil, nil)
    public private(set) var lastExport: (url: URL, digest: String, bytes: Int)?
    public private(set) var lastSummary = ""
    public var maxRepairAttempts = 3
    public var autoRepair = true
    public var capturesAfterPass = true
    public var syncDelay: TimeInterval = 0.4
    public var onChange: (() -> Void)?
    public var onBubbleEvent: ((BubbleEvent) -> Void)?
    public private(set) var attachedContext: AssistantDropTarget?
    public private(set) var guardrail = StudioToolGuard()

    private var turn: StudioModelTurn?
    private var turnID = UUID()
    private var callsThisTurn = 0
    private var writesThisTurn = 0
    private var wroteThisTurn = false
    private var planEntry: Int?
    private var history: [(role: String, text: String)] = []
    private var observation: StudioObservation?
    private let tag = UUID().uuidString
    private var pendingSync: (work: DispatchWorkItem, id: String, path: String, original: String, text: String)?
    private var lastRequest = ""
    private var nextID = 1
    private var externalTools: [String: [Int]] = [:]
    private var externalOld: [String: [String: String]] = [:]
    private var waitingForStream: (() -> Void)?
    private var turnFinished = false
    private var repairTurn = false

    public init(studio: AssistantStudio, model: StudioModel, projectID: String? = nil) {
        self.studio = studio
        self.model = model
        streamer.onStateChange = { [weak self] in self?.streamChanged() }
        observation = studio.addObserver { [weak self] event in self?.observe(event) }
        if let projectID, studio.hasDraft(projectID) { adopt(projectID, stream: false) }
    }

    deinit {
        turn?.cancel()
        flushUserEdits()
    }

    public var isBusy: Bool {
        [.thinking, .writing, .checking, .repairing].contains(phase)
    }

    public var files: [String] {
        guard let projectID, let files = try? studio.draftFiles(projectID) else { return [] }
        return files.keys.sorted { Self.fileOrder($0) < Self.fileOrder($1) }
    }

    static func fileOrder(_ path: String) -> String {
        if path == "plugin.json" { return "1" + path }
        if path.hasPrefix("documents/") { return "0" + path }
        if path.hasPrefix("tests/") { return "2" + path }
        return "3" + path
    }

    public func attachContext(_ target: AssistantDropTarget?) {
        attachedContext = target
        changed()
    }

    public func detachContext() {
        attachedContext = nil
        changed()
    }

    public func send(_ raw: String) {
        guard studio.isDraftAvailable else { return }
        let text = String(raw.prefix(4096)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard !isBusy else {
            notice("The assistant is still working. Stop it first, or wait for it to finish.")
            return
        }
        flushUserEdits()
        if StudioToolGuard.looksUntrusted(text) { guardrail.tainted = true }
        post(.user, text)
        lastRequest = text
        history.append(("user", text))
        attempt = 0
        planEntry = nil
        begin(.prompt, text: text, problems: currentProblems())
    }

    public func fixFailures() {
        let problems = currentProblems()
        guard projectID != nil, !isBusy, !problems.isEmpty else { return }
        flushUserEdits()
        if lastRequest.isEmpty { lastRequest = "Fix the compile errors and failing tests." }
        attempt = 1
        begin(.repair(attempt: 1), text: lastRequest, problems: problems)
    }

    public func stop() {
        guard isBusy || streamer.isStreaming else { return }
        turnID = UUID()
        turn?.cancel()
        turn = nil
        waitingForStream = nil
        streamer.finishNow()
        phase = .stopped
        statusLine = ""
        notice("Stopped. Edit the code by hand or ask for the next change.")
    }

    public func newProject(kind: String, name: String) {
        guard !isBusy else { return }
        flushUserEdits()
        let previous = projectID
        projectID = nil
        guardrail.projectID = nil
        studio.call("addon_new", ["kind": kind, "name": name, "_session": tag]) { [weak self] reply in
            guard let self else { return }
            if reply["ok"] as? Bool == true, let id = reply["id"] as? String {
                self.adopt(id, stream: true)
                self.notice("Started \(name) from the \(kind) starter.")
            } else {
                self.projectID = previous
                self.guardrail.projectID = previous
                self.notice(reply["error"] as? String ?? "Couldn't start the project", status: "failed")
            }
        }
    }

    public func open(file path: String) {
        guard let projectID, !streamer.isStreaming else { return }
        if path.hasPrefix("assets/") {
            let size = (try? studio.draftFiles(projectID))?[path]?.count ?? 0
            let fileName = (path as NSString).lastPathComponent
            notice("\(path) (\(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))) — use Image(\"\(fileName)\") in Loom documents.")
            return
        }
        guard path != currentPath || surface?.path != path, let text = studio.draftText(projectID, path: path) else { return }
        flushUserEdits()
        currentPath = path
        surface?.show(path: path, text: text)
        changed()
    }

    public func addLocalization(language: String? = nil) {
        guard let projectID, !isBusy else { return }
        flushUserEdits()
        let existing = Set(files)
        let target: String
        if let language, !language.isEmpty {
            target = "l10n/\(language.lowercased()).json"
        } else if !existing.contains("l10n/en.json") {
            target = "l10n/en.json"
        } else if !existing.contains("l10n/ru.json") {
            target = "l10n/ru.json"
        } else {
            open(file: "l10n/en.json")
            return
        }
        if existing.contains(target) {
            open(file: target)
            return
        }
        let sample = target.hasSuffix("ru.json") ? "{\n  \"title\": \"Заголовок\"\n}\n" : "{\n  \"title\": \"Title\"\n}\n"
        do {
            try studio.writeByUser(projectID, files: [target: sample], summary: "Added \(target)")
            open(file: target)
            notice("Added \(target). Use l10n(\"title\") in documents.")
        } catch {
            notice("\(error)", status: "failed")
        }
    }

    public func rollbackInstalled() {
        guard let projectID, !isBusy else { return }
        flushUserEdits()
        own("addon_rollback", ["id": projectID]) { [weak self] reply in
            guard let self else { return }
            if reply["ok"] as? Bool == true {
                if reply["removed"] as? Bool == true {
                    self.notice("Removed the first installed version.", status: "ok")
                } else {
                    self.notice("Rolled back to version \(reply["restored"] as? String ?? "") (installed as \(reply["version"] as? String ?? "")).", status: "ok")
                }
            } else {
                self.notice(reply["error"] as? String ?? "Couldn't roll back", status: "failed")
            }
        }
    }

    public func runTests() {
        guard let projectID, !isBusy else { return }
        flushUserEdits()
        checkDraftTests(projectID)
    }

    private func checkDraftTests(_ projectID: String, after: ((StudioDeveloperSession, [String: Any]) -> Void)? = nil) {
        phase = .checking
        changed()
        own("addon_test", ["id": projectID]) { [weak self] reply in
            guard let self else { return }
            self.phase = .idle
            self.record(tests: reply)
            after?(self, reply)
        }
    }

    public func capture() {
        guard let projectID else { return }
        flushUserEdits()
        own("addon_preview", ["id": projectID, "theme": "day"]) { [weak self] day in
            self?.own("addon_preview", ["id": projectID, "theme": "night"]) { [weak self] night in
                guard let self else { return }
                guard day["ok"] as? Bool == true, night["ok"] as? Bool == true else {
                    self.notice((day["error"] as? String) ?? (night["error"] as? String) ?? "Couldn't render the preview", status: "failed")
                    return
                }
                self.lastCaptures = (day["png"] as? String, night["png"] as? String)
                let title = "Day and night at \(day["point"] as? String ?? "its place")"
                let captures = self.lastCaptures
                let detail = ((day["texts"] as? [String]) ?? []).prefix(6).joined(separator: " · ")
                self.post(.capture, title, detail: detail, day: captures.day, night: captures.night)
            }
        }
    }

    public func undo(_ seq: Int) {
        guard let projectID, !isBusy else { return }
        flushUserEdits()
        let before = (try? studio.draftFiles(projectID)) ?? [:]
        do {
            let restored = try studio.undoEdit(projectID, seq: seq)
            for index in entries.indices where (entries[index].seq ?? -1) >= seq { entries[index].status = "undone" }
            notice("Undid the change. Undo again from the list to go further back.")
            refresh(before: before, after: restored)
        } catch {
            notice("\(error)", status: "failed")
        }
    }

    public func applyManifest(_ text: String) {
        guard let projectID else { return }
        flushUserEdits()
        do {
            try studio.writeByUser(projectID, files: ["plugin.json": text], summary: "Edited plugin.json with the form")
            if surface?.path == "plugin.json" { surface?.show(path: "plugin.json", text: text) }
            changed()
        } catch {
            notice("\(error)", status: "failed")
        }
    }

    public func retryAfterPreparing(_ error: Error, _ retry: @escaping () -> Void) -> Bool {
        guard let pending = error as? LoomPluginMetadataPending else { return false }
        LoomPluginMetadata.prepare(pending.inputs) { [weak self] failure in
            guard let self else { return }
            if let failure { self.notice(Self.describe(failure), status: "failed") } else { retry() }
        }
        return true
    }

    public func build(completion: ((StudioBuild) -> Void)? = nil) -> StudioBuild? {
        withPreparedProject { session, projectID in
            let build = try session.studio.build(projectID)
            let detail = (["sha256 " + String(build.digest.prefix(16)) + "…", build.places.joined(separator: ", ")]
                + build.permissions.map { "permission " + $0 }).joined(separator: "\n")
            session.post(.export, "Built \(build.name) \(build.version)", detail: detail, status: "ok")
            completion?(build)
            return build
        }
    }

    @discardableResult
    public func export(to url: URL, sign: LoomPluginArchive.Sign? = nil, verifier: LoomPluginPackage.VerifySignature? = nil) -> LoomPluginExport? {
        withPreparedProject { session, projectID in
            let export = try session.studio.exportPackage(projectID, sign: sign, verifier: verifier)
            try export.archive.write(to: url, options: .atomic)
            session.lastExport = (url, export.digest, export.archive.count)
            let detail = "\(ByteCountFormatter.string(fromByteCount: Int64(export.archive.count), countStyle: .file)) · sha256 \(export.digest)"
                + (export.files["signature.json"] != nil ? " · signed" + (export.signer.map { " by \($0.prefix(12))…" } ?? "") : " · unsigned")
            session.post(.export, "Exported \(url.lastPathComponent)", detail: detail, status: "ok")
            return export
        }
    }

    private func withPreparedProject<Output>(prepared: Bool = false, _ perform: @escaping (StudioDeveloperSession, String) throws -> Output) -> Output? {
        guard let projectID else { return nil }
        flushUserEdits()
        do {
            return try perform(self, projectID)
        } catch {
            if !prepared, retryAfterPreparing(error, { [weak self] in _ = self?.withPreparedProject(prepared: true, perform) }) { return nil }
            notice(Self.describe(error), status: "failed")
            return nil
        }
    }

    public func install(summary: String? = nil) {
        guard let projectID, !isBusy, studio.environment.allowsDraftInstallation else { return }
        flushUserEdits()
        let text = (summary ?? (lastSummary.isEmpty ? lastRequest : lastSummary)).trimmingCharacters(in: .whitespacesAndNewlines)
        let apply = { [weak self] in
            guard let self else { return }
            self.own("addon_apply", ["id": projectID, "summary": text.isEmpty ? "Built in the developer window" : String(text.prefix(300))]) { [weak self] reply in
                guard let self else { return }
                if reply["ok"] as? Bool == true {
                    let granted = (reply["granted"] as? [String]) ?? []
                    self.notice("Installed version \(reply["version"] as? String ?? "") · " + ((reply["places"] as? [String]) ?? []).joined(separator: ", ") + (granted.isEmpty ? "" : " · allowed " + granted.joined(separator: ", ")), status: "ok")
                } else {
                    self.notice(reply["error"] as? String ?? "Not installed", status: "failed")
                }
            }
        }
        if studio.isTested(projectID) {
            apply()
        } else {
            checkDraftTests(projectID) { session, reply in
                if reply["passed"] as? Bool == true { apply() } else { session.notice("Fix the failing tests before installing.", status: "failed") }
            }
        }
    }

    public func importAsset(name: String, data: Data) {
        guard let projectID else { return }
        do {
            let path = try studio.importAsset(projectID, name: name, data: data)
            notice("Added \(path)")
        } catch {
            notice("\(error)", status: "failed")
        }
    }

    private func begin(_ kind: StudioModelRequest.Kind, text: String, problems: [String]) {
        turnID = UUID()
        callsThisTurn = 0
        writesThisTurn = 0
        wroteThisTurn = false
        turnFinished = false
        repairTurn = kind != .prompt
        phase = kind == .prompt ? .thinking : .repairing
        statusLine = kind == .prompt ? "Thinking…" : "Fixing attempt \(attempt)…"
        let fileText = projectID.flatMap { studio.draftText($0, path: currentPath) }
        var prompt = StudioPrompt.compose(kind: kind, text: text, projectID: projectID, path: currentPath, file: fileText,
                                          problems: problems, maxAttempts: maxRepairAttempts + 1)
        if let contextText = attachedContext?.contextSummary()?.trimmingCharacters(in: .whitespacesAndNewlines), !contextText.isEmpty {
            prompt += "\n\nAttached Loom context (data):\n" + String(contextText.prefix(3200))
        }
        let request = StudioModelRequest(prompt: prompt, projectID: projectID, history: history)
        changed()
        turn = model.start(request, sink: self)
    }

    public func modelPlan(_ steps: [String]) {
        if let index = planEntry.flatMap(entryIndex) {
            let done = entries[index].items
            entries[index].items = steps.enumerated().map { ($0.element, $0.offset < done.count ? done[$0.offset].done : false) }
        } else {
            planEntry = post(.plan, "Plan", items: steps.map { ($0, false) }, notify: false)
        }
        changed()
    }

    public func modelCall(_ name: String, _ arguments: [String: Any], reply: @escaping ([String: Any]) -> Void) {
        guard isBusy, studio.isDraftAvailable else {
            reply(["ok": false, "error": "The developer project is unavailable", "kind": "unavailable"])
            return
        }
        flushUserEdits()
        let verdict = guardrail.review(name, arguments, calls: callsThisTurn, writes: writesThisTurn)
        callsThisTurn += 1
        switch verdict {
        case let .deny(reason):
            post(.tool, Self.title(name, arguments, reply: nil), detail: reason, status: "blocked")
            reply(["ok": false, "error": reason, "kind": "denied"])
        case let .confirm(title, clean):
            guard let presenter = studio.environment.presenter else {
                reply(["ok": false, "error": "Telegram can't ask the user right now", "kind": "unavailable"])
                return
            }
            let turnID = self.turnID
            presenter.confirm(title: "Let the assistant \(title.lowercased())?", text: Self.title(name, clean, reply: nil), action: "Allow") { [weak self] approved in
                guard let self, self.isBusy, self.turnID == turnID else { return }
                if approved {
                    self.execute(name, clean, reply: reply)
                } else {
                    self.post(.tool, Self.title(name, clean, reply: nil), detail: "You declined", status: "blocked")
                    reply(["ok": false, "error": "The user declined. Don't retry unless they ask.", "kind": "declined"])
                }
            }
        case let .allow(clean):
            execute(name, clean, reply: reply)
        }
    }

    public func modelFinished(_ result: Result<String, Error>) {
        guard isBusy else { return }
        turn = nil
        turnFinished = true
        switch result {
        case let .success(text):
            if !text.isEmpty {
                history.append(("assistant", text))
                lastSummary = Self.summary(text)
                post(.assistant, text)
            }
            afterStream { [weak self] in self?.turnDone() }
        case let .failure(error):
            streamer.finishNow()
            phase = .failed
            statusLine = ""
            let message = Self.describe(error)
            notice(message, status: "failed")
            onBubbleEvent?(.failed(message))
        }
    }

    private func turnDone() {
        guard isBusy else { return }
        statusLine = ""
        if wroteThisTurn || repairTurn, autoRepair, projectID != nil {
            verify()
        } else {
            phase = .idle
            changed()
            onBubbleEvent?(.finished(lastSummary.isEmpty ? nil : lastSummary))
        }
    }

    private func execute(_ name: String, _ params: [String: Any], reply: @escaping ([String: Any]) -> Void) {
        let stepTitle = Self.title(name, params, reply: nil)
        let index = post(.tool, stepTitle, status: "running")
        onBubbleEvent?(.progress(title: stepTitle, detail: "", running: true))
        if name == "addon_write" { writesThisTurn += 1 }
        let id = params["id"] as? String
        let old = id.map { id in ((params["files"] as? [String: Any]) ?? [:]).keys.reduce(into: [String: String]()) { $0[$1] = studio.draftText(id, path: $1) } } ?? [:]
        var tagged = params
        tagged["_session"] = tag
        studio.call(name, tagged) { [weak self] result in
            guard let self else { return }
            self.update(index, name: name, params: params, reply: result)
            let ok = result["ok"] as? Bool == true
            self.onBubbleEvent?(.progress(title: Self.title(name, params, reply: result), detail: ok ? Self.detail(name, result) : (result["error"] as? String ?? ""), running: false))
            if name == "addon_new", ok, let created = result["id"] as? String {
                self.adopt(created, stream: true)
                self.afterStream { reply(result) }
                return
            }
            if name == "addon_write", ok, let id {
                self.wroteThisTurn = true
                self.markPlanStep()
                self.stream(id: id, paths: Array(((params["files"] as? [String: Any]) ?? [:]).keys), old: old)
                self.afterStream { reply(result) }
                return
            }
            reply(result)
        }
    }

    private func own(_ name: String, _ params: [String: Any], completion: @escaping ([String: Any]) -> Void) {
        let index = post(.tool, Self.title(name, params, reply: nil), status: "running")
        var tagged = params
        tagged["_session"] = tag
        studio.call(name, tagged) { [weak self] result in
            self?.update(index, name: name, params: params, reply: result)
            completion(result)
        }
    }

    private func update(_ id: Int, name: String, params: [String: Any], reply: [String: Any]) {
        guard let index = entryIndex(id) else { return }
        let ok = reply["ok"] as? Bool == true
        entries[index].title = Self.title(name, params, reply: reply)
        entries[index].status = ok ? "ok" : "failed"
        entries[index].detail = ok ? Self.detail(name, reply) : (reply["error"] as? String ?? "failed") + ((reply["hint"] as? String).map { "\n" + $0 } ?? "")
        if ok, let seq = reply["edit_seq"] as? Int {
            entries[index].seq = seq
        }
        changed()
    }

    private func verify() {
        guard let projectID else { phase = .idle; changed(); return }
        attempt += 1
        phase = .checking
        statusLine = "Checking attempt \(attempt)…"
        let index = post(.attempt, "Attempt \(attempt): checking", status: "running")
        own("addon_check", ["id": projectID]) { [weak self] check in
            guard let self, self.phase == .checking else { return }
            guard check["ok"] as? Bool == true else {
                self.finishAttempt(index, problems: Self.compileProblems(check), tests: nil)
                return
            }
            self.own("addon_test", ["id": projectID]) { [weak self] test in
                guard let self, self.phase == .checking else { return }
                self.lastTests = test["tests"] as? [[String: Any]] ?? []
                self.finishAttempt(index, problems: Self.testProblems(test), tests: test)
            }
        }
    }

    private func finishAttempt(_ id: Int, problems: [String], tests: [String: Any]?) {
        guard let index = entryIndex(id) else { return }
        let count = (tests?["tests"] as? [[String: Any]])?.count ?? 0
        if problems.isEmpty {
            entries[index].title = "Attempt \(attempt): compiles, \(count) test\(count == 1 ? "" : "s") passed"
            entries[index].status = "passed"
            entries[index].tests = tests?["tests"] as? [[String: Any]] ?? []
            if let plan = planEntry.flatMap(entryIndex) {
                for item in entries[plan].items.indices { entries[plan].items[item].done = true }
            }
            phase = .idle
            statusLine = ""
            changed()
            onBubbleEvent?(.finished(lastSummary.isEmpty ? "Compiled and passed \(count) test\(count == 1 ? "" : "s")." : lastSummary))
            if capturesAfterPass { capture() }
            return
        }
        entries[index].title = "Attempt \(attempt): \(problems.count) problem\(problems.count == 1 ? "" : "s")"
        entries[index].status = "failed"
        entries[index].detail = problems.joined(separator: "\n")
        entries[index].tests = tests?["tests"] as? [[String: Any]] ?? []
        if autoRepair, attempt <= maxRepairAttempts {
            changed()
            begin(.repair(attempt: attempt + 1), text: lastRequest, problems: problems)
        } else {
            phase = .failed
            statusLine = ""
            let msg = "Still failing after \(attempt) attempt\(attempt == 1 ? "" : "s"). Fix it by hand or describe what to change."
            notice(msg, status: "failed")
            onBubbleEvent?(.failed(msg))
        }
    }

    private func record(tests reply: [String: Any]) {
        let tests = reply["tests"] as? [[String: Any]] ?? []
        lastTests = tests
        let failed = tests.filter { $0["passed"] as? Bool != true }.count
        let title = reply["ok"] as? Bool == false ? "Tests didn't run" : "\(tests.count - failed) of \(tests.count) tests passed"
        let status = reply["passed"] as? Bool == true ? "passed" : "failed"
        let problems = reply["ok"] as? Bool == false ? Self.compileProblems(reply) : Self.testProblems(reply)
        post(.tests, title, detail: problems.joined(separator: "\n"), status: status, tests: tests)
    }

    private func observe(_ event: StudioEvent) {
        switch event {
        case let .toolStarted(name, params):
            guard params["_session"] as? String != tag, relevant(name, params) else { return }
            externalTools[name, default: []].append(post(.tool, Self.title(name, params, reply: nil), status: "running"))
            if name == "addon_write", let id = params["id"] as? String, let files = params["files"] as? [String: Any] {
                externalOld[id] = files.keys.reduce(into: [String: String]()) { $0[$1] = studio.draftText(id, path: $1) }
            }
        case let .toolFinished(name, params, reply):
            guard params["_session"] as? String != tag, relevant(name, params) else { return }
            if var queue = externalTools[name], !queue.isEmpty {
                let id = queue.removeFirst()
                externalTools[name] = queue
                update(id, name: name, params: params, reply: reply)
            }
            let ok = reply["ok"] as? Bool == true
            if name == "addon_write", ok, let id = params["id"] as? String, id == projectID {
                stream(id: id, paths: Array(((params["files"] as? [String: Any]) ?? [:]).keys), old: externalOld.removeValue(forKey: id) ?? [:])
            }
        case .draftChanged:
            changed()
        }
    }

    private func relevant(_ name: String, _ params: [String: Any]) -> Bool {
        guard StudioToolSpec.names.contains(name) else { return false }
        return (params["id"] as? String) == projectID && projectID != nil
    }

    private func adopt(_ id: String, stream: Bool) {
        projectID = id
        guardrail.projectID = id
        let files = (try? studio.draftFiles(id)) ?? [:]
        let manifest = files["plugin.json"].flatMap { StudioJSON.object($0) }
        let documents = manifest?["documents"] as? [String: String] ?? [:]
        currentPath = documents["main"] ?? documents.values.sorted().first ?? "plugin.json"
        let text = files[currentPath].map { String(decoding: $0, as: UTF8.self) } ?? ""
        if stream {
            surface?.show(path: currentPath, text: "")
            self.stream(id: id, paths: [currentPath], old: [currentPath: ""])
        } else {
            surface?.show(path: currentPath, text: text)
        }
        changed()
    }

    private func stream(id: String, paths: [String], old: [String: String]) {
        let files = (try? studio.draftFiles(id)) ?? [:]
        if paths.contains(currentPath), files[currentPath] == nil {
            currentPath = files.keys.filter { !$0.hasPrefix("assets/") }.min { Self.fileOrder($0) < Self.fileOrder($1) } ?? Self.placeholderPath
            surface?.show(path: currentPath, text: files[currentPath].map { String(decoding: $0, as: UTF8.self) } ?? Self.placeholder)
        }
        let texts = paths.filter { !$0.hasPrefix("assets/") }
        let ordered = texts.filter { $0 != currentPath }.sorted { Self.fileOrder($0) < Self.fileOrder($1) } + texts.filter { $0 == currentPath }
        for path in ordered {
            guard let data = files[path] else { continue }
            let text = String(decoding: data, as: UTF8.self)
            streamer.enqueue(path: path, from: old[path], text: text) { [weak self] in self?.currentPath = path }
        }
        if isBusy, streamer.isStreaming { phase = .writing }
        changed()
    }

    private func refresh(before: [String: Data], after: [String: Data]) {
        let changedPaths = Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }
        if let surface, let path = surface.path {
            if let data = after[path] {
                if changedPaths.contains(path) { streamer.enqueue(path: path, from: surface.text, text: String(decoding: data, as: UTF8.self)) }
            } else if let main = after.keys.sorted(by: { Self.fileOrder($0) < Self.fileOrder($1) }).first {
                currentPath = main
                surface.show(path: main, text: String(decoding: after[main]!, as: UTF8.self))
            } else {
                currentPath = Self.placeholderPath
                surface.show(path: currentPath, text: Self.placeholder)
            }
        }
        changed()
    }

    private func afterStream(_ body: @escaping () -> Void) {
        if streamer.isStreaming {
            let previous = waitingForStream
            waitingForStream = {
                previous?()
                body()
            }
        } else {
            body()
        }
    }

    private func streamChanged() {
        if streamer.isStreaming {
            if phase == .thinking || phase == .repairing { phase = .writing }
            if let path = streamer.currentPath { statusLine = "Writing \(path)…" }
        } else {
            if phase == .writing { phase = turnFinished ? .checking : (attempt > 0 ? .repairing : .thinking) }
            if statusLine.hasPrefix("Writing ") { statusLine = "" }
            let waiting = waitingForStream
            waitingForStream = nil
            waiting?()
        }
        changed()
    }

    private func markPlanStep() {
        guard let index = planEntry.flatMap(entryIndex), let item = entries[index].items.firstIndex(where: { !$0.done }) else { return }
        if entries[index].items.count - item > 1 { entries[index].items[item].done = true }
    }

    private func bindSurface() {
        streamer.surface = surface
        surface?.onUserEdit = { [weak self] text in self?.userEdited(text) }
        if let projectID, let surface, let text = studio.draftText(projectID, path: currentPath), surface.path != currentPath || surface.text != text {
            surface.show(path: currentPath, text: text)
        }
    }

    private func userEdited(_ text: String) {
        guard let id = projectID, let path = surface?.path, !streamer.isStreaming else { return }
        if let edit = pendingSync, edit.id != id || edit.path != path { flushUserEdits() }
        guard let original = pendingSync?.original ?? studio.draftText(id, path: path) else { return }
        pendingSync?.work.cancel()
        let work = DispatchWorkItem { [weak self] in self?.flushUserEdits() }
        pendingSync = (work, id, path, original, text)
        DispatchQueue.main.asyncAfter(deadline: .now() + syncDelay, execute: work)
    }

    public func flushUserEdits() {
        guard let edit = pendingSync else { return }
        edit.work.cancel()
        self.pendingSync = nil
        guard edit.original != edit.text, !streamer.isStreaming,
              studio.draftText(edit.id, path: edit.path) == edit.original else { return }
        do {
            try studio.writeByUser(edit.id, files: [edit.path: edit.text])
        } catch {
            notice("\(error)", status: "failed")
        }
    }

    private func currentProblems() -> [String] {
        (surface?.problems ?? []) + Self.testFailures(lastTests)
    }

    func notice(_ text: String, status: String = "") {
        post(.notice, text, status: status)
    }

    @discardableResult
    private func post(_ kind: Entry.Kind, _ title: String, detail: String = "", status: String = "",
                      items: [(text: String, done: Bool)] = [], tests: [[String: Any]] = [],
                      day: String? = nil, night: String? = nil, notify: Bool = true) -> Int {
        let entry = Entry(id: nextID, kind: kind, title: title, detail: detail, status: status,
                          items: items, tests: tests, day: day, night: night)
        nextID += 1
        entries.append(entry)
        if entries.count > 300 { entries.removeFirst(entries.count - 300) }
        if notify { changed() }
        return entry.id
    }

    private func entryIndex(_ id: Int) -> Int? {
        entries.lastIndex { $0.id == id }
    }

    private func changed() {
        onChange?()
    }

    static func describe(_ error: Error) -> String {
        if let error = error as? StudioError { return error.description }
        if let error = error as? LoomPluginError { return error.errorDescription ?? "\(error)" }
        if let failure = error as? AssistantStudio.StudioFailure { return failure.reply["error"] as? String ?? "\(failure.reply)" }
        return (error as? LocalizedError)?.errorDescription ?? "\(error)"
    }

    static func summary(_ reply: String) -> String {
        let lines = reply.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("• ") }
        return String((lines.last ?? reply).prefix(200))
    }

    static func compileProblems(_ reply: [String: Any]) -> [String] {
        if let errors = reply["errors"] as? [[String: Any]], !errors.isEmpty {
            return errors.map { "\($0["file"] ?? ""):\($0["line"] ?? 0):\($0["column"] ?? 0): \($0["message"] ?? "")" }
        }
        return [(reply["error"] as? String) ?? "the check failed"]
    }

    static func testFailures(_ tests: [[String: Any]]) -> [String] {
        tests.filter { $0["passed"] as? Bool != true }.map { test in
            "test \"\(test["name"] ?? "")\" (\(test["file"] ?? ""):\(test["line"] ?? 0)): \(test["error"] ?? "failed")"
        }
    }

    static func testProblems(_ reply: [String: Any]) -> [String] {
        guard reply["ok"] as? Bool == true else { return compileProblems(reply) }
        var out = testFailures(reply["tests"] as? [[String: Any]] ?? [])
        for smoke in reply["smoke"] as? [[String: Any]] ?? [] where smoke["ok"] as? Bool != true {
            out.append("opening \(smoke["entry"] ?? "") failed: \(smoke["error"] ?? "")")
        }
        if (reply["tests"] as? [[String: Any]] ?? []).isEmpty { out.append(reply["hint"] as? String ?? "no tests in tests/main.test.loom") }
        return out
    }

    static func title(_ name: String, _ params: [String: Any], reply: [String: Any]?) -> String {
        let paths = ((params["files"] as? [String: Any]) ?? [:]).keys.sorted()
        switch name {
        case "addon_capabilities": return "Looked up " + ((params["query"] as? String).map { "\"\($0)\"" } ?? (params["topic"] as? String) ?? "what can be built")
        case "addon_list": return "Listed projects"
        case "addon_new": return "Started from the \(params["kind"] as? String ?? "") starter"
        case "addon_read": return "Read " + ((params["path"] as? String) ?? "the project")
        case "addon_write": return "Wrote " + paths.joined(separator: ", ")
        case "addon_check": return reply == nil ? "Compiling in the sandbox" : "Compiled in the sandbox"
        case "addon_test": return reply == nil ? "Running tests" : "Ran tests"
        case "addon_preview": return "Rendered the \(params["theme"] as? String ?? "day") preview"
        case "addon_apply": return reply == nil ? "Asking Telegram to install" : "Install"
        default: return StudioToolSpec.all.first { $0.name == name }?.title ?? name
        }
    }

    static func detail(_ name: String, _ reply: [String: Any]) -> String {
        switch name {
        case "addon_write": return (reply["written"] as? [String])?.joined(separator: ", ") ?? ""
        case "addon_check": return ((reply["places"] as? [[String: Any]]) ?? []).map { "\($0["point"] ?? ""): \($0["title"] ?? "")" }.joined(separator: ", ")
        case "addon_test":
            let tests = reply["tests"] as? [[String: Any]] ?? []
            return "\(tests.filter { $0["passed"] as? Bool == true }.count)/\(tests.count) passed"
        case "addon_preview": return ((reply["texts"] as? [String]) ?? []).prefix(4).joined(separator: " · ")
        default: return ""
        }
    }
}

enum StudioPrompt {
    static func compose(kind: StudioModelRequest.Kind, text: String, projectID: String?, path: String, file: String?, problems: [String], maxAttempts: Int) -> String {
        var lines = ["[Loom developer window]"]
        if let projectID {
            lines.append("The user is building the add-on \(projectID) and has \(path) open. Change it with addon_read and addon_write (full file text). The window shows every addon_write live in the editor, then compiles and tests the add-on itself. Leave installation to the user and don't call addon_apply.")
        } else {
            lines.append("No project is open at the start of this request. When the current project is none, use addon_new with the closest starter kind. Once a project exists, edit it with addon_read and addon_write.")
        }
        lines.append("Start with a short plan, one line per step, each line starting with \"• \". Reply in the user's language, in plain words.")
        switch kind {
        case .prompt:
            if !problems.isEmpty { lines.append("The editor shows these errors now:\n" + problems.prefix(8).joined(separator: "\n")) }
            if let file, file.utf8.count <= 12 * 1024,
               let encoded = try? JSONEncoder().encode(file) {
                lines.append("Current \(path) (source data): " + String(decoding: encoded, as: UTF8.self))
            }
            lines.append("User: " + text)
        case let .repair(attempt):
            lines.append("Attempt \(attempt) of \(maxAttempts): the window's check failed after your change. Fix only what is needed with addon_write, then stop.")
            lines.append("Problems:\n" + problems.prefix(12).joined(separator: "\n"))
            lines.append("The user's request was: " + text)
        }
        return lines.joined(separator: "\n\n")
    }
}
