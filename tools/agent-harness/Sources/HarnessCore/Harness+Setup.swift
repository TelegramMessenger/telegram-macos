import Foundation

extension Harness {
    public var setupNetworkProblem: String? {
        get {
            stateLock.lock()
            defer { stateLock.unlock() }
            return setupNetworkProblemValue
        }
        set {
            stateLock.lock()
            setupNetworkProblemValue = newValue
            stateLock.unlock()
        }
    }

    public func setupSnapshot() -> SetupSnapshot {
        let config = (try? loadConfig()) ?? .default
        var snapshot = SetupSnapshot()
        let info = Bundle.main.infoDictionary ?? [:]
        snapshot.version = info["CFBundleVersion"] as? String ?? "dev"
        snapshot.phase = phase
        snapshot.phaseDetail = phaseDetail
        snapshot.provisioned = paths.isProvisioned
        if let setup = setupProgress {
            snapshot.setupFailure = setup.failure
            snapshot.setupStep = setup.active.first?.step.title
            snapshot.setupFraction = setup.isFinished ? 1 : setup.fraction()
        }
        snapshot.networkProblem = setupNetworkProblem
        snapshot.telegramConnected = broker.isAppConnected
        let pairing = pairingState(config)
        snapshot.paired = pairing == .paired
        snapshot.pairingUnverified = pairing == .unverified
        snapshot.pairingRenewal = pairingRenewal
        snapshot.pairingRequested = pairingRequested
        snapshot.pairingDeclined = pairingDeclined
        snapshot.provider = config.provider
        snapshot.providerTitle = config.llmProvider?.title ?? config.provider
        snapshot.model = config.model
        snapshot.hasModelKey = hasModelKey
        snapshot.signInEnded = modelSignInEnded
        snapshot.chatGPTSignInWaiting = chatGPTSignIn.isRunning
        if let health = localModel?.current(), !health.reachable {
            snapshot.modelProblem = health.message
        }
        snapshot.agentReady = phase == .ready && currentLink?.isReady == true
        snapshot.lockdown = isLockdown
        if let install = pluginInstallProgress, install.finishedAt == nil {
            snapshot.pluginInstalling = install.name
        }
        let store = plugins
        snapshot.installedPlugins = HarnessPlugins.all.filter { store.isInstalled($0.id) }.map(\.id)
        snapshot.autoUpdateAgent = config.autoUpdateAgent
        snapshot.incidents = incidents.all.filter { $0.resolved == nil }.map(\.title)
        return snapshot
    }

    func installSetupRoutes() {
        let routes = setupRoutes
        guard routes.claimDefaults() else {
            return
        }
        routes.snapshot = { [weak self] in self?.setupSnapshot() ?? SetupSnapshot() }
        routes.on(.provider) { [weak self] object in
            guard let self else { return (503, ["error": "Dictator is shutting down"]) }
            return self.setupProvider(object)
        }
        routes.on(.chatGPT) { [weak self] object in
            guard let self else { return (503, ["error": "Dictator is shutting down"]) }
            return self.startChatGPTSetup(model: object["model"] as? String)
        }
        routes.on(.connect) { [weak self] _ in
            guard let self else { return (503, ["error": "Dictator is shutting down"]) }
            return self.requestPairingForSetup()
        }
    }

    public var providerEverConfigured: Bool {
        return hasModelKey || ((try? loadConfig()) ?? .default).providerConfigured
    }

    public func setupProvider(_ object: [String: Any]) -> (Int, [String: Any]) {
        switch SetupProviderRequest.validate(object, providerConfigured: providerEverConfigured) {
        case let .failure(refusal):
            return (refusal.status, ["error": refusal.message])
        case let .success(request):
            if let provider = (request["provider"] as? String).flatMap(LLMProviders.provider(id:)), provider.isLocal {
                let address = request["baseURL"] as? String ?? provider.baseURL
                let approved = confirmMacScript(MacConfirmation(script: "harness", title: CoreL10n.tr("setupScope.let.an.ai.agent.connect", CoreL10n.argument(provider.title)), text: CoreL10n.tr("setupScope.the.dictator.setup.tool.asks.to.use", CoreL10n.argument(provider.title), CoreL10n.argument(address)))) //TODOLANG
                journal.log("setup", "local model \(provider.title) at \(address): \(approved ? "approved" : "declined") on the Mac")
                guard approved else {
                    return (403, ["error": "the user declined on the Mac"])
                }
            }
            let (status, body) = updateCredentials(request)
            guard status == 200 else {
                return (status, body)
            }
            var reply: [String: Any] = ["ok": true, "provider": body["provider"] ?? "", "model": body["model"] ?? ""]
            reply["next"] = paths.isProvisioned ? "the agent starts on its own; check with dictator doctor" : "run dictator setup provision if the agent's computer isn't set up yet"
            return (200, reply)
        }
    }

