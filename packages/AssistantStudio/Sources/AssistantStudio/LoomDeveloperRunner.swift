import Foundation
import LoomCore
import LoomDeveloperBridge
import LoomPlugins
import LoomUI
import PlatformServices

public protocol LoomDeveloperRunHost: AnyObject {
    var registry: LoomPluginRegistry? { get }
    func install(_ plan: LoomPluginInstall, access: LoomDeveloperAccess, attribution: String, completion: @escaping (Result<Set<String>, Error>) -> Void)
    func open(_ pluginID: String) -> [String]
    func close(_ pluginID: String)
}

public struct LoomDeveloperLogLine: Equatable {
    public let time: Date
    public let text: String
    public let isError: Bool
    public internal(set) var projectKey: String? = nil
}

public final class LoomDeveloperRunner: LoomDeveloperKindRunner {
    public enum Phase: String {
        case stopped
        case installing
        case running
        case failed
    }

    public private(set) var phase: Phase = .stopped
    public private(set) var runningKey: String?
    public private(set) var diagnostics: [LoomDeveloperDiagnostic] = []
    public var onSettingsError: ((String) -> Void)?
    public var onChange: (() -> Void)?
    public weak var host: LoomDeveloperRunHost?
    public var pollInterval: TimeInterval = 0.6

    public var log: [LoomDeveloperLogLine] { logBuffer.lines }

    private let projects: LoomDeveloperProjects
    private let compile: LoomPluginPackage.Compile
    private var logBuffer = LoomDeveloperLog()
    private var installedID: String?
    private var watchedDigest: String?
    private var watchedIdentities: [String: DeveloperDirectory.FileIdentity]?
    private var polling = false
    private var cleanSources: String?
    private var timer: Timer?
    private var generation = 0
    private var checkGeneration = 0
    private var folderWatchObserver: NSObjectProtocol?

    public init(projects: LoomDeveloperProjects, compile: @escaping LoomPluginPackage.Compile = LoomPluginPackage.compileIsolated) {
        self.projects = projects
        self.compile = compile
        folderWatchObserver = NotificationCenter.default.addObserver(forName: LoomDeveloperFolderWatch.didLog, object: nil, queue: .main) { [weak self] note in
            guard let self, let text = note.userInfo?["text"] as? String, let project = note.userInfo?["project"] as? String else { return }
            self.append(text, error: note.userInfo?["error"] as? Bool == true, project: project)
            self.onChange?()
        }
    }

    deinit {
        timer?.invalidate()
        folderWatchObserver.map(NotificationCenter.default.removeObserver)
    }

    public func record(_ key: String) -> LoomPluginRecord? {
        if let copy = editedCopy(key) { return copy }
        let runningID = key == runningKey ? installedID : nil
        guard let id = runningID ?? projects.project(key)?.pluginID, !id.isEmpty,
              let record = host?.registry?.record(id), record.developmentFolder?.standardizedFileURL.path == key else { return nil }
        return record
    }

    public func journal(_ key: String) -> [LoomPluginAccess] {
        guard let record = record(key) else { return [] }
        return host?.registry?.journal(record.manifest.id) ?? []
    }

    public func check(_ key: String) {
        checkGeneration += 1
        let ticket = checkGeneration
        guard projects.project(key) != nil else { diagnostics = []; onChange?(); return }
        let compile = self.compile
        let clean = cleanSources
        let folder = URL(fileURLWithPath: key, isDirectory: true)
        Self.detached { [weak self] in
            let sources = try? LoomDeveloperProjects.readFolder(folder, including: LoomDeveloperProjects.isSource)
            let digest = sources.map { LoomPluginPackage.hash($0) }
            let diagnostics = sources.map { digest == clean ? [] : LoomDeveloperProjects.diagnose($0, compile: compile) } ?? []
            DispatchQueue.main.async {
                guard let self, self.checkGeneration == ticket else { return }
                if diagnostics.isEmpty, let digest { self.cleanSources = digest }
                self.diagnostics = diagnostics
                self.onChange?()
            }
        }
    }

    public func logFindings(_ key: String) {
        guard let files = try? projects.files(key) else { return }
        Self.detached { [weak self, compile] in
            let warnings = LoomProjectCheck(files, compile: compile).warnings
            DispatchQueue.main.async {
                warnings.forEach { self?.append($0, project: key) }
                self?.onChange?()
            }
        }
    }

