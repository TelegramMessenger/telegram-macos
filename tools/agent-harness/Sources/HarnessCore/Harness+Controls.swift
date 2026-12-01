import Foundation
import Security

extension Harness {
    public func controls() -> HarnessControls {
        var controls = HarnessControls()
        controls.status = { [weak self] in self?.controlStatus() ?? [:] }
        controls.models = { [weak self] in self?.availableModels() ?? .failure(HarnessFailure("Dictator is shutting down")) }
        controls.setModel = { [weak self] model, effort in self?.setModel(model, effort: effort) ?? .failure(HarnessFailure("Dictator is shutting down")) }
        controls.setPriority = { [weak self] enabled in
            guard let self else { return .failure(HarnessFailure("Dictator is shutting down")) }
            do {
                return .success(try self.setPriority(enabled))
            } catch {
                return .failure(HarnessFailure(error))
            }
        }
        controls.dailyLimit = { [weak self] in ((try? self?.loadConfig()) ?? HarnessConfig.default).dailyRequestLimit }
        controls.setDailyLimit = { [weak self] value in
            guard let self else { return .failure(HarnessFailure("Dictator is shutting down")) }
            do {
                try self.setDailyLimit(value)
                return .success(value)
            } catch {
                return .failure(HarnessFailure(error))
            }
        }
        controls.confirm = { [weak self] confirmation in self?.confirmMacScript(confirmation) ?? false }
        controls.macMCP = { [weak self] in self?.macMCP }
        controls.telegramPermissionsURL = paths.telegramPermissions
        controls.telegramPermissionsMirror = { [paths] in paths.sandboxedTelegramPermissions }
        controls.macPermissionsURL = paths.macPermissions
        controls.journalURL = paths.journal
        controls.setAutoApprove = { [weak self] enabled in self?.changeApprovals(autoApprove: enabled) ?? .failure(HarnessFailure("Dictator is shutting down")) }
        controls.resources = { [weak self] in (try? self?.loadConfig()).flatMap { $0 }.map(HarnessResources.init) }
        controls.setResources = { [weak self] resources in
            guard let self else { return .failure(HarnessFailure("Dictator is shutting down")) }
            do {
                try self.setResources(resources)
            } catch {
                return .failure(HarnessFailure(error))
            }
            self.restartWhenIdle(reason: "VM resources changed")
            return .success("Saved. The VM restarts with them once the current reply and background tasks finish.")
        }
        controls.setInternet = { [weak self] enabled in
            guard let self else { return .failure(HarnessFailure("Dictator is shutting down")) }
            do {
                guard try self.setInternet(enabled) else {
                    return .success(false)
                }
            } catch {
                return .failure(HarnessFailure(error))
            }
            self.restartWhenIdle(reason: "internet access changed")
            return .success(true)
        }
        controls.installPackages = { [weak self] packages in self?.installPackages(packages) ?? .failure(HarnessFailure("Dictator is shutting down")) }
        controls.vmServers = { [weak self] in ((try? self?.loadConfig()) ?? HarnessConfig.default).vmServers }
        controls.saveVMServers = { [weak self] servers, retired in self?.saveVMServers(servers, retired: retired) ?? .failure(HarnessFailure("Dictator is shutting down")) }
        controls.miniApps.access = { [weak self] in self?.telegramBot?.miniAppAccess }
        controls.miniApps.consent = TelegramBotServerlessConsent(url: paths.root.appendingPathComponent(TelegramBotServerlessConsent.fileName), journal: journal)
        controls.miniApps.retryPolling = { [weak self] in self?.telegramBot?.retryNow() }
        controls.miniApps.serverlessToken = { [weak self] in self?.vault.values["TGCLOUD_TOKEN"] }
        controls.miniApps.botEnabled = { [weak self] in self?.telegramBot?.status.enabled == true }
        controls.miniApps.pollingVerified = { [weak self] since in self?.telegramBot?.pollingVerified(since: since) ?? false }
        controls.miniApps.pollingHealthy = { [weak self] in
            guard let status = self?.telegramBot?.status, status.enabled, status.error == nil, case .polling = status.state else {
                return false
            }
            return true
        }
        controls.showWindow = { [weak self] section in
            guard let show = self?.onShowWindow else { return false }
            show(section)
            return true
        }
        return controls
    }

