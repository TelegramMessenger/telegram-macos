import Foundation
import Security

extension Harness {
    static func keepingAwake<T>(_ reason: String, _ completion: @escaping (T) -> Void) -> (T) -> Void {
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: reason)
        return { result in
            ProcessInfo.processInfo.endActivity(activity)
            completion(result)
        }
    }

    public func provision(force: Bool, attempt: Int = 1, completion: @escaping (Result<Void, Error>) -> Void) {
        let completion = attempt == 1 ? Harness.keepingAwake("Setting up the agent's computer", completion) : completion
        if attempt == 1 {
            setupNetworkProblem = nil
        }
        if isMovingStorage {
            journal.log("storage", "not setting up: the VM is being moved")
            completion(.failure(HarnessFailure(Harness.movingText)))
            return
        }
        if let problem = paths.storageProblem {
            journal.log("storage", problem)
            setPhase(.failed, paths.localizedStorageProblem ?? problem)
            completion(.failure(HarnessFailure(CoreL10n.Message(english: problem, localized: paths.localizedStorageProblem ?? problem))))
            return
        }
        let config: HarnessConfig
        do {
            config = try loadConfig()
        } catch {
            setPhase(.failed, HarnessMessage.text(error))
            completion(.failure(error))
            return
        }
        if paths.isProvisioned && !force && attempt == 1 {
            journal.log("provision", "already provisioned; pass --force to rebuild")
            completion(.success(()))
            return
        }
        if let problem = Harness.setupSpaceProblem(freeBytes: Harness.freeBytes(at: paths.storageRoot)) {
            let english = Harness.setupSpaceProblem(freeBytes: Harness.freeBytes(at: paths.storageRoot), language: "en") ?? problem
            journal.log("provision", english)
            setPhase(.failed, problem)
            completion(.failure(HarnessFailure(CoreL10n.Message(english: english, localized: problem))))
            return
        }
        let defaults = setupDefaults()
        setPhase(.provisioning, CoreL10n.tr("setup.downloadDebian"))
        startSetup(plugins: defaults.map(\.id))
        if attempt > 1 {
            updateSetup { $0.begin(.download, CoreL10n.tr("setup.retry", CoreL10n.argument(attempt), CoreL10n.argument(Harness.provisionAttempts))) } //TODOLANG
        } else {
            updateSetup { $0.begin(.download, CoreL10n.tr("setup.checkImage")) } //TODOLANG
        }
        var images = ImageStore(paths: paths, journal: journal)
        images.onDownloadProgress = { [weak self] received, total in
            self?.updateSetup { $0.downloaded(received, of: total) }
        }
        images.onStage = { [weak self] stage in
            switch stage {
            case .cached:
                self?.updateSetup { $0.finish(.download, CoreL10n.tr("setup.cachedImage")) } //TODOLANG
            case .downloading:
                self?.updateSetup { $0.begin(.download, CoreL10n.tr("setup.startDownload")) } //TODOLANG
            case .extracting:
                self?.setDetail(CoreL10n.tr("setup.unpackDisk")) //TODOLANG
                self?.updateSetup {
                    $0.finish(.download)
                    $0.begin(.unpack, CoreL10n.tr("setup.decompress")) //TODOLANG
                }
            }
        }
        let prepared = images
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try prepared.prepareWorkingDisk(sizeGB: config.diskGB)
                self?.setDetail(CoreL10n.tr("setup.installPackages"))
                self?.updateSetup { $0.finish(.unpack) }
                let hermes = self?.hermesReleases.latest()
                if let hermes {
                    self?.journal.log("provision", "Hermes \(hermes.tag)\(hermes.commit.map { " (\($0.prefix(12)))" } ?? "") from its release installer")
                }
                try prepared.makeSeed(userData: GuestScripts.userData(config: config, hermes: hermes), metaData: GuestScripts.metaData(instanceId: "hermes-\(UUID().uuidString.lowercased())"))
                DispatchQueue.main.async {
                    self?.bootProvisioning(config: config, defaults: defaults, attempt: attempt, completion: completion)
                }
            } catch {
                DispatchQueue.main.async {
                    self?.setPhase(.failed, HarnessMessage.text(error))
                    completion(.failure(error))
                }
            }
        }
    }

    func setupDefaults() -> [HarnessPlugin] {
        return HarnessPlugins.defaults.compactMap { id in
            guard let plugin = resolvedPlugin(id: id), !pluginFailureSkips(HarnessPlugins.signature(plugin)) else {
                return nil
            }
            return plugin
        }
    }

    private func bootProvisioning(config: HarnessConfig, defaults: [HarnessPlugin], attempt: Int, completion: @escaping (Result<Void, Error>) -> Void) {
        var created: HarnessVirtualMachine?
        var watching: DispatchSourceTimer?
        var limit: DispatchWorkItem?
        do {
            try? FileManager.default.removeItem(at: paths.efiVariables)
            try? FileManager.default.removeItem(at: paths.machineIdentifier)

            let proxy = ProxyServer(config: config, llmKey: nil, agentAPIKey: Harness.randomKey(), journal: journal, usageURL: nil)
            if !defaults.isEmpty {
                proxy.maintenanceScript = HarnessPlugins.setupScript(together: defaults)
            }
            var installedDefaults = Set<String>()
            var outcome: String?
            var lastEvent = ProcessInfo.processInfo.systemUptime
            var heardFromGuest = false
            var stalled = false
            var networkBlocked = false
            var networkFailures: [SetupNetwork.Failure] = []
            let eventLock = NSLock()
            proxy.onGuestEvent = { [weak self] line in
                eventLock.lock()
                lastEvent = ProcessInfo.processInfo.systemUptime
                heardFromGuest = true
                if line.hasPrefix(GuestScripts.provisionSucceeded) || line.hasPrefix(GuestScripts.provisionFailed) {
                    outcome = line
                }
                if line.hasPrefix(SetupNetwork.guestPrefix), let failure = SetupNetwork.failure(fromLine: line), !networkFailures.contains(where: { $0.host == failure.host }) {
                    networkFailures.append(failure)
                }
                if let plugin = defaults.first(where: { line == "plugin \($0.id): installed" }) {
                    installedDefaults.insert(plugin.id)
                }
                eventLock.unlock()
                self?.updateSetup { $0.apply(guestLine: line) }
                if line.hasPrefix(SetupNetwork.guestPrefix) {
                    self?.journal.log("provision", "the VM couldn't reach \(String(line.dropFirst(SetupNetwork.guestPrefix.count)))")
                } else if line.hasPrefix("provision: ") {
                    self?.setDetail(String(line.dropFirst("provision: ".count)))
                }
            }
            let machine = HarnessVirtualMachine(paths: paths, config: HarnessResources.setup(config, plugins: defaults), mode: .provision, proxy: proxy, journal: journal)
            self.machine = machine
            created = machine
            let timeout = DispatchWorkItem { [weak self] in
                self?.journal.log("provision", "timed out after 60 minutes")
                machine.stop(graceful: false)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3600, execute: timeout)
            limit = timeout
            let watchdog = DispatchSource.makeTimerSource(queue: .main)
            watchdog.schedule(deadline: .now() + 30, repeating: 30)
            watchdog.setEventHandler { [weak self] in
                eventLock.lock()
                let silent = ProcessInfo.processInfo.systemUptime - lastEvent
                let heard = heardFromGuest
                eventLock.unlock()
                if !heard, !networkBlocked, !stalled, silent > Harness.provisionNetworkGrace, let self, Harness.blocksPackages(SetupNetwork.failures(inConsole: Harness.consoleTail(self.paths.console))) {
                    networkBlocked = true
                    self.journal.log("provision", "the VM can't reach the Debian package servers and hasn't reported for \(Int(silent))s; stopping instead of waiting")
                    machine.stop(graceful: false)
                    return
                }
                guard silent > Harness.provisionStallTimeout, !stalled else { return }
                stalled = true
                self?.journal.log("provision", "no progress from the guest for \(Int(silent))s; stopping attempt \(attempt)")
                machine.stop(graceful: false)
            }
            watchdog.resume()
            watching = watchdog
            machine.onStop = { [weak self] error in
                guard let self else { return }
                timeout.cancel()
                watchdog.cancel()
                self.machine = nil
                eventLock.lock()
                let reported = networkFailures
                eventLock.unlock()
                let consoleFailures = outcome == nil ? SetupNetwork.failures(inConsole: Harness.consoleTail(self.paths.console)) : []
                let failures = reported + consoleFailures.filter { failure in !reported.contains { $0.host == failure.host } }
                if error == nil, Harness.retriesSetup(stalled: stalled, outcome: outcome, networkBlocked: !failures.isEmpty, attempt: attempt) {
                    self.journal.log("provision", "\(outcome.map { "the guest reported \($0); " } ?? "")retrying (attempt \(attempt + 1) of \(Harness.provisionAttempts))")
                    self.provision(force: true, attempt: attempt + 1, completion: completion)
                    return
                }
                let result: Result<Void, Error>
                if let error {
                    result = .failure(error)
                } else if !failures.isEmpty, outcome?.hasPrefix(GuestScripts.provisionSucceeded) != true {
                    let vpn = SetupNetwork.currentVPN()
                    let message = CoreL10n.Message(english: SetupNetwork.message(failures, vpn: vpn, guest: true, language: "en"), localized: SetupNetwork.message(failures, vpn: vpn, guest: true))
                    self.journal.log("provision", "\(outcome ?? "no result from the guest"); \(failures.map { "\($0.host) \($0.kind.rawValue)" }.joined(separator: ", "))")
                    self.setupNetworkProblem = message.english
                    result = .failure(HarnessFailure(message))
                } else if let outcome, outcome.hasPrefix(GuestScripts.provisionSucceeded) {
                    do {
                        try Harness.replace(self.paths.baseDisk, with: self.paths.disk)
                        try? FileManager.default.removeItem(at: self.paths.plugins)
                        eventLock.lock()
                        let installed = defaults.filter { installedDefaults.contains($0.id) }
                        eventLock.unlock()
                        if !installed.isEmpty {
                            var store = PluginStore()
                            for plugin in installed {
                                store.installed[plugin.id] = PluginStore.Record(version: plugin.version, installedAt: Date(), signature: HarnessPlugins.signature(plugin))
                            }
                            try? store.save(to: self.paths.plugins)
                        }
                        try JSONSerialization.data(withJSONObject: ["version": GuestScripts.imageVersion]).write(to: self.paths.imageInfo)
                        let pending = defaults.filter { !installedDefaults.contains($0.id) }.map(\.name)
                        self.journal.log("provision", "done; base snapshot saved\(installed.isEmpty ? "" : " with \(ListFormatter.localizedString(byJoining: installed.map(\.name)))")\(pending.isEmpty ? "" : "; \(ListFormatter.localizedString(byJoining: pending)) install before the agent starts")")
                        result = .success(())
                    } catch {
                        result = .failure(error)
                    }
                } else {
                    result = .failure(HarnessError.provisioning(outcome ?? "the guest stopped without reporting a result; see \(self.paths.console.path)"))
                }
                switch result {
                case .success:
                    self.setPhase(self.idlePhase)
                case let .failure(error):
                    self.setPhase(.failed, HarnessMessage.text(error))
                }
                completion(result)
            }
            installSignalHandlers()
            journal.log("provision", "booting Debian to install the agent\(defaults.isEmpty ? "" : " with \(ListFormatter.localizedString(byJoining: defaults.map(\.name)))") on \(HarnessResources.setup(config, plugins: defaults).cpus) CPUs; this takes several minutes")
            try machine.start()
            updateSetup {
                $0.finish(.unpack)
                $0.begin(.boot, CoreL10n.tr("setup.bootDebian")) //TODOLANG
            }
        } catch {
            watching?.cancel()
            limit?.cancel()
            abandonUnstarted(created)
            setPhase(.failed, HarnessMessage.text(error))
            completion(.failure(error))
        }
    }

    public func run(fresh: Bool, completion: @escaping (Result<Void, Error>) -> Void) {
        if isMovingStorage {
            journal.log("storage", "not starting: the VM is being moved")
            completion(.failure(HarnessFailure(Harness.movingText)))
            return
        }
        if let problem = paths.storageProblem {
            journal.log("storage", problem)
            setPhase(.failed, paths.localizedStorageProblem ?? problem)
            completion(.failure(HarnessFailure(CoreL10n.Message(english: problem, localized: paths.localizedStorageProblem ?? problem))))
            return
        }
        recoverInterruptedUpdate()
        settleUpdateRestorePoint(realTurn: false)
        settleDiskCopies()
        let pending = machine == nil ? pendingDefaultPlugins() : []
        if pending.count > 1, !defaultBatchFailed {
            journal.log("plugin", "installing \(ListFormatter.localizedString(byJoining: pending.map(\.name))) together before the VM starts")
            install(together: pending) { [weak self] result in
                guard let self else { return }
                if Harness.endsStart(after: result) {
                    self.journal.log("vm", "not starting: the VM was stopped while plugins installed")
                    completion(.success(()))
                    return
                }
                if case .failure = result {
                    self.defaultBatchFailed = true
                    self.journal.log("plugin", "installing them one at a time instead")
                }
                self.run(fresh: fresh, completion: completion)
            }
            return
        }
        if let plugin = pending.first {
            if plugin.id == HarnessPlugins.toolboxId {
                journal.log("plugin", plugins.isInstalled(plugin.id) ? "toolbox packages changed; updating the VM before it starts" : "installing the toolbox before the VM starts")
            } else {
                journal.log("plugin", plugins.isInstalled(plugin.id) ? "\(plugin.name) changed; updating it before the VM starts" : "installing \(plugin.name) before the VM starts; it comes with every setup")
            }
            install(plugin: plugin) { [weak self] result in
                guard let self else { return }
                if Harness.endsStart(after: result) {
                    self.journal.log("vm", "not starting: the VM was stopped while \(plugin.name) installed")
                    completion(.success(()))
                    return
                }
                if case .failure = result {
                    self.recordPluginFailure(HarnessPlugins.signature(plugin))
                }
                self.run(fresh: fresh, completion: completion)
            }
            return
        }
        let diskPending = machine == nil && !fresh && FileManager.default.fileExists(atPath: paths.disk.path) ? pendingDiskPlugins.due.compactMap(resolvedPlugin) : []
        if !diskPending.isEmpty {
            let names = ListFormatter.localizedString(byJoining: diskPending.map(\.name))
            journal.log("plugin", "adding \(names) to the agent's current disk before it starts")
            setPhase(.installingPlugin, CoreL10n.tr("setup.addPlugins", CoreL10n.argument(names))) //TODOLANG
            clearPluginInstallCancel()
            let finish = Harness.keepingAwake("Adding plugins to the agent's disk") { [weak self] (result: Result<Void, Error>) in
                guard let self else { return }
                self.setPhase(self.idlePhase)
                if Harness.endsStart(after: result) {
                    self.journal.log("vm", "not starting: the VM was stopped while plugins were added to its disk")
                    completion(.success(()))
                    return
                }
                self.boot(fresh: fresh, completion: completion)
            }
            maintain(targets: [paths.disk], plugins: diskPending, completion: finish)
            return
        }
        boot(fresh: fresh, completion: completion)
    }

    func pendingDefaultPlugins() -> [HarnessPlugin] {
        guard paths.isProvisioned, paths.imageVersion >= GuestScripts.imageVersion else {
            return []
        }
        let store = plugins
        return HarnessPlugins.defaults.compactMap { id in
            guard let plugin = resolvedPlugin(id: id) else {
                return nil
            }
            let signature = HarnessPlugins.signature(plugin)
            return !pluginFailureSkips(signature) && !HarnessPlugins.isCurrent(plugin, installed: store.installed[id]?.signature) ? plugin : nil
        }
    }

    func resolvedPlugin(id: String) -> HarnessPlugin? {
        if id == HarnessPlugins.toolboxId {
            return HarnessPlugins.toolbox(extras: ToolboxExtras.load(from: paths.toolboxExtras))
        }
        return HarnessPlugins.plugin(id: id)
    }

    private func boot(fresh: Bool, completion: @escaping (Result<Void, Error>) -> Void) {
        var created: HarnessVirtualMachine?
        var restoreMarker: (() -> Void)?
        do {
            guard machine == nil else { throw HarnessError.invalidArgument("the VM is already running") }
            guard paths.isProvisioned else { throw HarnessError.notProvisioned }
            var config = try loadConfig()
            config.memoryMB = max(config.memoryMB, plugins.minimumMemoryMB)
            try growDisk(toGB: config.diskGB)
            let llmKey: String
            if config.llmProvider?.isLocal == true || (config.llmProvider?.isCustom == true && config.customEndpoint(config.provider)?.hasKey == false) {
                llmKey = LLMProvider.localKey
            } else if config.llmProvider?.signIn == true {
                guard chatGPT.isSignedIn else {
                    throw HarnessError.invalidArgument("not signed in to ChatGPT; sign in with /login chatgpt or in Dictator → Model")
                }
                llmKey = "chatgpt"
            } else {
                guard let key = providerKey(config.provider) else {
                    throw HarnessError.missingSecret(.llm)
                }
                llmKey = key
            }
            try startControl()
            let marker = try? String(contentsOf: paths.runningMarker, encoding: .utf8)
            let recovery = Harness.recovery(marker: marker)
            let failedBoots = recovery == .keepDisk ? Harness.failedBoots(marker) : 0
            if recovery == .keepDisk && !fresh {
                journal.log("run", "the last run did not stop cleanly; keeping the agent's disk, memory and plugins")
            }
            if recovery == .cleanSnapshot && !fresh && Harness.bootedKeptDisk(marker) && FileManager.default.fileExists(atPath: paths.disk.path) {
                _ = Harness.keepAsResetCopy(paths)
                journal.log("run", "the last boot never got ready; starting from the clean snapshot (the old disk is kept at \(paths.diskBackup.lastPathComponent) for a week)")
            }
            let resetsDisk = fresh || recovery == .cleanSnapshot || !FileManager.default.fileExists(atPath: paths.disk.path)
            if resetsDisk {
                try resetDisk()
                try FileManager.default.copyItem(at: paths.baseDisk, to: paths.disk)
                pendingDiskPlugins.clear()
                journal.log("run", "started from a clean snapshot")
            }
            setPhase(.starting, CoreL10n.tr("setup.bootVM"))
            let agentAPIKey = Harness.randomKey()
            let macPermissionsURL = paths.macPermissions
            let macScripts = MacScriptBroker(permissions: { try? MacPermissions.load(from: macPermissionsURL) }, journal: journal) { [weak self] confirmation in
                self?.confirmMacScript(confirmation) ?? false
            }
            let proxy = ProxyServer(config: config, llmKey: llmKey, agentAPIKey: agentAPIKey, journal: journal, usageURL: paths.usage, broker: broker, macScripts: macScripts, secrets: vault, tasks: tasks, widgets: WidgetLibrary(directory: paths.widgets), widgetRunner: widgetRunner, uploads: uploads, automations: automations, agents: agents, integrations: integrations, missions: missions, timers: timers, appHooks: appHooks, groups: groups)
            proxy.maintenanceScript = HarnessPlugins.bootScript(internet: config.internet, whisper: plugins.isInstalled("whisper"), desktop: plugins.isInstalled(HarnessPlugins.desktopId))
            proxy.serverless = makeServerlessProxy()
            proxy.onGuestEvent = { [weak self] line in
                self?.handleGuestHealth(line)
            }
            proxy.tools.lockdown = { [weak self] in
                self?.isLockdown ?? false
            }
            proxy.macMCP = macMCP
            proxy.localModel = localModel
            proxy.modelEfforts = { [weak self] provider, model in
                self?.modelEfforts(provider: provider, model: model) ?? ModelEffortCatalog.table(provider: provider, model: model)
            }
            proxy.chatGPT = chatGPT
            proxy.webSocketsEnabled = { [weak self] in
                (try? self?.loadConfig())??.chatGPTWebSocket ?? true
            }
            proxy.keepChatGPTWarm { [weak broker] in
                broker?.isAppConnected ?? false
            }
            proxy.openURL = { url in
                guard url.scheme == "https" else { return }
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                process.arguments = [url.absoluteString]
                try? process.run()
            }
            proxy.tools.register("harness", HarnessToolHandler(controls: controls(), journal: journal))
            proxy.tools.register("gmail", GmailToolHandler(account: gmail, api: GmailAPI(account: gmail), journal: journal) { [weak self] confirmation in
                self?.confirmMacScript(confirmation) ?? false
            })
            proxy.tools.register("phone", PhoneToolHandler(calls: phoneCalls) { [weak self] confirmation in
                self?.confirmMacScript(confirmation) ?? false
            })
            proxy.gmailConnector = GmailConnector(isConfigured: { [weak self] in self?.gmail.isConfigured ?? false }, isSignedIn: { [weak self] in self?.gmail.isSignedIn ?? false }, signIn: { [weak self] in self?.signInGmailInBackground() })
            proxy.loops = loops
            proxy.tools.register("memory", MemoryToolHandler(memory: memory, deep: deepMemory) { [weak self] in
                self?.reviewMemory() ?? .failure(HarnessFailure("the agent isn't running"))
            })
            let machine = HarnessVirtualMachine(paths: paths, config: config, mode: .run, proxy: proxy, journal: journal, display: plugins.isInstalled(HarnessPlugins.desktopId))
            self.machine = machine
            created = machine
            let sessions = AgentSessions(url: paths.sessions, generation: GuestFiles.generation(config: config))
            if sessions.wasReset {
                journal.log("agent", "the agent's instructions or tools changed; chats start new sessions")
            }
            let link = AgentLink(apiKey: agentAPIKey, sessions: sessions, journal: journal) { [weak machine] in
                guard let machine else { throw AgentLinkError.notConnected }
                return try machine.connectToGuest(port: GuestScripts.agentPort)
            }
            proxy.onToolResults = { [weak link] items in
                link?.deliverToolIO(items)
            }
            let guardian = injectionGuard
            guardian.log = { [weak self] line in
                self?.journal.log("guard", line)
            }
            guardian.ask = { [weak self] approval in
                guard let self else { return false }
                if let remembered = self.rememberedAnswer(approval.confirmation) {
                    return remembered
                }
                if let session = approval.session, let handled = self.telegramBot?.askInPlace(session: session, title: approval.title, text: approval.text) {
                    return handled
                }
                switch self.broker.approve(title: approval.title, text: approval.text, account: approval.chat) {
                case .allowed:
                    return true
                case .declined:
                    return false
                case .unanswered:
                    return nil
                case .unavailable:
                    return self.confirmMacScript(approval.confirmation)
                }
            }
            guardian.maintenanceHosts = { [weak self] in
                guard let self else { return [] }
                self.stateLock.lock()
                defer { self.stateLock.unlock() }
                return self.updateRunning ? AgentUpdater.hosts : []
            }
            guardian.publiclyKnown = { [weak proxy] url in
                guard let web = proxy?.tools.handler("web") as? WebToolHandler else { return false }
                return web.indexed(url)
            }
            proxy.tools.guardian = guardian
            proxy.tools.attribute = { [weak self, weak link] tool in
                guard let self, let link, let tasks = self.tasks else { return ActiveCaller() }
                return tasks.caller(link, tool: tool)
            }
            proxy.tools.running = { [weak self, weak link] in
                guard let self, let link, let tasks = self.tasks else { return [] }
                return tasks.runningSessions(link)
            }
            proxy.tools.deliver = { [weak self] key in
                self?.tasks?.deliveryChat(forSession: key) ?? key
            }
            proxy.tools.chatForAgentSession = { [weak self, weak link] id in
                guard let key = link?.chat(forAgentSession: id) else { return nil }
                return self?.tasks?.guardSession(forRunKey: key) ?? key
            }
            proxy.tools.learnAgentSession = { [weak link] id, known in
                link?.alias(agentSession: id, like: known)
            }
            link.toolStarted = { [weak self, weak link, weak guardian] key, tool, id in
                guard let self, let link, let guardian, !guardian.builtinStarted(tool: tool, id: id) else { return }
                self.guardLooksOff(link: link, key: key, tool: tool)
            }
            link.onUserText = { chat, text in
                guardian.noteUser(chat, text: text)
            }
            link.onReset = { chat in
                guardian.reset(chat)
            }
            link.outsideRecently = { [weak guardian] in
                guardian?.outsideRecently() ?? false
            }
            link.onHandOff = { parent, child in
                guardian.inherit(from: parent, to: child)
            }
            let integrity = self.integrity
            integrity.log = { [weak self] line in
                self?.journal.log("guard", line)
            }
            integrity.exec = { [weak self] mode, input in
                guard let self else { return .failure(HarnessFailure("Dictator is shutting down")) }
                return self.runIntegrity(mode, input: input)
            }
            integrity.watched = { [weak guardian] key in
                guardian?.watched(key) ?? false
            }
            integrity.sessionFor = { [weak self] key in
                self?.tasks?.guardSession(forRunKey: key) ?? key
            }
            integrity.linger = { [weak guardian] session in
                guardian?.linger(session) ?? 0
            }
            integrity.notify = { [weak self, weak link] notice in
                guard let self else { return nil }
                return self.integrityNotice(notice, link: link)
            }
            integrity.notifyPrograms = { [weak self] found in
                self?.integrityPrograms(found)
            }
            proxy.guardianRunner = guardianRunner
            guardian.integrityBroken = { [weak integrity] in
                integrity?.isBroken ?? true
            }
            guardian.onWatch = { [weak integrity] key in
                integrity?.becameWatched(key)
            }
            guardian.onPersist = { [weak integrity] session, call in
                integrity?.notePersist(session, call: call)
            }
            guardian.onPersistDone = { [weak integrity] session, kind in
                integrity?.persistDone(session: session, kind: kind)
            }
            link.onTurnBegan = { [weak self, weak integrity, weak guardian] key in
                let session = self?.tasks?.guardSession(forRunKey: key) ?? key
                guardian?.turnBegan(session)
                integrity?.began(key)
            }
            link.onTurnEnded = { [weak self, weak integrity, weak guardian] key in
                let session = self?.tasks?.guardSession(forRunKey: key) ?? key
                let window = guardian?.turnEnded(session)
                integrity?.ended(key, window: window)
            }
            link.toolEnded = { [weak integrity] _, _, id in
                integrity?.persistDone(callId: id)
            }
            integrity.helpers = { [weak self] in
                ((try? self?.loadConfig())?.vmServers ?? []).map { [$0.command] + $0.args }
            }
            guardian.windowsURL = paths.root.appendingPathComponent("guard-windows.json")
            let runner = guardianRunner
            integrity.onGatewayBlocked = { [weak self] in
                _ = try? self?.changeConfig { config in
                    config.gatewayBlocked = true
                    return config
                }
            }
            integrity.onClean = { [weak self, weak runner] count in
                guard let runner else { return }
                DispatchQueue.global(qos: .utility).async {
                    if case let .failure(message) = runner.notify(event: "clean", params: ["count": count], timeout: 10) {
                        self?.journal.log("guard", "the guardian didn't take the clean-turn count \(count): \(message)")
                    }
                }
            }
            guardian.onWindow = { [weak self, weak runner, weak integrity] window, open in
                guard let runner else { return }
                let delay = open ? 0 : max(0, (window.end ?? Date()).timeIntervalSinceNow)
                let send = {
                    if case let .failure(message) = runner.notify(event: "window", params: ["id": window.id, "open": open], timeout: 10) {
                        self?.journal.log("guard", "the guardian didn't take window \(window.id) (\(open ? "open" : "close")): \(message)")
                        if open {
                            integrity?.markBroken(window.session, because: "the guardian didn't acknowledge window \(window.id)")
                        }
                    }
                }
                if open {
                    send()
                } else {
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: send)
                }
            }
            ToolProgress.sink = { [weak link] tools, update in
                link?.reportToolProgress(tools, update)
            }
            let recipes = self.recipes!
            let learning = self.toolLearning!
            proxy.onCompletionRequest = { body in
                DispatchQueue.global(qos: .utility).async {
                    recipes.note(body: body)
                    learning.note(body: body)
                }
            }
            proxy.tools.onCall = { service, tool, seconds, reply in
                learning.observe(service: service, tool: tool, seconds: seconds, ok: reply.body["ok"] as? Bool != false)
            }
            link.recipeHint = { chat, text in
                learning.hint(for: text, chat: chat)
            }
            link.onAnswered = { chat, text in
                learning.finish(chat: chat, request: text)
                recipes.learn(chat: chat, request: text)
            }
            let memory = self.memory!
            memory.index?.embedder = config.embedder(key: llmKey)
            memory.warmIndex()
            link.memoryCard = { memory.card() }
            link.plainChatNames = { [weak broker] in
                broker?.appLacksChatLinks ?? false
            }
            link.pluginsCard = { [weak integrations = self.integrations] in
                guard let integrations else { return [] }
                return integrations.all.filter { integrations.installedAt($0.id) != nil }.map { (id: $0.id, name: $0.name, summary: $0.summary) }
            }
            let deep = self.deepMemory!
            let appUsage = self.appUsage!
            link.memoryContext = { chat, text, newSession, quick in
                memory.context(for: text, chat: chat, includeMemories: !newSession, deep: deep.isActive ? { deep.contextLines(for: $0) } : nil, deepWait: deep.contextWait, quick: quick)
            }
            link.memoryLost = { chat in
                memory.forgetShown(chat: chat)
            }
            link.onTurn = { [weak self] chat, user, reply in
                self?.settleUpdateRestorePoint(realTurn: true)
                memory.record(chat: chat, user: user, reply: reply)
                deep.scheduleSync(memory: memory, usage: appUsage)
            }
            stateLock.lock()
            currentLink = link
            currentMachine = machine
            currentProxy = proxy
            diskFailureReported = false
            stateLock.unlock()
            machine.onStop = { [weak self, weak machine] error in
                guard let self else { return }
                self.widgetRunner.disconnect(because: "the agent's VM stopped while running this")
                self.stateLock.lock()
                let stopped = self.currentProxy
                self.currentLink = nil
                self.currentMachine = nil
                self.currentProxy = nil
                self.stateLock.unlock()
                stopped?.chatGPTSockets.closeAll()
                self.machine = nil
                if error == nil, machine?.wasForced == false {
                    try? FileManager.default.removeItem(at: self.paths.runningMarker)
                }
                if machine?.neverStarted == true {
                    restoreMarker?()
                }
                let after = Harness.phaseAfterStop(error: error, failure: machine?.stopFailure, idle: self.idlePhase)
                self.setPhase(after.phase, after.detail)
                completion(error.map { .failure($0) } ?? .success(()))
            }
            installSignalHandlers()
            journal.log("run", "model \(config.model) via \(config.llmBaseURL); Ctrl-C stops the VM")
            let keptDisk = !(fresh || recovery == .cleanSnapshot)
            FileManager.default.createFile(atPath: paths.runningMarker.path, contents: Data(Harness.bootingMarker(failed: failedBoots, keptDisk: keptDisk).utf8))
            let previousMarker = resetsDisk ? nil : marker
            restoreMarker = { [paths] in
                if let previousMarker {
                    try? Data(previousMarker.utf8).write(to: paths.runningMarker)
                } else {
                    try? FileManager.default.removeItem(at: paths.runningMarker)
                }
            }
            integrity.forgetBaseline()
            try machine.start()
            DispatchQueue.global().async { [weak self, journal] in
                let ready = link.waitUntilReady(timeout: 180)
                guard let self, self.isCurrent(link) else { return }
                if ready {
                    self.noteBootReady()
                    if (try? self.loadConfig())?.gatewayBlocked == true {
                        _ = try? self.changeConfig { config in
                            config.gatewayBlocked = false
                            return config
                        }
                    }
                    link.sweepSessions(where: TelegramBotRunner.isSingleUse)
                    try? Data(Harness.readyMarker.utf8).write(to: self.paths.runningMarker)
                    journal.log("agent", "the agent is ready; open the AI Assistant in Telegram")
                    if self.phase == .starting {
                        self.setPhase(.ready)
                    }
                    self.tasks.resumeInterrupted()
                    self.installDefaultIntegrations()
                    let replaying = Set(self.pending.all.map(\.chat))
                    self.replayPending(after: 0)
                    self.goals.resumeAll(skipping: replaying)
                    self.checkAgentAfterBoot(link)
                    self.reclaimMemoryWhileIdle(link)
                    self.watch(link)
                } else if (try? self.loadConfig())?.gatewayBlocked == true {
                    try? Data(Harness.gatewayBlockedMarker.utf8).write(to: self.paths.runningMarker)
                    journal.log("agent", "the agent's gateway stays off after the integrity check; the VM keeps its disk and keeps running so the agent can be reinstalled from Updates")
                    self.setPhase(.failed, CoreL10n.tr("agentUpdate.gateway.blocked"))
                } else {
                    self.bootTimedOut(machine)
                }
            }
        } catch {
            abandonUnstarted(created)
            restoreMarker?()
            setPhase(.failed, HarnessMessage.text(error))
            completion(.failure(error))
        }
    }

    func abandonUnstarted(_ machine: HarnessVirtualMachine?) {
        guard let machine, self.machine === machine else {
            return
        }
        stateLock.lock()
        var abandoned: ProxyServer?
        if currentMachine === machine {
            abandoned = currentProxy
            currentLink = nil
            currentMachine = nil
            currentProxy = nil
        }
        stateLock.unlock()
        abandoned?.chatGPTSockets.closeAll()
        self.machine = nil
    }

    public func reviewMemory() -> Result<Int, HarnessFailure> {
        stateLock.lock()
        let link = currentLink
        guard !reviewingMemory else {
            stateLock.unlock()
            return .failure(HarnessFailure("a memory review is already running"))
        }
        reviewingMemory = true
        stateLock.unlock()
        defer {
            stateLock.lock()
            reviewingMemory = false
            stateLock.unlock()
        }
        guard let link, link.isReady else {
            return .failure(HarnessFailure("the agent isn't running"))
        }
        do {
            let reply = try link.runDetached(key: "memory-review-\(Int(Date().timeIntervalSince1970))", text: memory.reflectionPrompt(usage: appUsage.isEnabled ? appUsage.recentSummary() : nil), timeout: 600, memory: false)
            return .success(memory.applyReflection(reply))
        } catch {
            return .failure(HarnessFailure((error as? AgentLinkError)?.description ?? "\(error)"))
        }
    }

    func replayPending(after delay: TimeInterval) {
        stateLock.lock()
        let link = currentLink
        stateLock.unlock()
        guard let link, link.isReady, !pending.all.isEmpty else {
            return
        }
        if let health = localModel?.current(), !health.reachable {
            return
        }
        pending.replay(link: link, after: delay) { [weak self] chat, text in
            self?.tasks.post(chat: chat, text: text)
        }
    }

    private func watch(_ link: AgentLink) {
        var failures = 0
        var ticks = 0
        var consoleSize: UInt64 = 0
        var lastProbe = ProcessInfo.processInfo.systemUptime
        while isCurrent(link) {
            Thread.sleep(forTimeInterval: Harness.healthInterval)
            let keepWatching = autoreleasepool {
                watchTick(link, failures: &failures, ticks: &ticks, consoleSize: &consoleSize, lastProbe: &lastProbe)
            }
            guard keepWatching else { return }
        }
    }

    private func consoleGrew(_ size: inout UInt64) -> Bool {
        let current = ((try? FileManager.default.attributesOfItem(atPath: paths.console.path))?[.size] as? NSNumber)?.uint64Value ?? 0
        defer { size = current }
        return current != size
    }

    static func probeDue(quiet: Bool, failures: Int, waiting: Bool, sinceLastProbe: TimeInterval) -> Bool {
        guard quiet, failures == 0, !waiting else {
            return true
        }
        return sinceLastProbe >= Harness.quietHealthInterval
    }

    private func watchTick(_ link: AgentLink, failures: inout Int, ticks: inout Int, consoleSize: inout UInt64, lastProbe: inout TimeInterval) -> Bool {
        guard isCurrent(link) else { return false }
        if consoleGrew(&consoleSize), let failure = Harness.diskFailure(console: paths.console) {
            if let full = Harness.macFullProblem(freeBytes: Harness.freeBytes(at: paths.storageRoot)) {
                journal.log("agent", "the VM's disk went read-only (\(failure)) because this Mac is out of space; stopping instead of restarting")
                incidents.report(CoreL10n.tr("notice.this.mac.is.out.of.disk.space"), full) //TODOLANG
                setPhase(.failed, full)
                stop(failing: full)
                return false
            }
            journal.log("agent", "the VM's disk hit a file system error and went read-only (\(failure)); restarting the VM so the boot check repairs it; the full console is kept in \(paths.previousConsole.lastPathComponent)")
            setPhase(.starting, CoreL10n.tr("setup.repairDisk"))
            incidents.report(CoreL10n.tr("notice.the.agent.s.disk.hit.an.error"), CoreL10n.tr("notice.the.vm.disk.went.read.only.dictator.restarted.the.vm") + (failure.isEmpty ? "" : "\n\(failure)")) //TODOLANG
            notify(onUnresponsive)
            return false
        }
        ticks += 1
        if !pending.all.isEmpty {
            _ = localModel?.current()
        }
        if ticks % 20 == 0 {
            deepMemory.scheduleSync(memory: memory, usage: appUsage)
            settleUpdateRestorePoint(realTurn: false)
            settleDiskCopies()
            renewModelSignIn()
        }
        if ticks % 40 == 0, memory.dueForReflection {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                _ = self?.reviewMemory()
            }
        }
        let uptime = ProcessInfo.processInfo.systemUptime
        guard link.wantsProbe || Harness.probeDue(quiet: link.isQuiet(for: Harness.quietAfter), failures: failures, waiting: pending.hasWaiting, sinceLastProbe: uptime - lastProbe) else {
            return true
        }
        lastProbe = uptime
        if link.probe() {
            if failures >= Harness.unhealthyAfter {
                journal.log("agent", "the agent is responding again")
                setPhase(.ready)
            }
            failures = 0
            if pending.hasWaiting {
                replayPending(after: 0)
            }
            if tasks.hasInterrupted {
                tasks.resumeInterrupted()
            }
            return true
        }
        failures += 1
        if let reason = Harness.panicReason(console: paths.console) {
            journal.log("agent", "the VM's Linux kernel crashed (\(reason)); restarting the VM; the full console is kept in \(paths.previousConsole.lastPathComponent)")
            setPhase(.starting, CoreL10n.tr("setup.restartCrash"))
            incidents.report(CoreL10n.tr("notice.the.agent.s.linux.kernel.crashed"), CoreL10n.tr("notice.dictator.restarted.the.vm.running.background.tasks.resume.on.their") + (reason.isEmpty ? "" : "\n\(reason)")) //TODOLANG
            notify(onUnresponsive)
            return false
        }
        if failures == Harness.unhealthyAfter {
            journal.log("agent", "the agent stopped answering /health; Telegram shows it as connecting")
            setPhase(.starting, CoreL10n.tr("setup.notResponding"))
        }
        if failures == Harness.restartAfter {
            journal.log("agent", "the agent has not answered for \(Int(Harness.healthInterval) * failures)s; restarting the VM")
            incidents.report(CoreL10n.tr("notice.the.agent.stopped.responding"), CoreL10n.tr("notice.it.didn.t.answer.for.seconds.so.dictator.restarted.the", CoreL10n.argument(Int(Harness.healthInterval) * failures))) //TODOLANG
            notify(onUnresponsive)
            return false
        }
        return true
    }

    static let bootTimeoutRestarts = 3

    static func replace(_ target: URL, with source: URL) throws {
        guard rename(source.path, target.path) == 0 else {
            throw HarnessFailure("couldn't move \(source.lastPathComponent) to \(target.lastPathComponent): \(String(cString: strerror(errno)))")
        }
    }
    static let setupRoomBytes: Int64 = 8 * 1024 * 1024 * 1024
    static let fullMacBytes: Int64 = 1024 * 1024 * 1024

    static func setupSpaceProblem(freeBytes: Int64?, language: String? = nil) -> String? {
        guard let freeBytes, freeBytes < setupRoomBytes else {
            return nil
        }
        return CoreL10n.string("storage.setting.up.the.agent.s.computer.needs.about.free", language: language, arguments: [CoreL10n.argument(VMStorage.bytes(setupRoomBytes)), CoreL10n.argument(VMStorage.bytes(max(freeBytes, 0)))]) //TODOLANG
    }

    static func macFullProblem(freeBytes: Int64?, language: String? = nil) -> String? {
        guard let freeBytes, freeBytes < fullMacBytes else {
            return nil
        }
        return CoreL10n.string("storage.this.mac.has.only.free.so.the.agent.s", language: language, arguments: [CoreL10n.argument(VMStorage.bytes(max(freeBytes, 0)))]) //TODOLANG
    }

    static func retriesSetup(stalled: Bool, outcome: String?, networkBlocked: Bool, attempt: Int) -> Bool {
        guard !networkBlocked else {
            return false
        }
        if stalled && outcome == nil {
            return attempt < provisionAttempts
        }
        if let outcome, outcome.hasPrefix(GuestScripts.provisionFailed) {
            return attempt < 2
        }
        return false
    }

    func noteBootReady() {
        stateLock.lock()
        bootTimeouts = 0
        stateLock.unlock()
        injectionGuard.noteGuardVerified()
    }

    func bootTimedOut(_ machine: HarnessVirtualMachine) {
        stateLock.lock()
        bootTimeouts += 1
        let count = bootTimeouts
        stateLock.unlock()
        guard count <= Harness.bootTimeoutRestarts else {
            stateLock.lock()
            bootTimeouts = 0
            stateLock.unlock()
            journal.log("agent", "the agent did not answer /health within 3 minutes for the \(count)th time in a row; giving up and stopping its VM until it is started again")
            let reason = CoreL10n.tr("storage.the.agent.didn.t.start.after.restarts.see.the", CoreL10n.argument(count - 1)) //TODOLANG
            setPhase(.failed, reason)
            DispatchQueue.main.async {
                machine.stopFailure = reason
                machine.stop(graceful: false)
            }
            return
        }
        journal.log("agent", "the agent did not answer /health within 3 minutes; restarting the VM (\(count) of \(Harness.bootTimeoutRestarts)); see the guest log above")
        if phase == .starting {
            setPhase(.starting, CoreL10n.tr("setup.slowStart")) //TODOLANG
        }
        machine.stop(graceful: false)
        notify(onUnresponsive)
    }

    static func phaseAfterStop(error: Error?, failure: String?, idle: HarnessPhase) -> (phase: HarnessPhase, detail: String) {
        if let error {
            return (.failed, HarnessMessage.text(error))
        }
        if let failure {
            return (.failed, failure)
        }
        return (idle, "")
    }

    enum Recovery: Equatable {
        case none
        case keepDisk
        case cleanSnapshot
    }

    static let readyMarker = "ready"
    static let gatewayBlockedMarker = "gateway-blocked"
    static let bootAttempts = 2

    static func bootingMarker(failed: Int, keptDisk: Bool) -> String {
        return "booting \(failed + 1) \(keptDisk ? "kept" : "clean")"
    }

    private static func bootParts(_ marker: String?) -> (attempt: Int, kept: Bool)? {
        let parts = (marker ?? "").split(separator: " ")
        guard parts.first == "booting" else {
            return nil
        }
        return (parts.count > 1 ? Int(parts[1]) ?? bootAttempts : bootAttempts, parts.count > 2 ? parts[2] == "kept" : true)
    }

    static func failedBoots(_ marker: String?) -> Int {
        return bootParts(marker)?.attempt ?? 0
    }

    static func bootedKeptDisk(_ marker: String?) -> Bool {
        return bootParts(marker)?.kept ?? false
    }

    static func recovery(marker: String?) -> Recovery {
        guard let marker else {
            return .none
        }
        guard let boot = bootParts(marker.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return .keepDisk
        }
        return boot.attempt >= bootAttempts ? .cleanSnapshot : .keepDisk
    }

    static let healthInterval: TimeInterval = 15
    static let quietHealthInterval: TimeInterval = 60
    static let quietAfter: TimeInterval = 600
    static let unhealthyAfter = 3

    static func guestDiskFailed(console: URL) -> Bool {
        return diskFailure(console: console) != nil
    }

    static func diskFailure(console: URL) -> String? {
        guard let text = consoleTail(console), text.contains("Remounting filesystem read-only") || text.contains("Aborting journal on device") else {
            return nil
        }
        return firstLine(in: text, matching: ["I/O error", "EXT4-fs error", "Buffer I/O error", "Aborting journal on device", "Remounting filesystem read-only"])
    }

    static func consoleTail(_ console: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: console) else {
            return nil
        }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 65_536 ? size - 65_536 : 0)
        return (try? handle.readToEnd()).map { String(decoding: $0, as: UTF8.self) }
    }

    static func guestCrashed(console: URL) -> Bool {
        return panicReason(console: console) != nil
    }

    static func panicReason(console: URL) -> String? {
        guard let text = consoleTail(console), text.contains("Kernel panic - not syncing") || text.contains("end Kernel panic") else {
            return nil
        }
        return firstLine(in: text, matching: ["Kernel panic - not syncing", "end Kernel panic"])
    }

    static func firstLine(in text: String, matching needles: [String]) -> String {
        for needle in needles {
            if let line = text.components(separatedBy: .newlines).first(where: { $0.contains(needle) }) {
                let cleaned = line.replacingOccurrences(of: #"^.*?\[\s*[0-9.]+\]\s*"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
                return String(cleaned.prefix(240))
            }
        }
        return ""
    }
    static let restartAfter = 8

    func guardLooksOff(link: AgentLink, key: String?, tool: String) {
        journal.log("guard", "\(key ?? "a detached run") ran the built-in \(tool) without asking Dictator's guard first; the guard plugin looks off, so the agent's runs were stopped and built-ins stay off until the agent restarts")
        for running in link.runningKeys {
            link.cancel(chat: running, because: "because the guard plugin looks off")
        }
        guard injectionGuard.noteGuardOff() else {
            return
        }
        let chat = key.flatMap { tasks?.deliveryChat(forSession: $0) } ?? link.lastChat
        if let chat {
            tasks?.post(chat: chat, text: CoreL10n.tr("injectionGuard.off", CoreL10n.argument(tool)))
        }
    }

    func isCurrent(_ link: AgentLink) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return currentLink === link
    }

    public func installPlugin(id: String, latest: Bool = false, completion: @escaping (Result<Void, Error>) -> Void) {
        guard let plugin = latest && id == HarnessPlugins.tinyasrId ? HarnessPlugins.tinyasr(latest: true) : resolvedPlugin(id: id) else {
            completion(.failure(HarnessError.invalidArgument("unknown plugin \(id); available: \(HarnessPlugins.all.map(\.id).joined(separator: ", "))")))
            return
        }
        install(plugin: plugin, completion: completion)
    }

    private func install(plugin: HarnessPlugin, completion: @escaping (Result<Void, Error>) -> Void) {
        let completion = Harness.keepingAwake("Installing \(plugin.name) into the agent's computer", completion)
        beginPluginInstall(plugin, stage: .preparing)
        let finish = { [weak self] (result: Result<Void, Error>) in
            if case let .failure(error) = result {
                self?.recordPluginInstall(plugin.id, error is PluginInstallCancelled || error is VMStopRequested ? .cancelled : .failed(Harness.pluginInstallFailure(error)))
            } else {
                self?.recordPluginInstall(plugin.id, .finished)
            }
            completion(result)
        }
        guard paths.isProvisioned else {
            finish(.failure(HarnessError.notProvisioned))
            return
        }
        guard machine == nil else {
            finish(.failure(HarnessError.invalidArgument("stop the agent before installing a plugin")))
            return
        }
        guard paths.imageVersion >= GuestScripts.imageVersion else {
            finish(.failure(HarnessError.invalidArgument("this VM was set up before plugins existed; rebuild the VM once, then install plugins")))
            return
        }
        guard !isPluginInstallCancelled else {
            finish(.failure(PluginInstallCancelled()))
            return
        }
        var targets = [paths.baseDisk]
        if FileManager.default.fileExists(atPath: paths.disk.path) {
            targets.append(paths.disk)
        }
        setPhase(.installingPlugin, CoreL10n.tr("setup.installNamed", CoreL10n.argument(plugin.localizedName)))
        maintain(targets: targets, plugins: [plugin]) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                var store = self.plugins
                store.installed[plugin.id] = PluginStore.Record(version: plugin.version, installedAt: Date(), signature: HarnessPlugins.signature(plugin))
                try? store.save(to: self.paths.plugins)
                self.journal.log("plugin", "\(plugin.name) installed")
                self.setPhase(self.idlePhase)
            case let .failure(error) where error is PluginInstallCancelled || error is VMStopRequested:
                self.journal.log("plugin", "\(plugin.name) install \(error is VMStopRequested ? "stopped" : "cancelled")")
                self.setPhase(self.idlePhase)
            case let .failure(error):
                self.journal.log("plugin", "\(plugin.name) failed: \(error)")
                self.setPhase(.failed, "\(plugin.name): \(Harness.pluginInstallFailure(error))")
            }
            finish(result)
        }
    }

    public static func pluginInstallFailure(_ error: Error) -> String {
        switch error as? HarnessError {
        case .notProvisioned:
            return CoreL10n.tr("plugin.setupFirst") //TODOLANG
        case let .provisioning(message):
            return CoreL10n.tr("plugin.installFailed", CoreL10n.argument(pluginFailureReason(message))) //TODOLANG
        default:
            let text = HarnessMessage.text(error)
            return text.prefix(1).uppercased() + text.dropFirst()
        }
    }

    static func pluginFailureReason(_ message: String) -> String {
        guard message.hasPrefix(GuestScripts.provisionFailed) else {
            return message
        }
        var reason = message.dropFirst(GuestScripts.provisionFailed.count).drop { $0 == " " }
        if let colon = reason.range(of: ": "), !reason[..<colon.lowerBound].contains(" ") {
            reason = reason[colon.upperBound...]
        }
        return reason.isEmpty ? CoreL10n.tr("plugin.installerStopped") : String(reason) //TODOLANG
    }

    private func install(together batch: [HarnessPlugin], completion: @escaping (Result<Void, Error>) -> Void) {
        let completion = Harness.keepingAwake("Installing plugins into the agent's computer", completion)
        var targets = [paths.baseDisk]
        if FileManager.default.fileExists(atPath: paths.disk.path) {
            targets.append(paths.disk)
        }
        let names = ListFormatter.localizedString(byJoining: batch.map(\.name))
        setPhase(.installingPlugin, CoreL10n.tr("setup.installNamed", CoreL10n.argument(names)))
        clearPluginInstallCancel()
        maintain(targets: targets, plugins: batch) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                var store = self.plugins
                for plugin in batch {
                    store.installed[plugin.id] = PluginStore.Record(version: plugin.version, installedAt: Date(), signature: HarnessPlugins.signature(plugin))
                }
                try? store.save(to: self.paths.plugins)
                self.journal.log("plugin", "\(names) installed")
                self.setPhase(self.idlePhase)
                completion(.success(()))
            case let .failure(error):
                self.journal.log("plugin", "installing \(names) together \(error is VMStopRequested ? "stopped" : "failed: \(error)")")
                self.setPhase(self.idlePhase)
                completion(.failure(error))
            }
        }
    }

    static func maintenanceInterruption(succeeded: Bool, stopRequested: Bool, cancelled: Bool) -> Error? {
        guard !succeeded else {
            return nil
        }
        if stopRequested {
            return VMStopRequested()
        }
        return cancelled ? PluginInstallCancelled() : nil
    }

    static func endsStart(after result: Result<Void, Error>) -> Bool {
        guard case let .failure(error) = result else {
            return false
        }
        return error is VMStopRequested
    }

    static func guestDetail(_ line: String, plugins: [HarnessPlugin]) -> String? {
        if let plugin = plugins.first(where: { line.hasPrefix("plugin \($0.id): ") }) {
            let text = String(line.dropFirst("plugin \(plugin.id): ".count))
            return plugins.count == 1 ? text : "\(plugin.name): \(text)"
        }
        if plugins.count > 1, line.hasPrefix("plugins: ") {
            return String(line.dropFirst("plugins: ".count))
        }
        return nil
    }

    private func maintain(targets: [URL], plugins: [HarnessPlugin], index: Int = 0, completion: @escaping (Result<Void, Error>) -> Void) {
        guard index < targets.count else {
            completion(.success(()))
            return
        }
        if index > 0, isPluginInstallCancelled {
            completion(.failure(PluginInstallCancelled()))
            return
        }
        let target = targets[index]
        var created: HarnessVirtualMachine?
        var stopTimer: DispatchWorkItem?
        let names = ListFormatter.localizedString(byJoining: plugins.map(\.name))
        let together = plugins.count > 1
        let tracked = together ? nil : plugins[0].id
        if let tracked {
            recordPluginInstall(tracked, .preparing(disk: index + 1, disks: targets.count))
        }
        do {
            let config = HarnessResources.setup(try loadConfig(), plugins: plugins)
            try? FileManager.default.removeItem(at: paths.maintenanceDisk)
            try FileManager.default.copyItem(at: target, to: paths.maintenanceDisk)
            let proxy = ProxyServer(config: config, llmKey: nil, agentAPIKey: Harness.randomKey(), journal: journal, usageURL: nil)
            proxy.maintenanceScript = together ? HarnessPlugins.maintenanceScript(together: plugins) : HarnessPlugins.maintenanceScript(for: plugins[0])
            var outcome: String?
            let eventLock = NSLock()
            proxy.onGuestEvent = { [weak self] line in
                eventLock.lock()
                if line.hasPrefix(GuestScripts.provisionSucceeded) || line.hasPrefix(GuestScripts.provisionFailed) {
                    outcome = line
                }
                eventLock.unlock()
                if let tracked {
                    self?.recordPluginInstall(tracked, .guest(line))
                } else if !line.contains(PluginInstallProgress.marker), let detail = Harness.guestDetail(line, plugins: plugins) {
                    self?.setDetail(detail)
                }
            }
            let machine = HarnessVirtualMachine(paths: paths, config: config, mode: .maintenance, proxy: proxy, journal: journal, disk: paths.maintenanceDisk)
            self.machine = machine
            created = machine
            let limit = Harness.maintenanceTimeout * Double(plugins.count)
            let timeout = DispatchWorkItem { [weak self] in
                self?.journal.log("plugin", "timed out after \(Int(limit / 60)) minutes")
                machine.stop(graceful: false)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + limit, execute: timeout)
            stopTimer = timeout
            machine.onStop = { [weak self, weak machine] error in
                guard let self else { return }
                timeout.cancel()
                let stopRequested = machine?.stopRequested ?? false
                self.machine = nil
                eventLock.lock()
                let result = outcome
                eventLock.unlock()
                let succeeded = error == nil && result?.hasPrefix(GuestScripts.provisionSucceeded) == true
                if let interrupted = Harness.maintenanceInterruption(succeeded: succeeded, stopRequested: stopRequested, cancelled: self.isPluginInstallCancelled) {
                    try? FileManager.default.removeItem(at: self.paths.maintenanceDisk)
                    completion(.failure(interrupted))
                    return
                }
                if error == nil, let result, result.hasPrefix(GuestScripts.provisionSucceeded) {
                    do {
                        try Harness.replace(target, with: self.paths.maintenanceDisk)
                    } catch {
                        completion(.failure(error))
                        return
                    }
                    if target == self.paths.disk {
                        self.pendingDiskPlugins.installed(plugins.map(\.id))
                    }
                    self.maintain(targets: targets, plugins: plugins, index: index + 1, completion: completion)
                } else if target == self.paths.disk {
                    try? FileManager.default.removeItem(at: self.paths.maintenanceDisk)
                    self.pendingDiskPlugins.recordFailure(plugins.map(\.id))
                    self.journal.log("plugin", "\(names) couldn't be added to the agent's current disk (\(result ?? error.map { "\($0)" } ?? "no result")); it is in the clean snapshot, and adding it to the current disk is tried again before the next start")
                    self.maintain(targets: targets, plugins: plugins, index: index + 1, completion: completion)
                } else {
                    try? FileManager.default.removeItem(at: self.paths.maintenanceDisk)
                    completion(.failure(error ?? HarnessError.provisioning(result ?? "the guest stopped without reporting a result; see \(self.paths.console.path)")))
                }
            }
            installSignalHandlers()
            journal.log("plugin", "installing \(names) into \(target.lastPathComponent)")
            try machine.start()
            if let tracked {
                recordPluginInstall(tracked, .booting)
            }
        } catch {
            stopTimer?.cancel()
            abandonUnstarted(created)
            try? FileManager.default.removeItem(at: paths.maintenanceDisk)
            completion(.failure(error))
        }
    }
}

public struct PluginInstallCancelled: Error, CustomStringConvertible {
    public var description: String { "the install was cancelled" }
}

public struct VMStopRequested: Error, CustomStringConvertible {
    public var description: String { "the VM was stopped" }
}