    static func detached(_ body: @escaping () -> Void) {
        let thread = Thread(block: body)
        thread.stackSize = 8 << 20
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    public func run(_ key: String) {
        if let runningKey, runningKey != key { stop() }
        runningKey = key
        install(key, opening: true, reason: nil)
    }

    public func access(_ key: String) -> LoomDeveloperAccess {
        isEditedCopy(key) ? .user : projects.runSettings(key).access
    }

    public func editedCopy(_ key: String) -> LoomPluginRecord? {
        host?.registry?.editedCopy(inFolder: URL(fileURLWithPath: key, isDirectory: true))
    }

    public func editedCopyID(_ key: String) -> String? {
        editedCopy(key)?.manifest.id ?? projects.editedCopyID(key)
    }

    public func isEditedCopy(_ key: String) -> Bool {
        editedCopyID(key) != nil
    }

    public func deniedGrants(_ key: String) -> Set<String> {
        projects.runSettings(key).denied
    }

    public func setAccess(_ access: LoomDeveloperAccess, for key: String) {
        var current = projects.runSettings(key)
        current.access = access
        guard save(current, for: key) else { return }
        if runningKey == key { install(key, opening: false, reason: "Reinstalled with \(access.rawValue) access") }
        onChange?()
    }

    public func setGrant(_ grant: String, allowed: Bool, for key: String) {
        var current = projects.runSettings(key)
        if allowed { current.denied.remove(grant) } else { current.denied.insert(grant) }
        guard save(current, for: key) else { return }
        if let record = record(key) {
            do {
                if allowed {
                    if runningKey == key { install(key, opening: false, reason: "Allowed \(grant)") }
                } else {
                    try host?.registry?.revoke(grant, plugin: record.manifest.id)
                    append("Denied \(grant)", project: key)
                }
            } catch {
                append(Self.describe(error), error: true, project: key)
            }
        }
        onChange?()
    }

    public func apply(_ settings: LoomDeveloperProjects.RunSettings, for key: String) {
        let previous = projects.runSettings(key)
        guard save(settings, for: key) else { return }
        if let record = record(key) {
            for grant in settings.denied.subtracting(previous.denied).sorted() where record.grants.contains(grant) {
                try? host?.registry?.revoke(grant, plugin: record.manifest.id)
            }
        }
        if runningKey == key, previous.access != settings.access || !previous.denied.subtracting(settings.denied).isEmpty {
            install(key, opening: false, reason: "Reinstalled with \(settings.access.rawValue) access")
        }
        onChange?()
    }

    private func save(_ settings: LoomDeveloperProjects.RunSettings, for key: String) -> Bool {
        do { try projects.saveRunSettings(settings, for: key); return true }
        catch {
            append(Self.describe(error), error: true, project: key)
            onSettingsError?(Self.describe(error))
            onChange?()
            return false
        }
    }

    public func stop() {
        guard let key = runningKey else { return }
        checkGeneration += 1
        generation += 1
        timer?.invalidate()
        timer = nil
        let installed = record(key)
        runningKey = nil
        installedID = nil
        watchedDigest = nil
        if let copy = editedCopy(key) {
            host?.close(copy.manifest.id)
            append("Stopped watching \(copy.manifest.name); the installed copy stays on", project: key)
        } else if let record = installed {
            host?.close(record.manifest.id)
            do {
                try host?.registry?.setEnabled(false, plugin: record.manifest.id)
                append("Stopped \(record.manifest.name)", project: key)
            } catch {
                append(Self.describe(error), error: true, project: key)
            }
        }
        phase = .stopped
        onChange?()
    }

    public func uninstall(_ key: String) {
        if runningKey == key { stop() }
        if let copy = editedCopy(key) {
            host?.close(copy.manifest.id)
            host?.registry?.restoreOriginal(copy.manifest.id, useUpdate: false) { [weak self] result in
                switch result {
                case .success: self?.append("Restored the original \(copy.manifest.name)", project: key)
                case let .failure(error): self?.append(Self.describe(error), error: true, project: key)
                }
                self?.onChange?()
            }
            return
        }
        guard !isEditedCopy(key), let record = record(key) else { return }
        host?.close(record.manifest.id)
        do {
            try host?.registry?.remove(record.manifest.id)
            append("Uninstalled \(record.manifest.name)", project: key)
        } catch {
            append(Self.describe(error), error: true, project: key)
        }
        onChange?()
    }

    public func clearLog() {
        logBuffer.clear()
        onChange?()
    }

    static func readSnapshot(of folder: URL) throws -> (files: [String: Data], digest: String) {
        let files = try LoomDeveloperProjects.readFolder(folder)
        return (files, LoomPluginPackage.hash(DraftStore.packageFiles(files)))
    }

    static func retryMetadata<T>(once: Bool = true, run: @escaping (@escaping (Result<T, Error>) -> Void) -> Void,
                                 completion: @escaping (Result<T, Error>) -> Void) {
        run { result in
            if once, case let .failure(pending as LoomPluginMetadataPending) = result {
                LoomPluginMetadata.prepare(pending.inputs) { error in
                    if let error { completion(.failure(error)) } else { retryMetadata(once: false, run: run, completion: completion) }
                }
                return
            }
            completion(result)
        }
    }

    static func activateInstalled(_ package: LoomPluginPackage, in registry: LoomPluginRegistry, denied: Set<String>,
                                  opening: Bool, reason: String, host: LoomDeveloperRunHost) -> [String] {
        let id = package.manifest.id
        if registry.record(id)?.enabled == false {
            try? registry.setEnabled(true, plugin: id)
        }
        for grant in denied.sorted() where registry.record(id)?.grants.contains(grant) == true {
            try? registry.revoke(grant, plugin: id)
        }
        var messages = ["\(reason) · \(package.manifest.name) \(package.manifest.version.description)"]
        if opening {
            let opened = host.open(id)
            if !opened.isEmpty { messages.append("Opened " + opened.joined(separator: ", ")) }
        }
        return messages
    }

    func reloadIfChanged() {
        guard let key = runningKey, phase != .installing, !polling else { return }
        polling = true
        let ticket = generation
        let known = watchedIdentities
        let folder = URL(fileURLWithPath: key, isDirectory: true)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let identities = try? LoomDeveloperProjects.fileIdentities(folder)
            let changed = identities == nil || identities != known
            let digest = changed ? (try? Self.readSnapshot(of: folder).digest) : nil
            DispatchQueue.main.async {
                guard let self else { return }
                self.polling = false
                guard self.generation == ticket, self.runningKey == key, self.phase != .installing else { return }
                self.watchedIdentities = identities
                guard let digest, digest != self.watchedDigest else { return }
                self.watchedDigest = digest
                self.install(key, opening: false, reason: "Reloaded after a change")
            }
        }
    }

