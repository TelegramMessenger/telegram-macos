import Foundation
import LoomDeveloperBridge
import LoomPlugins

public final class LoomDeveloperFolderWatch {
    static let didLog = Notification.Name("LoomDeveloperFolderWatch.didLog")

    public let folder: URL
    public let access: LoomDeveloperAccess
    public var report: (String, Bool) -> Void = { _, _ in }
    public var retryInterval: TimeInterval = 2

    private let host: LoomDeveloperRunHost
    private let projects: LoomDeveloperProjects?
    private let compile: LoomPluginPackage.Compile
    private let queue = DispatchQueue(label: "LoomDeveloper.folderWatch", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var seen: [String: DeveloperDirectory.FileIdentity]?
    private var pollError: String?
    private var latest: (files: [String: Data], digest: String)?
    private var attempted: String?
    private var installing = false
    private var waiting = false
    private var retryScheduled = false
    private var opened = false
    private var generation = 0

    public init(folder: URL, access: LoomDeveloperAccess, host: LoomDeveloperRunHost, projects: LoomDeveloperProjects? = nil,
                compile: @escaping LoomPluginPackage.Compile = LoomPluginPackage.compileIsolated) {
        self.folder = URL(fileURLWithPath: folder.resolvingSymlinksInPath().standardizedFileURL.path, isDirectory: true)
        self.access = access
        self.host = host
        self.projects = projects
        self.compile = compile
    }

    deinit {
        timer?.cancel()
    }

    public func startPolling(every interval: TimeInterval = 0.6) {
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: interval, leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in self?.poll() }
        self.timer = timer
        timer.resume()
    }

    public func stop() {
        timer?.cancel()
        timer = nil
        generation += 1
        installing = false
    }

    private func poll() {
        do {
            let identities = try LoomDeveloperProjects.fileIdentities(folder)
            guard identities != seen else { return }
            seen = identities
            let files = try LoomDeveloperProjects.readFolder(folder)
            pollError = nil
            let digest = LoomPluginPackage.hash(DraftStore.packageFiles(files))
            DispatchQueue.main.async { [weak self] in self?.offer(files, digest: digest) }
        } catch {
            seen = nil
            let message = LoomDeveloperRunner.describe(error)
            guard message != pollError else { return }
            pollError = message
            let path = folder.path
            DispatchQueue.main.async { [weak self] in self?.log("Could not read \(path): \(message)", error: true) }
        }
    }

    private func offer(_ files: [String: Data], digest: String) {
        latest = (files, digest)
        installLatest()
    }

    private func installLatest() {
        guard timer != nil, !installing, let latest, latest.digest != attempted else { return }
        guard host.registry != nil else {
            if !waiting {
                waiting = true
                log("Waiting for plugins to become available")
            }
            scheduleRetry()
            return
        }
        waiting = false
        attempted = latest.digest
        guard access != .app || LoomPluginRecord.allowsAppTrust else {
            log("App access is available only in Debug builds", error: true)
            return
        }
        installing = true
        generation += 1
        let ticket = generation
        LoomDeveloperRunner.build(latest.files, trust: access.trust, compile: compile, prepared: false) { [weak self] result, diagnostics in
            guard let self, self.generation == ticket else { return }
            switch result {
            case let .failure(error):
                let lines = diagnostics.isEmpty ? [LoomDeveloperRunner.describe(error)] : diagnostics.prefix(12).map { "\($0.location): \($0.message)" }
                for line in lines { self.log(line, error: true) }
                self.finish()
            case let .success(package):
                self.install(package, ticket: ticket)
            }
        }
    }

    private func install(_ package: LoomPluginPackage, ticket: Int) {
        guard let registry = host.registry else {
            attempted = nil
            finish()
            return
        }
        let id = package.manifest.id
        if let previous = registry.record(id), previous.developmentFolder?.standardizedFileURL.path != folder.path || previous.origin != nil {
            if let other = previous.developmentFolder, previous.origin == nil {
                log("Skipped: \(id) is installed from \(other.path)", error: true)
            } else {
                log("Skipped: \(id) is installed as \(previous.origin == nil ? "a regular plugin" : "an edited copy"); remove it or change the id", error: true)
            }
            finish()
            return
        }
        do {
            let plan = try registry.prepare(package, developmentFolder: folder) { [weak self] in self?.generation == ticket }
            host.install(plan, access: access, attribution: "Loom Developer") { [weak self] result in
                guard let self, self.generation == ticket else { return }
                switch result {
                case .success:
                    if registry.record(id)?.enabled == false {
                        try? registry.setEnabled(true, plugin: id)
                    }
                    for grant in self.deniedGrants().sorted() where registry.record(id)?.grants.contains(grant) == true {
                        try? registry.revoke(grant, plugin: id)
                    }
                    self.log((self.opened ? "Reloaded after a change" : "Installed") + " · \(package.manifest.name) \(package.manifest.version.description)")
                    if !self.opened {
                        self.opened = true
                        let entries = self.host.open(id)
                        if !entries.isEmpty { self.log("Opened " + entries.joined(separator: ", ")) }
                    }
                case let .failure(error):
                    self.log(LoomDeveloperRunner.describe(error), error: true)
                    if case .unavailable? = error as? LoomPluginError {
                        self.attempted = nil
                        self.installing = false
                        self.scheduleRetry()
                        return
                    }
                }
                self.finish()
            }
        } catch {
            log(LoomDeveloperRunner.describe(error), error: true)
            finish()
        }
    }

    private func finish() {
        installing = false
        installLatest()
    }

    private func scheduleRetry() {
        guard !retryScheduled else { return }
        retryScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + retryInterval) { [weak self] in
            self?.retryScheduled = false
            self?.installLatest()
        }
    }

    private func deniedGrants() -> Set<String> {
        guard let projects, projects.project(folder.path) != nil else { return [] }
        return projects.runSettings(folder.path).denied
    }

    private func log(_ text: String, error: Bool = false) {
        report(text, error)
        NotificationCenter.default.post(name: Self.didLog, object: self, userInfo: [
            "text": folder.lastPathComponent + ": " + text, "error": error, "project": folder.path,
        ])
    }
}
