import AppKit
import AVFoundation
import HarnessCore
import Speech

final class SetupReply<T>: @unchecked Sendable {
    enum Stage {
        case waiting
        case running
        case cancelled
    }

    private let lock = NSLock()
    private var stored: T?
    private var stage = Stage.waiting

    var value: T? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func set(_ value: T) {
        lock.lock()
        stored = value
        lock.unlock()
    }

    func start() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard stage == .waiting else { return false }
        stage = .running
        return true
    }

    func cancel() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard stage == .waiting else { return false }
        stage = .cancelled
        return true
    }
}

extension HarnessController {
    nonisolated static func onMain<T>(timeout: TimeInterval = 5, _ body: @escaping @MainActor () -> T) -> T? {
        if Thread.isMainThread {
            return MainActor.assumeIsolated { body() }
        }
        let reply = SetupReply<T>()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            guard reply.start() else { return }
            reply.set(MainActor.assumeIsolated { body() })
            done.signal()
        }
        if done.wait(timeout: .now() + timeout) == .success {
            return reply.value
        }
        if reply.cancel() {
            return nil
        }
        done.wait()
        return reply.value
    }

    nonisolated static let busyReply: (Int, [String: Any]) = (503, ["error": "Dictator is busy; try again in a few seconds"])

    func installSetupRoutes() {
        guard let harness else { return }
        let routes = harness.setupRoutes
        routes.snapshot = { [weak harness] in
            var snapshot = harness?.setupSnapshot() ?? SetupSnapshot()
            if let filled = HarnessController.onMain({ HarnessController.shared.fillSetup(snapshot) }) {
                snapshot = filled
            }
            return snapshot
        }
        routes.on(.provision) { _ in
            HarnessController.onMain { HarnessController.shared.setupProvision() } ?? HarnessController.busyReply
        }
        routes.on(.connect) { _ in
            HarnessController.onMain { HarnessController.shared.setupConnect() } ?? HarnessController.busyReply
        }
        routes.on(.open) { object in
            let target = (object["target"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard SetupTargets.all.contains(target) else {
                return (400, ["error": "target must be one of \(SetupTargets.all.joined(separator: ", "))"])
            }
            if SetupTargets.pane(target) != nil, let wait = SetupPromptLimiter.shared.allow(target) {
                return SetupCooldown.reply(wait, "\(target) was shown to the user a moment ago")
            }
            return HarnessController.onMain { HarnessController.shared.setupOpen(target) } ?? HarnessController.busyReply
        }
        routes.on(.preferences) { object in
            switch SetupPreferences.parse(object) {
            case let .failure(refusal):
                return (refusal.status, ["error": refusal.message])
            case let .success(values):
                return HarnessController.onMain { HarnessController.shared.setupPreferences(values) } ?? HarnessController.busyReply
            }
        }
        routes.on(.installPlugin) { [weak harness] object in
            let id = (object["id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let harness, let kind = SetupPlugins.kind(id) else {
                return (403, ["error": "only Dictator's built-in plugins can be installed from setup; the user adds other plugins in Dictator → Plugins"])
            }
            let name = SetupPlugins.name(id)
            guard harness.confirmMacScript(MacConfirmation(script: "harness", title: CoreL10n.tr("setupScope.let.an.ai.agent.install", CoreL10n.argument(name)), text: CoreL10n.tr("setupScope.the.dictator.setup.tool.asks.to.install", CoreL10n.argument(name)))) else { //TODOLANG
                return (403, ["error": "the user declined on the Mac"])
            }
            switch kind {
            case "vm":
                return HarnessController.onMain { HarnessController.shared.setupInstall(id) } ?? HarnessController.busyReply
            case "integration":
                DispatchQueue.global(qos: .userInitiated).async {
                    if case let .failure(error) = harness.installIntegration(id: id) {
                        harness.journal.log("setup", "plugin \(id) didn't install: \(error.message)")
                    }
                }
                return (202, ["state": "installing", "id": id, "poll": "dictator doctor --json, step plugins"])
            default:
                return (403, ["error": "only Dictator's built-in plugins can be installed from setup; the user adds other plugins in Dictator → Plugins"])
            }
        }
    }

    func fillSetup(_ core: SetupSnapshot) -> SetupSnapshot {
        var snapshot = core
        snapshot.telegramConnected = telegramConnected
        switch telegramAppProblem {
        case .notInstalled:
            snapshot.telegramProblem = .notInstalled
        case let .wrongBuildRunning(app, _):
            snapshot.telegramProblem = .wrongBuildRunning(app.title)
        case let .refused(app):
            snapshot.telegramProblem = .refused(app.title)
        case nil:
            snapshot.telegramProblem = nil
        }
        snapshot.permissions = [
            SetupSnapshot.MacPermission("accessibility", "Accessibility", MacAccess.isTrusted ? .granted : .denied, purpose: "Dictation types into other apps with it, and the agent uses it to work with the Mac's apps."), //TODOLANG
            SetupSnapshot.MacPermission("microphone", "Microphone", HarnessController.microphoneState(), purpose: "Dictation and voice messages need the microphone."), //TODOLANG
            SetupSnapshot.MacPermission("speech", "Speech Recognition", HarnessController.speechState(), purpose: "Apple's on-device speech recognition for dictation.") //TODOLANG
        ]
        let readiness = DictationController.shared.readiness
        switch readiness {
        case .ready, .degraded:
            snapshot.dictationReady = true
        case .off, .needsSetup:
            snapshot.dictationReady = false
        }
        snapshot.dictationDetail = readiness.statusLine
        snapshot.opensAtLogin = opensAtLogin
        snapshot.menuBarOnly = AppPresence.menuBarOnly
        snapshot.keepsMacAwake = keepsMacAwake
        snapshot.autoUpdateAgent = autoUpdateAgent
        snapshot.agentUpdateAvailable = agentUpdateAvailable?.tag
        snapshot.agentUpdateRunning = agentUpdateStep != nil
        if case let .ready(item, _) = appUpdate {
            snapshot.appUpdateReady = item.version
        }
        snapshot.appAutoInstall = appAutoInstall
        return snapshot
    }

    nonisolated static func microphoneState() -> SetupSnapshot.Permission {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return .granted
        case .notDetermined:
            return .notDetermined
        case .denied, .restricted:
            return .denied
        @unknown default:
            return .unknown
        }
    }

    nonisolated static func speechState() -> SetupSnapshot.Permission {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            return .granted
        case .notDetermined:
            return .notDetermined
        case .denied, .restricted:
            return .denied
        @unknown default:
            return .unknown
        }
    }

    func setupProvision() -> (Int, [String: Any]) {
        if phase == .provisioning {
            return (200, ["state": "in_progress", "detail": detail])
        }
        if !isProvisioned {
            provision(thenStart: hasModelKey)
            return (202, ["state": "started", "detail": "Setting up the agent's computer; it takes a few minutes and continues in the background.", "poll": "dictator doctor --json, step vm"])
        }
        if setup?.isFailed == true {
            retrySetup()
            return (202, ["state": "retrying", "poll": "dictator doctor --json, step agent"])
        }
        guard hasModelKey else {
            return (200, ["state": "waiting_for_model", "detail": "The agent's computer is set up; the agent starts once a model provider is connected."])
        }
        if isRunning {
            return (200, ["state": phase == .ready ? "running" : "starting"])
        }
        ensureRunning()
        return (202, ["state": "starting", "poll": "dictator doctor --json, step agent"])
    }

    func setupConnect() -> (Int, [String: Any]) {
        switch harness?.pairingStateNow {
        case .paired:
            return (200, ["state": "paired"])
        case .unverified:
            return Harness.keychainWaitReply
        default:
            break
        }
        if let wait = harness?.setupPairingWait() {
            return SetupCooldown.reply(wait, "the user declined connecting in Telegram; ask them before trying again")
        }
        if telegramAppProblem != nil {
            return (409, ["error": "the Telegram build for Dictator isn't ready; see the telegram_app step"])
        }
        connect()
        return (200, [
            "state": "waiting_for_user",
            "humanAction": "Telegram now asks whether to connect Dictator. Click Allow there; only you can approve it.",
            "poll": "dictator doctor --json, step pairing"
        ])
    }

    func setupOpen(_ target: String) -> (Int, [String: Any]) {
        if SetupTargets.sections.contains(target) {
            NSApp.activate(ignoringOtherApps: true)
            SettingsWindow.route(target)
            return (200, ["opened": target, "humanAction": SetupTargets.humanAction(for: target)])
        }
        guard let pane = SetupTargets.pane(target), let url = URL(string: pane.url) else {
            return (400, ["error": "unknown target \(target)"])
        }
        switch target {
        case "accessibility" where !MacAccess.isTrusted:
            MacAccess.prompt()
        case "microphone" where HarnessController.microphoneState() == .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
            return (200, ["opened": "prompt", "humanAction": "Click Allow when macOS asks whether Dictator may use the microphone."]) //TODOLANG
        case "speech" where HarnessController.speechState() == .notDetermined:
            SFSpeechRecognizer.requestAuthorization { _ in }
            return (200, ["opened": "prompt", "humanAction": "Click Allow when macOS asks whether Dictator may use speech recognition."]) //TODOLANG
        default:
            break
        }
        NSWorkspace.shared.open(url)
        return (200, ["opened": target, "humanAction": SetupTargets.humanAction(for: target)])
    }

    func setupPreferences(_ values: [String: Bool]) -> (Int, [String: Any]) {
        for (key, value) in values {
            switch key {
            case "launchAtLogin":
                AppPresence.setOpensAtLogin(value, self)
            case "menuBarOnly":
                AppPresence.setMenuBarOnly(value)
            case "keepAwake":
                AppPresence.setKeepsMacAwake(value, self)
            case "autoUpdateAgent":
                setAutoUpdateAgent(value)
            case "autoInstallUpdates":
                setAppAutoInstall(value)
            default:
                break
            }
        }
        var reply: [String: Any] = [
            "ok": true,
            "launchAtLogin": opensAtLogin,
            "menuBarOnly": AppPresence.menuBarOnly,
            "keepAwake": keepsMacAwake,
            "autoUpdateAgent": autoUpdateAgent,
            "autoInstallUpdates": appAutoInstall
        ]
        if values["launchAtLogin"] == true, !opensAtLogin {
            reply["humanAction"] = SetupTargets.humanAction(for: "login_items")
        }
        return (200, reply)
    }

    func setupInstall(_ id: String) -> (Int, [String: Any]) {
        guard let plugin = HarnessPlugins.all.first(where: { $0.id == id }) else {
            return (404, ["error": "no plugin \(id)"])
        }
        if installedPlugins.contains(id) {
            return (200, ["state": "installed", "id": id])
        }
        install(plugin)
        return (202, ["state": "installing", "id": id, "poll": "dictator doctor --json, step plugins"])
    }
}