    private func install(_ key: String, opening: Bool, reason: String?) {
        guard let host, let registry = host.registry else {
            phase = .failed
            append("Plugins are unavailable for this account", error: true)
            onChange?()
            return
        }
        checkGeneration += 1
        generation += 1
        let ticket = generation
        phase = .installing
        watchedIdentities = nil
        onChange?()
        guard projects.project(key) != nil else {
            fail(Self.describe(StudioError("The project is unavailable", kind: "missing")))
            return
        }
        let access = self.access(key)
        guard access != .app || LoomPluginRecord.allowsAppTrust else {
            fail("App access is available only in Debug builds")
            return
        }
        let folder = URL(fileURLWithPath: key, isDirectory: true)
        let compile = self.compile
        Self.detached { [weak self] in
            let read = Result { try Self.readSnapshot(of: folder) }
            DispatchQueue.main.async {
                guard let self, self.generation == ticket, self.runningKey == key else { return }
                switch read {
                case let .failure(error):
                    self.fail(Self.describe(error))
                case let .success(read):
                    self.watchedDigest = read.digest
                    self.build(key, files: read.files, access: access, compile: compile, registry: registry, host: host, ticket: ticket, opening: opening, reason: reason)
                }
            }
        }
    }

    private func build(_ key: String, files: [String: Data], access: LoomDeveloperAccess, compile: @escaping LoomPluginPackage.Compile,
                       registry: LoomPluginRegistry, host: LoomDeveloperRunHost, ticket: Int, opening: Bool, reason: String?) {
        Self.build(files, trust: access.trust, compile: compile) { [weak self] result, check in
            guard let self, self.generation == ticket, self.runningKey == key else { return }
            let diagnostics = check.errors
            self.diagnostics = diagnostics
            check.warnings.forEach { self.append($0) }
            switch result {
            case let .failure(error):
                self.fail(diagnostics.first.map { "\($0.location): \($0.message)" } ?? Self.describe(error))
                self.startWatching()
            case let .success(package):
                do {
                    if let copyID = self.editedCopyID(key), copyID != package.manifest.id {
                        throw StudioError.denied("This project is the edited copy of \(copyID); change its id back to run it")
                    }
                    let settings = try self.projects.checkedRunSettings(key)
                    if settings.toolManaged, let installedID = self.installedID, installedID != package.manifest.id {
                        throw StudioError.denied("Stop the running project before changing its plugin id")
                    }
                    if settings.toolManaged, let previous = registry.record(package.manifest.id),
                       previous.developmentFolder?.standardizedFileURL.path != key || previous.origin != nil {
                        throw StudioError.denied("A tool project cannot replace another installed plugin")
                    }
                    let previous = registry.record(package.manifest.id)
                    let changedSensitiveCode = previous.map { $0.digest != package.digest && $0.grants.contains(where: { $0.hasSuffix(".read") }) } ?? false
                    let plan = try registry.prepare(package, developmentFolder: URL(fileURLWithPath: key, isDirectory: true),
                                                    replaceGrants: settings.toolManaged && (self.installedID == nil || changedSensitiveCode)) { [weak self] in
                        self?.generation == ticket
                    }
                    let attribution = settings.toolName.map { "\($0) via Loom Developer" } ?? "Loom Developer"
                    host.install(plan, access: plan.previous?.origin == nil ? access : .user, attribution: attribution) { [weak self] result in
                        guard let self, self.generation == ticket, self.runningKey == key else { return }
                        switch result {
                        case .success:
                            self.installedID = package.manifest.id
                            self.phase = .running
                            for line in Self.activateInstalled(package, in: registry, denied: settings.denied, opening: opening,
                                                               reason: reason ?? "Installed", host: host) {
                                self.append(line)
                            }
                            self.onChange?()
                        case let .failure(error):
                            self.fail(Self.describe(error))
                        }
                        self.startWatching()
                    }
                } catch {
                    self.fail(Self.describe(error))
                    self.startWatching()
                }
            }
        }
    }