    func controlStatus() -> [String: Any] {
        let config = (try? loadConfig()) ?? .default
        var status = statusJSON()
        status["effort"] = config.effort.isEmpty ? "auto" : config.effort
        let efforts = modelEfforts(provider: config.provider, model: config.model)
        status["effort_in_use"] = ModelEffortCatalog.effective(config.effort, efforts: efforts)
        status["effort_levels"] = efforts?.ids ?? []
        status["requests_today"] = requestsToday
        status["daily_limit"] = config.dailyRequestLimit == UsageCounter.unlimited ? "unlimited" as Any : config.dailyRequestLimit
        status["vm"] = ["cpus": config.cpus, "memory_mb": config.memoryMB, "disk_gb": config.diskGB]
        status["telegram_connected"] = isTelegramConnected
        status["integrations"] = integrations.all.filter { integrations.installedAt($0.id) != nil }.map(\.id)
        status["mac_servers"] = macMCP.all.map { ["id": $0.id, "name": $0.name, "enabled": $0.enabled] }
        status["agents"] = agents.visible.map { ["id": $0.id, "name": $0.name] }
        status["automations"] = automations.all.count
        return status
    }

    public var requestsToday: Int {
        return UsageCounter.usedToday(url: paths.usage)
    }

    public func setDailyLimit(_ value: Int) throws {
        guard UsageCounter.isValid(limit: value) else {
            throw HarnessError.invalidArgument("the daily limit must be 0 (unlimited) or between 10 and 100000")
        }
        try changeConfig { $0.dailyRequestLimit = value }
        stateLock.lock()
        let proxy = currentProxy
        stateLock.unlock()
        proxy?.updateDailyLimit(value)
        journal.log("config", "daily request limit \(UsageCounter.describe(limit: value))")
    }

    public func setResources(_ resources: HarnessResources) throws {
        let limits = HarnessResources.limits
        guard (1 ... limits.cpus).contains(resources.cpus) else {
            throw HarnessError.invalidArgument("CPUs must be between 1 and \(limits.cpus)")
        }
        guard (2048 ... limits.memoryMB).contains(resources.memoryMB) else {
            throw HarnessError.invalidArgument("memory must be between 2 GB and \(limits.memoryMB / 1024) GB")
        }
        let current = currentDiskGB
        try changeConfig { config in
            guard resources.diskGB >= max(config.diskGB, current), resources.diskGB <= 512 else {
                throw HarnessError.invalidArgument("the disk can only grow, up to 512 GB")
            }
            config.cpus = resources.cpus
            config.memoryMB = resources.memoryMB
            config.diskGB = resources.diskGB
        }
        journal.log("config", "resources: \(resources.cpus) CPUs, \(resources.memoryMB / 1024) GB memory, \(resources.diskGB) GB disk")
    }

    public func setInternet(_ enabled: Bool) throws -> Bool {
        let changed = try changeConfig { config -> Bool in
            guard config.internet != enabled else {
                return false
            }
            if enabled, config.lockdown {
                throw HarnessError.invalidArgument("Lockdown Mode is on in Telegram, so the VM stays offline")
            }
            config.internet = enabled
            return true
        }
        guard changed else {
            return false
        }
        journal.log("config", "internet in the VM \(enabled ? "on" : "off")")
        return true
    }

    public func setAutoApprove(_ enabled: Bool) throws -> Bool {
        let changed = try changeConfig { config -> Bool in
            guard config.autoApprove != enabled else {
                return false
            }
            if enabled, config.lockdown {
                throw HarnessError.invalidArgument("Lockdown Mode is on in Telegram, so the agent's commands keep asking first")
            }
            config.autoApprove = enabled
            return true
        }
        guard changed else {
            return false
        }
        journal.log("config", "the agent's commands in the VM \(enabled ? "run without asking" : "ask first")")
        return true
    }

    public func setReviewReports(_ enabled: Bool) throws {
        let changed = try changeConfig { config -> Bool in
            guard config.reviewReports != enabled else {
                return false
            }
            config.reviewReports = enabled
            return true
        }
        guard changed else {
            return
        }
        journal.log("config", "a reviewer agent \(enabled ? "checks" : "no longer checks") background task reports")
    }

    public func setPriority(_ enabled: Bool) throws -> Bool {
        let config = try changeConfig { config in
            guard config.provider == "chatgpt" else {
                throw HarnessError.invalidArgument("priority speed is only for the ChatGPT plan")
            }
            config.serviceTier = enabled ? "priority" : ""
            return config
        }
        stateLock.lock()
        let proxy = currentProxy
        stateLock.unlock()
        proxy?.responseOptions = config.responseOptions
        journal.log("config", "priority speed \(enabled ? "on" : "off")")
        return enabled
    }

