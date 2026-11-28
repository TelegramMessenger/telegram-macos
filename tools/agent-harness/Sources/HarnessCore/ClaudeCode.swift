import Foundation

public struct ClaudeCodeSettings: Codable, Equatable {
    public var enabled = true
    public var askEachTask = true
    public var allowShell = true
    public var model = ""
    public var folders: [String] = []

    public init() {}
}

public struct ClaudeCodeStatus: Equatable {
    public var binary: String?
    public var version: String?
    public var loggedIn = false
    public var plan: String?
    public var usesSubscription = false

    public var ready: Bool {
        return binary != nil && loggedIn
    }
}

public final class ClaudeCodeRunner {
    public static let waitSeconds: TimeInterval = 270
    static let maximumSteps = 40
    static let removedEnvironment = ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL", "CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SSE_PORT"]

    public final class Job {
        public let id: Int
        public let folder: String
        public let task: String
        public let started = Date()
        public fileprivate(set) var finished: Date?
        public fileprivate(set) var steps: [String] = []
        public fileprivate(set) var stepCount = 0
        public fileprivate(set) var summary: String?
        public fileprivate(set) var error: String?
        public fileprivate(set) var session: String?
        public fileprivate(set) var turns: Int?
        fileprivate var process: Process?
        fileprivate var buffer = Data()
        fileprivate var errorTail = Data()

        init(id: Int, folder: String, task: String) {
            self.id = id
            self.folder = folder
            self.task = task
        }
    }

    private let url: URL?
    private let journal: Journal
    private let condition = NSCondition()
    private var jobs: [Int: Job] = [:]
    private var nextId = 1
    private var stored = ClaudeCodeSettings()
    public var confirm: (MacConfirmation) -> Bool = { _ in false }
    var binaryPath: () -> String? = ClaudeCodeRunner.binary
    var maxJobTime: TimeInterval = 3 * 3600
    public var projectFolder: () -> String? = {
        XcodeAutopilot.openWorkspacePath().map { ($0 as NSString).deletingLastPathComponent }
    }
    public var onChange: (() -> Void)?

    public init(url: URL?, journal: Journal) {
        self.url = url
        self.journal = journal
        if let url, let data = try? Data(contentsOf: url), let decoded = try? JSONDecoder().decode(ClaudeCodeSettings.self, from: data) {
            stored = decoded
        }
    }

    public var settings: ClaudeCodeSettings {
        condition.lock()
        defer { condition.unlock() }
        return stored
    }

    public func save(_ settings: ClaudeCodeSettings) {
        condition.lock()
        stored = settings
        stored.folders = Array(NSOrderedSet(array: settings.folders.map(ClaudeCodeRunner.normalized))) as? [String] ?? settings.folders
        let value = stored
        condition.unlock()
        if let url, let data = try? JSONEncoder().encode(value) {
            try? data.write(to: url, options: .atomic)
        }
        onChange?()
    }