    public func startChatGPTSetup(model: String?, wait: TimeInterval = 3) -> (Int, [String: Any]) {
        let config = (try? loadConfig()) ?? .default
        if (hasModelKey || config.providerConfigured), config.provider != "chatgpt" {
            return (409, ["error": "a model is already connected; only the user switches providers, in Dictator → Model"])
        }
        if hasModelKey, chatGPT.isSignedIn {
            return (200, ["state": "signed_in", "model": config.model])
        }
        if providerEverConfigured, !chatGPTSignIn.isRunning {
            let approved = confirmMacScript(MacConfirmation(script: "harness", title: CoreL10n.tr("setupScope.let.an.ai.agent.connect", CoreL10n.argument("ChatGPT")), text: CoreL10n.tr("setupScope.the.dictator.setup.tool.asks.to.sign.in", CoreL10n.argument("ChatGPT")))) //TODOLANG
            journal.log("setup", "ChatGPT sign-in from setup: \(approved ? "approved" : "declined") on the Mac")
            guard approved else {
                return (403, ["error": "the user declined on the Mac"])
            }
        }
        if !chatGPTSignIn.isRunning {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self else { return }
                let (status, body) = self.connectChatGPT(model: model)
                self.journal.log("setup", status == 200 ? "ChatGPT signed in from setup" : "ChatGPT sign-in from setup ended: \(body["error"] as? String ?? "HTTP \(status)")")
            }
        }
        let deadline = Date().addingTimeInterval(wait)
        while chatGPTSignIn.pendingURL == nil, Date() < deadline {
            usleep(50_000)
        }
        return (200, [
            "state": "waiting_for_user",
            "humanAction": "Sign in to ChatGPT in the browser window Dictator opened on this Mac and allow plan usage. Only you can do this.",
            "poll": "dictator doctor --json, step model"
        ])
    }

    public static let keychainWaitReply: (Int, [String: Any]) = (503, ["state": "unverified", "error": "Dictator can't read its Keychain yet, so it can't tell whether Telegram is connected. It checks again once the Mac is unlocked; try again then."])

    var pairingRenewal: Bool {
        get {
            stateLock.lock()
            defer { stateLock.unlock() }
            return pairingRenewalValue
        }
        set {
            stateLock.lock()
            pairingRenewalValue = newValue
            stateLock.unlock()
        }
    }

    public func notePairingDeclined(at now: Date = Date()) {
        stateLock.lock()
        pairingDeclinesValue += 1
        pairingDeclinedAtValue = now
        let count = pairingDeclinesValue
        stateLock.unlock()
        activeSeal?.setExtra("pairingDeclines", ["count": count, "last": now.timeIntervalSince1970])
    }

    public func notePairingAccepted() {
        stateLock.lock()
        pairingDeclinesValue = 0
        pairingDeclinedAtValue = nil
        stateLock.unlock()
        activeSeal?.setExtra("pairingDeclines", nil)
    }

    public func setupPairingWait(at now: Date = Date()) -> TimeInterval? {
        stateLock.lock()
        let declines = pairingDeclinesValue
        let last = pairingDeclinedAtValue
        stateLock.unlock()
        return SetupCooldown.remaining(count: declines, last: last, now: now)
    }

    public func requestPairingForSetup() -> (Int, [String: Any]) {
        switch pairingStateNow {
        case .paired:
            return (200, ["state": "paired"])
        case .unverified:
            return Harness.keychainWaitReply
        case .unpaired:
            break
        }
        if let wait = setupPairingWait() {
            return SetupCooldown.reply(wait, "the user declined connecting in Telegram; ask them before trying again")
        }
        pairingRequested = true
        notify(onPairingChanged)
        return (200, [
            "state": "waiting_for_user",
            "humanAction": "Telegram now asks whether to connect Dictator. Click Allow there; only you can approve it.",
            "poll": "dictator doctor --json, step pairing"
        ])
    }
}
