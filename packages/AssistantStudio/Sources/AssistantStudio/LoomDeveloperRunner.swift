import Foundation
import LoomCore
import LoomPlugins
import LoomUI

public enum LoomDeveloperAccess: String, CaseIterable {
    case full
    case user
    case app

    public var trust: LoomTrust { self == .app ? .app : .user }
}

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
    public fileprivate(set) var projectKey: String? = nil
}

public final class LoomDeveloperRunner: LoomDeveloperKindRunner {
    public enum Phase: String {
        case stopped
        case installing
        case running
        case failed
    }

    public let kind = LoomDeveloperKind.addon
    public private(set) var phase: Phase = .stopped
    public private(set) var runningKey: String?
    public private(set) var log: [LoomDeveloperLogLine] = []
    public private(set) var diagnostics: [LoomDeveloperDiagnostic] = []
    public var onSettingsError: ((String) -> Void)?
    public var onChange: (() -> Void)?
    public weak var host: LoomDeveloperRunHost?
    public var pollInterval: TimeInterval = 0.6

    private let projects: LoomDeveloperProjects
    private let compile: LoomPluginPackage.Compile
    private var installedID: String?
    private var watchedDigest: String?
    private var timer: Timer?
    private var generation = 0
    private var checkGeneration = 0
    private static let maxLog = 200

    public init(projects: LoomDeveloperProjects, compile: @escaping LoomPluginPackage.Compile = LoomPluginPackage.compileIsolated) {
        self.projects = projects
        self.compile = compile
    }

    deinit {
        timer?.invalidate()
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
        guard let files = try? projects.files(key) else { diagnostics = []; onChange?(); return }
        let compile = self.compile
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let diagnostics = LoomDeveloperProjects.diagnose(files, compile: compile)
            DispatchQueue.main.async {
                guard let self, self.checkGeneration == ticket else { return }
                self.diagnostics = diagnostics
                self.onChange?()
            }
        }
    }

    public func run(_ key: String) {
        if let runningKey, runningKey != key { stop() }
        runningKey = key
        install(key, opening: true, reason: nil)
    }

    public func access(_ key: String) -> LoomDeveloperAccess {
        isEditedCopy(key) ? .user : settings(key).access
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
        settings(key).denied
    }

    public func setAccess(_ access: LoomDeveloperAccess, for key: String) {
        var current = settings(key)
        current.access = access
        guard save(current, for: key) else { return }
        if runningKey == key { install(key, opening: false, reason: "Reinstalled with \(access.rawValue) access") }
        onChange?()
    }

    public func setGrant(_ grant: String, allowed: Bool, for key: String) {
        var current = settings(key)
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
        let previous = self.settings(key)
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

    func settings(_ key: String) -> LoomDeveloperProjects.RunSettings {
        projects.runSettings(key)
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
        log = []
        onChange?()
    }

    func reloadIfChanged() {
        guard let key = runningKey, phase != .installing, let files = try? projects.files(key) else { return }
        let digest = LoomPluginPackage.hash(DraftStore.packageFiles(files))
        guard digest != watchedDigest else { return }
        watchedDigest = digest
        install(key, opening: false, reason: "Reloaded after a change")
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
        onChange?()
        let files: [String: Data]
        do {
            files = try projects.files(key)
        } catch {
            fail(Self.describe(error))
            return
        }
        watchedDigest = LoomPluginPackage.hash(DraftStore.packageFiles(files))
        let access = self.access(key)
        guard access != .app || LoomPluginRecord.allowsAppTrust else {
            fail("App access is available only in Debug builds")
            return
        }
        build(files, trust: access.trust, prepared: false) { [weak self] result, diagnostics in
            guard let self, self.generation == ticket, self.runningKey == key else { return }
            self.diagnostics = diagnostics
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
                            if registry.record(package.manifest.id)?.enabled == false {
                                try? registry.setEnabled(true, plugin: package.manifest.id)
                            }
                            for grant in settings.denied.sorted() where registry.record(package.manifest.id)?.grants.contains(grant) == true {
                                try? registry.revoke(grant, plugin: package.manifest.id)
                            }
                            self.installedID = package.manifest.id
                            self.phase = .running
                            self.append((reason ?? "Installed") + " · \(package.manifest.name) \(package.manifest.version.description)")
                            if opening {
                                let opened = host.open(package.manifest.id)
                                if !opened.isEmpty { self.append("Opened " + opened.joined(separator: ", ")) }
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

    private func build(_ files: [String: Data], trust: LoomTrust, prepared: Bool,
                       completion: @escaping (Result<LoomPluginPackage, Error>, [LoomDeveloperDiagnostic]) -> Void) {
        let compile = trust == .app ? LoomPluginPackage.compileAppInProcess : self.compile
        let thread = Thread {
            let diagnostics = LoomDeveloperProjects.diagnose(files, compile: compile)
            let result: Result<LoomPluginPackage, Error>
            if diagnostics.isEmpty {
                result = Result {
                    let packageFiles = try LoomDeveloperProjects.packageFiles(files)
                    return trust == .app ? try LoomPluginPackage(developmentFiles: packageFiles, trust: .app)
                        : try LoomPluginPackage(files: packageFiles, development: true, compile: compile)
                }
            } else {
                result = .failure(StudioError("The project has errors"))
            }
            DispatchQueue.main.async {
                if case let .failure(pending as LoomPluginMetadataPending) = result, !prepared {
                    LoomPluginMetadata.prepare(pending.inputs) { [weak self] error in
                        if let error {
                            completion(.failure(error), diagnostics)
                        } else {
                            self?.build(files, trust: trust, prepared: true, completion: completion)
                        }
                    }
                    return
                }
                completion(result, diagnostics)
            }
        }
        thread.stackSize = 8 << 20
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    private func startWatching() {
        guard timer == nil, runningKey != nil else { return }
        let timer = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in self?.reloadIfChanged() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func fail(_ message: String) {
        phase = .failed
        append(message, error: true)
        onChange?()
    }

    private func append(_ text: String, error: Bool = false, project: String? = nil) {
        log.append(LoomDeveloperLogLine(time: Date(), text: text, isError: error, projectKey: project ?? runningKey))
        if log.count > Self.maxLog { log.removeFirst(log.count - Self.maxLog) }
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
