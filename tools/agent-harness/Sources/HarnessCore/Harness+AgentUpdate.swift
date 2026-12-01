import Foundation

extension Harness {
    public static let restorePointLifetime: TimeInterval = 24 * 60 * 60
    public static let updateRoomBytes: Int64 = 2 * 1024 * 1024 * 1024

    public var agentInstall: AgentInstall? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return agentInstallValue
    }

    func setAgentInstall(_ value: AgentInstall?) {
        stateLock.lock()
        agentInstallValue = value
        stateLock.unlock()
    }

    public var updateBlocker: String? {
        if case let .missing(volume) = paths.storageAvailability {
            return VMStorage.missingMessage(volume: volume, language: "en")
        }
        guard paths.isProvisioned else {
            return "set up the VM first" //TODOLANG
        }
        switch phase {
        case .provisioning:
            return "the VM is being set up" //TODOLANG
        case .installingPlugin:
            return "a plugin is being installed" //TODOLANG
        case .ready:
            return nil
        case .failed where (try? loadConfig())?.gatewayBlocked == true:
            return nil
        default:
            return "start the agent first" //TODOLANG
        }
    }

    public var localizedUpdateBlocker: String? {
        if case let .missing(volume) = paths.storageAvailability {
            return VMStorage.missingMessage(volume: volume)
        }
        switch updateBlocker {
        case "set up the VM first": return CoreL10n.tr("agentUpdate.set.up.the.vm.first")
        case "the VM is being set up": return CoreL10n.tr("agentUpdate.the.vm.is.being.set.up")
        case "a plugin is being installed": return CoreL10n.tr("agentUpdate.a.plugin.is.being.installed")
        case "start the agent first": return CoreL10n.tr("agentUpdate.start.the.agent.first")
        default: return updateBlocker
        }
    }

    public var desiredAgent: HermesRelease? {
        guard let config = try? loadConfig(), HermesInstaller.isTag(config.agentVersion) else {
            return nil
        }
        return HermesRelease(tag: config.agentVersion, commit: config.agentCommit.isEmpty ? nil : config.agentCommit, url: "https://github.com/\(HermesReleases.repository)/releases/tag/\(config.agentVersion)")
    }

    public func unblockGatewayAnyway() -> Result<Void, HarnessFailure> {
        if case let .failure(error) = runIntegrity("unblock_gateway", input: nil) {
            journal.log("guard", "couldn't clear the gateway block: \(error.message)")
            return .failure(error)
        }
        journal.log("guard", "the owner started the agent although the integrity check had blocked it")
        _ = try? changeConfig { config in
            config.gatewayBlocked = false
            return config
        }
        return .success(())
    }

    public func recordAgentUpdate(_ release: HermesRelease) {
        if case let .failure(error) = runIntegrity("unblock_gateway", input: nil) {
            journal.log("guard", "couldn't clear the gateway block after the agent update: \(error.message)")
        }
        try? changeConfig { config in
            config.gatewayBlocked = false
            config.agentVersion = release.tag
            config.agentCommit = release.commit ?? ""
            if let failed = AgentVersion(config.agentFailedVersion), let version = release.version, version < failed {
                return
            }
            config.agentFailedVersion = ""
        }
    }

    public func recordAgentUpdateFailure(_ release: HermesRelease) {
        try? changeConfig { config in
            config.agentFailedVersion = release.tag
        }
    }

    public func updatesAutomatically(to release: HermesRelease) -> Bool {
        return (try? loadConfig().agentFailedVersion) != release.tag
    }

    public func setAutoUpdateAgent(_ enabled: Bool) throws {
        let changed = try changeConfig { config -> Bool in
            guard config.autoUpdateAgent != enabled else {
                return false
            }
            config.autoUpdateAgent = enabled
            return true
        }
        guard changed else {
            return
        }
        journal.log("update", enabled ? "Hermes updates itself at night when idle" : "Hermes updates only when you ask")
    }

    public func probeAgent() -> AgentInstall? {
        guard case let .success(result) = vmRun(HermesInstaller.probeCommand, timeout: 30, logged: false), result.code == 0 else {
            return nil
        }
        let install = AgentInstall.parse(result.output)
        setAgentInstall(install)
        return install
    }

    func checkAgentAfterBoot(_ link: AgentLink) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var waited = 0
            while let self, self.isCurrent(link), !self.widgetRunner.isAppConnected, waited < 90 {
                Thread.sleep(forTimeInterval: 2)
                waited += 2
            }
            guard let self, self.isCurrent(link), let install = self.probeAgent() else {
                return
            }
            let commit = install.commit.map { " (\($0.prefix(12)))" } ?? ""
            self.journal.log("agent", "Hermes \(install.label)\(commit)")
            if let desired = self.desiredAgent, let wanted = desired.version, let installed = install.version, installed < wanted {
                self.journal.log("update", "Hermes \(installed) is older than \(wanted), the version it was updated to (the VM was reset or rebuilt); bringing it back up with a restore point")
                self.onAgentBehind?(desired)
            }
        }
    }

    public func makeUpdateRestorePoint() -> Result<Void, HarnessFailure> {
        guard !isRunning else {
            return .failure(HarnessFailure(CoreL10n.message("agentUpdate.the.vm.is.still.running"))) //TODOLANG
        }
        let target = paths.diskBeforeUpdate
        try? FileManager.default.removeItem(at: target)
        let status = copyfile(paths.disk.path, target.path, nil, copyfile_flags_t(COPYFILE_ALL | COPYFILE_CLONE | COPYFILE_DATA_SPARSE))
        guard status == 0, Harness.logicalSize(target) == Harness.logicalSize(paths.disk) else {
            let reason = String(cString: strerror(errno))
            try? FileManager.default.removeItem(at: target)
            return .failure(HarnessFailure(CoreL10n.message("agentUpdate.copying.the.vm.disk.failed", reason))) //TODOLANG
        }
        let made = Date()
        try? FileManager.default.setAttributes([.creationDate: made, .modificationDate: made], ofItemAtPath: target.path)
        try? Data().write(to: paths.updateInProgress)
        journal.log("update", "restore point made (\(paths.diskBeforeUpdate.lastPathComponent))")
        return .success(())
    }

    func recoverInterruptedUpdate() {
        guard FileManager.default.fileExists(atPath: paths.updateInProgress.path), !isRunningUpdate else {
            return
        }
        try? FileManager.default.removeItem(at: paths.updateInProgress)
        guard hasUpdateRestorePoint else {
            return
        }
        switch restoreUpdateRestorePoint() {
        case .success:
            journal.log("update", "an agent update was cut off (Dictator quit or the Mac lost power); the agent's disk from before it is back")
            incidents.report(CoreL10n.tr("agentUpdate.an.agent.update.was.interrupted"), CoreL10n.tr("agentUpdate.dictator.put.the.agent.back.the.way.it")) //TODOLANG
        case let .failure(error):
            journal.log("update", "an agent update was cut off and the disk from before it couldn't be put back: \(error.message)")
        }
    }

    public func restoreUpdateRestorePoint() -> Result<Void, HarnessFailure> {
        guard !isRunning else {
            return .failure(HarnessFailure(CoreL10n.message("agentUpdate.the.vm.is.still.running"))) //TODOLANG
        }
        guard FileManager.default.fileExists(atPath: paths.diskBeforeUpdate.path) else {
            return .failure(HarnessFailure(CoreL10n.message("agentUpdate.the.restore.point.is.missing"))) //TODOLANG
        }
        guard rename(paths.diskBeforeUpdate.path, paths.disk.path) == 0 else {
            return .failure(HarnessFailure(CoreL10n.message("agentUpdate.putting.the.vm.disk.back.failed", String(cString: strerror(errno))))) //TODOLANG
        }
        journal.log("update", "the VM disk from before the update is back")
        return .success(())
    }

    public var hasUpdateRestorePoint: Bool {
        return FileManager.default.fileExists(atPath: paths.diskBeforeUpdate.path)
    }

    func settleUpdateRestorePoint(realTurn: Bool, now: Date = Date()) {
        guard !isRunningUpdate, let attributes = try? FileManager.default.attributesOfItem(atPath: paths.diskBeforeUpdate.path) else {
            return
        }
        let created = attributes[.creationDate] as? Date ?? now
        guard realTurn || now.timeIntervalSince(created) >= Harness.restorePointLifetime else {
            return
        }
        try? FileManager.default.removeItem(at: paths.diskBeforeUpdate)
        journal.log("update", realTurn ? "the updated agent answered a real message; the restore point is removed" : "the restore point is a day old and removed")
    }

    public var isRunningUpdate: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return updateRunning
    }

    public func beginUpdate() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard !updateRunning, !storageMoving else {
            return false
        }
        updateRunning = true
        integrity.pauseForMaintenance()
        return true
    }

    public func endUpdate() {
        stateLock.lock()
        updateRunning = false
        stateLock.unlock()
        integrity.resumeAfterMaintenance()
        updateSettled()
    }

    public func updateSettled() {
        try? FileManager.default.removeItem(at: paths.updateInProgress)
    }

    public func smokeTurn() -> Result<Void, HarnessFailure> {
        stateLock.lock()
        let link = currentLink
        stateLock.unlock()
        guard let link, link.waitUntilReady(timeout: 120) else {
            return .failure(HarnessFailure(CoreL10n.message("agentUpdate.the.agent.isn.t.answering.health"))) //TODOLANG
        }
        let key = EvalChats.prefix + String(format: "%016d", Int(Date().timeIntervalSince1970))
        do {
            let reply = try link.message(chat: key, text: "This is Dictator checking that you work after an update. Reply with the single word ok and nothing else.", remember: false, record: false)
            guard reply.sessionId != nil else {
                return .failure(HarnessFailure(CoreL10n.message("agentUpdate.the.reply.had.no.session.id"))) //TODOLANG
            }
            guard reply.text.lowercased().contains("ok") else {
                return .failure(HarnessFailure(CoreL10n.message("agentUpdate.the.reply.was", reply.text.prefix(80)))) //TODOLANG
            }
            return .success(())
        } catch {
            return .failure(HarnessFailure((error as? AgentLinkError)?.description ?? "\(error)"))
        }
    }
}