    static func normalized(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded).standardizedFileURL.path
    }

    public static var candidates: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
    }

    public static func binary() -> String? {
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func environment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        for name in removedEnvironment {
            environment[name] = nil
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extra = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"] + MacRuntimes.shared.binDirectories
        environment["PATH"] = (extra + [environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"]).joined(separator: ":")
        return environment
    }

    private static func run(_ binary: String, _ arguments: [String], timeout: TimeInterval = 20) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        process.environment = environment()
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else {
            return nil
        }
        let deadline = DispatchTime.now() + timeout
        DispatchQueue.global().asyncAfter(deadline: deadline) {
            if process.isRunning {
                process.terminate()
            }
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    public static func status() -> ClaudeCodeStatus {
        var status = ClaudeCodeStatus()
        guard let binary = binary() else {
            return status
        }
        status.binary = binary
        status.version = run(binary, ["--version"])?.split(separator: " ").first.map(String.init)
        if let text = run(binary, ["auth", "status", "--json"]), let data = text.data(using: .utf8), let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            status.loggedIn = json["loggedIn"] as? Bool ?? false
            status.plan = json["subscriptionType"] as? String
            status.usesSubscription = (json["authMethod"] as? String) == "claude.ai"
        }
        return status
    }

    public func job(_ id: Int) -> Job? {
        condition.lock()
        defer { condition.unlock() }
        return jobs[id]
    }

    public var running: [Job] {
        condition.lock()
        defer { condition.unlock() }
        return jobs.values.filter { $0.finished == nil }.sorted { $0.id < $1.id }
    }

    func resolveFolder(_ requested: String) -> Result<String, HarnessFailure> {
        var folder = requested.trimmingCharacters(in: .whitespacesAndNewlines)
        if folder.isEmpty {
            guard let open = projectFolder() else {
                return .failure(HarnessFailure("No folder given and no project is open in Xcode. Ask the user which project folder on the Mac to work in, then pass folder."))
            }
            folder = open
        }
        folder = ClaudeCodeRunner.normalized(folder)
        if ["xcodeproj", "xcworkspace"].contains((folder as NSString).pathExtension) {
            folder = (folder as NSString).deletingLastPathComponent
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder, isDirectory: &isDirectory), isDirectory.boolValue else {
            return .failure(HarnessFailure("\(folder) isn't a folder on the Mac"))
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let forbidden = ["/", home, "\(home)/Library", "\(home)/Desktop", "\(home)/Documents", "\(home)/Downloads", "/Applications", "/System", "/Users"]
        guard !forbidden.contains(folder), !folder.hasPrefix("\(home)/Library/"), !folder.hasPrefix("/System/") else {
            return .failure(HarnessFailure("Claude Code works in a project folder, not \(folder); ask the user for the project's folder"))
        }
        return .success(folder)
    }

    static let drainWait: TimeInterval = 5

    public func start(task: String, folder requested: String, session: String?) -> Result<Job, HarnessFailure> {
        let task = task.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !task.isEmpty else {
            return .failure(HarnessFailure("task is empty; describe what Claude Code should do"))
        }
        let settings = self.settings
        guard settings.enabled else {
            return .failure(HarnessFailure("Claude Code is turned off in Dictator → Plugins → Apps. Use opencode in your VM instead, or ask the user to turn it on."))
        }
        guard let binary = binaryPath() else {
            return .failure(HarnessFailure("Claude Code isn't installed on this Mac. The user can install it from https://claude.com/claude-code, then sign in from Dictator → Plugins → Apps."))
        }
        let folder: String
        switch resolveFolder(requested) {
        case let .success(value): folder = value
        case let .failure(error): return .failure(error)
        }
        if let busy = running.first(where: { $0.folder == folder }) {
            return .failure(HarnessFailure("Claude Code is already working in this folder (job \(busy.id)); wait for it with claude_code_status or stop it"))
        }
        let known = settings.folders.contains(folder)
        if settings.askEachTask || !known {
            let text = CoreL10n.tr("claudeCode.in", CoreL10n.argument(folder)) + (task.count > 700 ? String(task.prefix(700)) + "…" : task)
            guard confirm(MacConfirmation(script: "claude-code", title: CoreL10n.tr("claudeCode.run.claude.code.on.this.mac"), text: text)) else {
                journal.log("claude", "task declined by the user")
                return .failure(HarnessFailure("the user declined running Claude Code"))
            }
            if !known {
                var updated = settings
                updated.folders.append(folder)
                save(updated)
            }
        }

        var arguments = ["-p", task, "--output-format", "stream-json", "--verbose", "--permission-mode", "acceptEdits"]
        arguments += settings.allowShell ? ["--allowedTools", "Bash"] : ["--disallowedTools", "Bash"]
        if !settings.model.isEmpty {
            arguments += ["--model", settings.model]
        }
        if let session, session.range(of: "^[0-9a-fA-F-]{8,64}$", options: .regularExpression) != nil {
            arguments += ["--resume", session]
        }
        arguments += ["--append-system-prompt", "You are run by Dictator for the user's Telegram assistant, without a person watching. Stay inside \(folder). When you are done, end with a short plain summary: what you changed (files), and the build or test result if you ran one."]

        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        process.environment = ClaudeCodeRunner.environment()
        process.currentDirectoryURL = URL(fileURLWithPath: folder)
        process.standardInput = FileHandle.nullDevice
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors

        condition.lock()
        if let busy = jobs.values.first(where: { $0.finished == nil && $0.folder == folder }) {
            condition.unlock()
            return .failure(HarnessFailure("Claude Code is already working in this folder (job \(busy.id)); wait for it with claude_code_status or stop it"))
        }
        let job = Job(id: nextId, folder: folder, task: task)
        nextId += 1
        job.process = process
        jobs[job.id] = job
        condition.unlock()

        let drained = DispatchSemaphore(value: 0)
        let errorsDrained = DispatchSemaphore(value: 0)
        output.fileHandleForReading.readabilityHandler = { [weak self, weak job] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                drained.signal()
                return
            }
            guard let self, let job else { return }
            self.received(data, job: job)
        }
        errors.fileHandleForReading.readabilityHandler = { [weak self, weak job] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                errorsDrained.signal()
                return
            }
            guard let self, let job else { return }
            self.condition.lock()
            job.errorTail.append(data)
            if job.errorTail.count > 4000 {
                job.errorTail = job.errorTail.suffix(4000)
            }
            self.condition.unlock()
        }
        process.terminationHandler = { [weak self, weak job] process in
            let deadline = DispatchTime.now() + ClaudeCodeRunner.drainWait
            if drained.wait(timeout: deadline) == .timedOut || errorsDrained.wait(timeout: deadline) == .timedOut {
                output.fileHandleForReading.readabilityHandler = nil
                errors.fileHandleForReading.readabilityHandler = nil
            }
            guard let self, let job else { return }
            self.finish(job, status: process.terminationStatus, reason: process.terminationReason)
        }
        do {
            try process.run()
        } catch {
            condition.lock()
            job.finished = Date()
            job.error = "Claude Code didn't start: \(error.localizedDescription)"
            condition.broadcast()
            condition.unlock()
            return .failure(HarnessFailure(job.error!))
        }
        journal.log("claude", "job \(job.id) started in \(folder)\(session != nil ? " (resuming)" : "")")
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + maxJobTime) { [weak self, weak job] in
            guard let self, let job else { return }
            self.condition.lock()
            let process = job.finished == nil ? job.process : nil
            if process != nil {
                job.error = "stopped: Claude Code worked for \(Int(self.maxJobTime / 3600)) hours without finishing" //TODOLANG
            }
            self.condition.unlock()
            if let process {
                self.journal.log("claude", "job \(job.id) hit the time limit; stopping it")
                ChildProcesses.finish([process], grace: 5)
            }
        }
        onChange?()
        return .success(job)
    }

    private func received(_ data: Data, job: Job) {
        guard !data.isEmpty else { return }
        condition.lock()
        job.buffer.append(data)
        var lines: [Data] = []
        while let newline = job.buffer.firstIndex(of: 10) {
            lines.append(job.buffer[job.buffer.startIndex ..< newline])
            job.buffer = Data(job.buffer[(newline + 1)...])
        }
        condition.unlock()
        for line in lines {
            guard let event = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
            handle(event, job: job)
        }
    }

    static func describe(tool name: String, input: [String: Any]) -> String {
        func short(_ value: Any?) -> String {
            let text = (value as? String ?? "").replacingOccurrences(of: "\n", with: " ")
            return text.count > 90 ? String(text.prefix(90)) + "…" : text
        }
        func file(_ value: Any?) -> String {
            return ((value as? String ?? "") as NSString).lastPathComponent
        }
        switch name {
        case "Edit", "MultiEdit": return "Edited \(file(input["file_path"]))"
        case "Write": return "Wrote \(file(input["file_path"]))"
        case "Read": return "Read \(file(input["file_path"]))"
        case "Bash": return "Ran \(short(input["command"]))"
        case "Grep": return "Searched for \(short(input["pattern"]))"
        case "Glob": return "Listed \(short(input["pattern"]))"
        case "TodoWrite": return "Updated its plan"
        case "Task", "Agent": return "Started a helper: \(short(input["description"]))"
        case "WebFetch": return "Opened \(short(input["url"]))"
        case "WebSearch": return "Searched the web for \(short(input["query"]))"
        default: return name.hasPrefix("mcp__") ? "Used \(name.split(separator: "_").last.map(String.init) ?? name)" : "Used \(name)"
        }
    }

    static let progressTools: Set<String> = ["claude_code", "claude_code_status"]
    static let progressTitle = "Claude Code" //TODOLANG

    static func snippet(_ content: [[String: Any]]) -> String? {
        let text = content.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator: " ").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else {
            return nil
        }
        return text.count > 90 ? String(text.prefix(89)) + "…" : text
    }

    private func handle(_ event: [String: Any], job: Job) {
        let type = event["type"] as? String
        var step: String?
        var progress: ToolProgressUpdate?
        condition.lock()
        switch type {
        case "system":
            if let session = event["session_id"] as? String {
                job.session = session
            }
        case "assistant":
            let content = (event["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            for part in content where part["type"] as? String == "tool_use" {
                let line = ClaudeCodeRunner.describe(tool: part["name"] as? String ?? "tool", input: part["input"] as? [String: Any] ?? [:])
                job.steps.append(line)
                job.stepCount += 1
                step = line
            }
            if let step {
                progress = ToolProgressUpdate(text: CoreL10n.diagnostic(step), title: ClaudeCodeRunner.progressTitle, done: job.stepCount)
            } else if let snippet = ClaudeCodeRunner.snippet(content) {
                progress = ToolProgressUpdate(text: snippet, title: ClaudeCodeRunner.progressTitle, done: job.stepCount)
            }
            if job.steps.count > ClaudeCodeRunner.maximumSteps {
                job.steps.removeFirst(job.steps.count - ClaudeCodeRunner.maximumSteps)
            }
        case "result":
            job.session = event["session_id"] as? String ?? job.session
            job.turns = event["num_turns"] as? Int
            let text = (event["result"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if event["is_error"] as? Bool == true {
                job.error = text.isEmpty ? (event["subtype"] as? String ?? "Claude Code stopped with an error") : text
            } else {
                job.summary = text
            }
        case "rate_limit_event":
            if let info = event["rate_limit_info"] as? [String: Any], let status = info["status"] as? String, status != "allowed" {
                step = "Claude plan limit: \(status)"
                job.steps.append(step!)
            }
        default:
            break
        }
        condition.broadcast()
        condition.unlock()
        if let step {
            journal.log("claude", "job \(job.id): \(step)")
        }
        if let progress {
            ToolProgress.report(ClaudeCodeRunner.progressTools, progress)
        }
    }

    private func finish(_ job: Job, status: Int32, reason: Process.TerminationReason) {
        condition.lock()
        if job.finished == nil {
            job.finished = Date()
            if job.summary == nil, job.error == nil {
                let detail = String(decoding: job.errorTail, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if reason == .uncaughtSignal {
                    job.error = "stopped"
                } else if detail.localizedCaseInsensitiveContains("login") || detail.localizedCaseInsensitiveContains("not logged in") {
                    job.error = "Claude Code isn't signed in on this Mac. The user can sign in from Dictator → Plugins → Apps → Claude Code."
                } else {
                    job.error = detail.isEmpty ? "Claude Code exited with status \(status)" : String(detail.suffix(600))
                }
            }
        }
        job.process = nil
        let seconds = Int(job.finished!.timeIntervalSince(job.started))
        let failed = job.error
        condition.broadcast()
        condition.unlock()
        journal.log("claude", "job \(job.id) \(failed == nil ? "finished" : "failed: \(failed!.prefix(200))") after \(seconds)s")
        onChange?()
    }

    public func wait(_ id: Int, seconds: TimeInterval = ClaudeCodeRunner.waitSeconds) -> Job? {
        let deadline = Date().addingTimeInterval(seconds)
        condition.lock()
        defer { condition.unlock() }
        while let job = jobs[id], job.finished == nil {
            if !condition.wait(until: deadline) {
                break
            }
        }
        return jobs[id]
    }

    @discardableResult
    public func stop(_ id: Int) -> Bool {
        condition.lock()
        let process = jobs[id]?.process
        condition.unlock()
        guard let process, process.isRunning else {
            return false
        }
        process.terminate()
        journal.log("claude", "job \(id) stopped")
        return true
    }

    public func stopAll() {
        running.forEach { stop($0.id) }
    }

    var processes: [Process] {
        condition.lock()
        defer { condition.unlock() }
        return jobs.values.filter { $0.finished == nil }.compactMap(\.process)
    }

    public func result(_ job: Job) -> [String: Any] {
        condition.lock()
        defer { condition.unlock() }
        var result: [String: Any] = ["job": job.id, "folder": job.folder, "seconds": Int((job.finished ?? Date()).timeIntervalSince(job.started)), "steps": Array(job.steps.suffix(15))]
        if job.steps.count > 15 {
            result["earlier_steps"] = job.steps.count - 15
        }
        result["session"] = job.session
        result["turns"] = job.turns
        if job.finished == nil {
            result["status"] = "running"
            result["next"] = "Claude Code is still working on the Mac. Tell the user briefly what it's doing, then call claude_code_status with this job to keep waiting."
        } else if let error = job.error {
            let stopped = error == "stopped" || error.hasPrefix("stopped:")
            result["status"] = stopped ? "stopped" : "failed"
            result["error"] = error
            if stopped, let summary = job.summary, !summary.isEmpty {
                result["summary"] = summary
            }
        } else {
            result["status"] = "done"
            result["summary"] = job.summary ?? ""
            result["next"] = "Check the summary, tell the user what changed. For a follow-up in the same context, call claude_code again with session."
        }
        return result
    }
}