    public func setSpeed(auto: Bool? = nil, fastModel: String? = nil) throws {
        let config = try changeConfig { config in
            if let auto {
                config.autoSpeed = auto
            }
            if let fastModel {
                config.fastModel = fastModel.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return config
        }
        stateLock.lock()
        let proxy = currentProxy
        stateLock.unlock()
        proxy?.updateModel(config.model, effort: config.effort, lanes: LLMPolicy.lanes(config))
        journal.log("config", "automatic speed \(config.autoSpeed ? "on" : "off"), fast model \(config.fastModel.isEmpty ? "same as main" : config.fastModel)")
    }

    public func changeApprovals(autoApprove: Bool) -> Result<String, HarnessFailure> {
        do {
            let config = try loadConfig()
            guard config.autoApprove != autoApprove else {
                return .success(autoApprove ? "The agent already runs its commands without asking." : "The agent already asks before running commands.")
            }
            if autoApprove, !confirmMacScript(MacConfirmation(script: "auto-approve", title: CoreL10n.tr("harness.Controls.let.the.agent.run.commands.without.asking"), text: CoreL10n.tr("harness.Controls.a.chat.command.asks.to.stop.approvals.for"))) {
                return .failure(HarnessFailure("approvals stay on: it was declined on the Mac"))
            }
            _ = try setAutoApprove(autoApprove)
            restartWhenIdle(reason: "approvals changed")
            return .success("Saved. The agent restarts to apply it once this reply finishes.")
        } catch {
            return .failure(HarnessFailure(error))
        }
    }

    public func saveVMServers(_ servers: [HarnessConfig.VMServer], retired: [String]) -> Result<String, HarnessFailure> {
        do {
            try changeConfig { config in
                config.vmServers = servers
                config.retiredVMServers = Array((config.retiredVMServers.filter { id in !servers.contains { $0.id == id } } + retired).reduce(into: [String]()) { list, id in
                    if !list.contains(id) {
                        list.append(id)
                    }
                }.suffix(50))
            }
            journal.log("config", "VM MCP servers: \(servers.map(\.id).joined(separator: ", "))")
            restartWhenIdle(reason: "VM MCP servers changed")
            return .success("Saved. The agent restarts on its own to load it once this reply and any running background tasks finish; it is back about a minute later.")
        } catch {
            return .failure(HarnessFailure(error))
        }
    }

    public func installPackages(_ packages: ToolboxExtras) -> Result<String, HarnessFailure> {
        var extras = ToolboxExtras.load(from: paths.toolboxExtras)
        let base = HarnessPlugins.toolbox()
        let apt = packages.apt.filter { !extras.apt.contains($0) && !HarnessPlugins.toolboxApt.contains($0) }
        let pip = packages.pip.filter { !extras.pip.contains($0) && !HarnessPlugins.toolboxPip.contains($0) }
        guard !apt.isEmpty || !pip.isEmpty else {
            return .success(HarnessPlugins.isCurrent(resolvedPlugin(id: base.id)!, installed: plugins.installed[base.id]?.signature) ? "Already installed." : "Already queued; it installs on the next restart.")
        }
        extras.apt += apt
        extras.pip += pip
        do {
            try extras.save(to: paths.toolboxExtras)
        } catch {
            return .failure(HarnessFailure(error))
        }
        clearPluginFailures()
        journal.log("plugin", "toolbox packages added: \((apt + pip).joined(separator: ", "))")
        restartWhenIdle(reason: "toolbox packages added")
        return .success("Queued \((apt + pip).joined(separator: ", ")). The VM restarts on its own once this reply and background tasks finish, installs them into its base snapshot (a few minutes), and they stay for every later run.")
    }

    func restartWhenIdle(reason: String, poll: TimeInterval = 2, isIdle: (() -> Bool)? = nil, restart: (() -> Void)? = nil) {
        stateLock.lock()
        if pendingRestart != nil {
            pendingRestart?.append(reason)
            stateLock.unlock()
            return
        }
        pendingRestart = [reason]
        stateLock.unlock()
        let idle = isIdle ?? { [weak self] in
            guard let self else { return true }
            self.stateLock.lock()
            let link = self.currentLink
            self.stateLock.unlock()
            let tasksRunning = self.tasks?.all.contains { $0.status == .running } ?? false
            return (link?.runningCount ?? 0) == 0 && !tasksRunning
        }
        let perform = restart ?? { [weak self] in
            guard let self else { return }
            self.notify(self.onRestartRequested)
        }
        Thread.detachNewThread { [weak self] in
            var quiet = 0
            Thread.sleep(forTimeInterval: poll)
            while true {
                quiet = autoreleasepool { idle() } ? quiet + 1 : 0
                if quiet >= 2 {
                    break
                }
                Thread.sleep(forTimeInterval: poll)
            }
            guard let self else { return }
            self.stateLock.lock()
            let reasons = self.pendingRestart ?? [reason]
            self.pendingRestart = nil
            self.stateLock.unlock()
            self.journal.log("config", "restarting the agent: \(Array(Set(reasons)).sorted().joined(separator: ", "))")
            perform()
        }
    }

    public func requestRestart() -> String {
        journal.log("config", "restart requested from chat")
        notify(onRestartRequested)
        return "Restarting the agent; it is back in about a minute."
    }

    public func vmSettings() -> [String: Any] {
        let config = (try? loadConfig()) ?? .default
        let limits = HarnessResources.limits
        return ["cpus": config.cpus, "memory_gb": Int(config.memoryMB / 1024), "disk_gb": Int(config.diskGB), "internet": config.internet, "max_cpus": limits.cpus, "max_memory_gb": Int(limits.memoryMB / 1024)]
    }

    public func changeVM(cpus: Int?, memoryGB: Int?, internet: Bool?) -> Result<String, HarnessFailure> {
        do {
            let config = try loadConfig()
            if internet == true, !config.internet, !confirmMacScript(MacConfirmation(script: "vm-internet", title: CoreL10n.tr("harness.Controls.turn.on.internet.in.the.vm"), text: CoreL10n.tr("harness.Controls.a.chat.command.asks.to.give.the.agent"))) {
                return .failure(HarnessFailure("internet stays off: it was declined on the Mac"))
            }
            var changed = false
            var resources = HarnessResources(config)
            if let cpus {
                resources.cpus = cpus
            }
            if let memoryGB {
                resources.memoryMB = UInt64(max(0, min(memoryGB, 1 << 20))) * 1024
            }
            if resources != HarnessResources(config) {
                try setResources(resources)
                changed = true
            }
            if let internet, try setInternet(internet) {
                changed = true
            }
            guard changed else {
                return .success("Nothing to change.")
            }
            notify(onRestartRequested)
            return .success("Saved. The VM restarts to apply it; the agent is back in about a minute.")
        } catch {
            return .failure(HarnessFailure(error))
        }
    }

    public var currentDiskGB: UInt64 {
        let size = ((try? FileManager.default.attributesOfItem(atPath: paths.disk.path))?[.size] as? NSNumber)?.uint64Value ?? 0
        return size / (1024 * 1024 * 1024)
    }

    public var diskUsedGB: Double {
        let values = try? paths.disk.resourceValues(forKeys: [.totalFileAllocatedSizeKey])
        return Double(values?.totalFileAllocatedSize ?? 0) / Double(1024 * 1024 * 1024)
    }

    func growDisk(toGB sizeGB: UInt64) throws {
        guard FileManager.default.fileExists(atPath: paths.disk.path) else {
            return
        }
        let target = sizeGB * 1024 * 1024 * 1024
        let handle = try FileHandle(forWritingTo: paths.disk)
        defer { try? handle.close() }
        let current = try handle.seekToEnd()
        if current < target {
            try handle.truncate(atOffset: target)
            journal.log("config", "disk grown to \(sizeGB) GB; the VM expands its file system on boot")
        }
    }

    func checkGuestDisk(_ message: String) {
        guard message.contains("[Errno 5]") || message.localizedCaseInsensitiveContains("Input/output error") else {
            return
        }
        stateLock.lock()
        let first = !diskFailureReported && currentMachine != nil
        if first {
            diskFailureReported = true
        }
        stateLock.unlock()
        guard first else {
            return
        }
        journal.log("vm", "the VM disk returned I/O errors; restarting the VM")
        incidents.report(CoreL10n.tr("notice.the.agent.s.disk.hit.an.error"), CoreL10n.tr("notice.the.vm.disk.returned.i.o.errors.dictator.restarted.the")) //TODOLANG
        notify(onUnresponsive)
    }
}