public final class HarnessUpdateDriver: AgentUpdateDriver {
    private let harness: Harness
    private let stop: () -> Result<Void, HarnessFailure>
    private let start: () -> Result<Void, HarnessFailure>

    public init(harness: Harness, stop: @escaping () -> Result<Void, HarnessFailure>, start: @escaping () -> Result<Void, HarnessFailure>) {
        self.harness = harness
        self.stop = stop
        self.start = start
    }

    public var blocker: String? {
        return harness.updateBlocker
    }

    public var localizedBlocker: String? {
        return harness.localizedUpdateBlocker
    }

    public var isIdle: Bool {
        return harness.isIdle
    }

    public var reinstallsSameVersion: Bool {
        return (try? harness.loadConfig())?.gatewayBlocked == true
    }

    public func installReplaced() {
        guard (try? harness.loadConfig())?.gatewayBlocked == true else {
            return
        }
        if case let .failure(error) = harness.runIntegrity("unblock_gateway", input: nil) {
            harness.journal.log("guard", "couldn't clear the gateway block after Hermes was reinstalled: \(error.message)")
        }
    }

    public func hasRoom() -> Bool {
        return (Harness.freeBytes(at: harness.paths.storageRoot) ?? 0) >= Harness.updateRoomBytes
    }

    public func stopVM() -> Result<Void, HarnessFailure> {
        return stop()
    }

    public func startVM() -> Result<Void, HarnessFailure> {
        return start()
    }

    public func makeRestorePoint() -> Result<Void, HarnessFailure> {
        return harness.makeUpdateRestorePoint()
    }

    public func restoreRestorePoint() -> Result<Void, HarnessFailure> {
        return harness.restoreUpdateRestorePoint()
    }

    public func run(_ command: String, timeout: Int) -> Result<VMCommandResult, HarnessFailure> {
        return harness.vmRun(command, timeout: timeout, logged: false)
    }

    public func smokeTurn() -> Result<Void, HarnessFailure> {
        return harness.smokeTurn()
    }

    public func pause(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }

    public func log(_ text: String) {
        harness.journal.log("update", text)
    }
}