    static func build(_ files: [String: Data], trust: LoomTrust, compile: @escaping LoomPluginPackage.Compile,
                      completion: @escaping (Result<LoomPluginPackage, Error>, LoomProjectCheck) -> Void) {
        let compiler = trust == .app ? LoomPluginPackage.compileAppInProcess : compile
        var check = LoomProjectCheck()
        retryMetadata(run: { finish in
            detached {
                let found = LoomProjectCheck(files, compile: compiler)
                let result: Result<LoomPluginPackage, Error> = found.errors.isEmpty ? Result {
                    let packageFiles = try LoomDeveloperProjects.packageFiles(files)
                    return trust == .app ? try LoomPluginPackage(developmentFiles: packageFiles, trust: .app)
                        : try LoomPluginPackage(files: packageFiles, development: true, compile: compiler)
                } : .failure(StudioError("The project has errors"))
                DispatchQueue.main.async {
                    check = found
                    finish(result)
                }
            }
        }) { completion($0, check) }
    }

    private func startWatching() {
        guard timer == nil, runningKey != nil else { return }
        let timer = PlatformTimer.runLoop(after: pollInterval, repeats: true) { [weak self] _ in self?.reloadIfChanged() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func fail(_ message: String) {
        phase = .failed
        append(message, error: true)
        onChange?()
    }

    private func append(_ text: String, error: Bool = false, project: String? = nil) {
        logBuffer.append(text, error: error, project: project ?? runningKey)
    }

    public func assistantContext(_ key: String, file: String, dirty: Bool) -> String? {
        guard let project = projects.project(key) else { return nil }
        let access = self.access(key)
        let denied = deniedGrants(key).sorted()
        var lines = [
            "[The user is working in Loom Developer, Telegram's add-on workspace, on the project “\(project.name)”.",
            "Project folder: \(project.folder.path)",
            "Plugin id: \(project.pluginID). Studio project id for addon_read, addon_write, addon_check, addon_test and addon_preview: \(project.pluginID).",
            "Open file: \(file)\(dirty ? " (unsaved edits in the editor)" : "")",
            "Files: " + projects.paths(key).joined(separator: ", "),
            "Run state: \(phase(of: key).rawValue). Access level for runs: \(access.rawValue)\(Self.accessExplanation(access))" + (denied.isEmpty ? "." : "; switched off: " + denied.joined(separator: ", ") + "."),
        ]
        lines += record(key).map(LoomDeveloperEditedCopy.assistantLines) ?? []
        lines += Self.errorLines(diagnostics, log: log)
        lines.append("Requests are about this project: change its files with addon_write (or addon_read first), check them with addon_check and addon_test, and the user's Run reloads the plugin in the app after every write. Use the run and stop commands to run the project again or stop it. Don't create a separate add-on unless the user asks.]")
        return lines.joined(separator: "\n")
    }

    static func errorLines(_ diagnostics: [LoomDeveloperDiagnostic], log: [LoomDeveloperLogLine]) -> [String] {
        var lines = diagnostics.isEmpty ? ["Errors: none."] : ["Errors:"] + diagnostics.prefix(12).map { "- \($0.location): \($0.message)" }
        if let last = log.last { lines.append("Last log line: \(last.text)") }
        return lines
    }

    static func accessExplanation(_ access: LoomDeveloperAccess) -> String {
        switch access {
        case .full: return " (user trust, every declared permission granted, no consent sheet)"
        case .user: return " (an ordinary add-on: user trust and the consent sheet)"
        case .app: return " (app trust with sensitive functions refused: the project may call Telegram's app library functions; it is for testing on this Mac only and can't be exported or shared)"
        }
    }

    static func describe(_ error: Error) -> String {
        if let failure = error as? LoomCompilation.Failure { return failure.message }
        if let studio = error as? StudioError { return studio.description }
        return (error as? LocalizedError)?.errorDescription ?? "\(error)"
    }
}
