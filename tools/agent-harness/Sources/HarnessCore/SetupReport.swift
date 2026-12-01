import Foundation

public struct SetupSnapshot: Equatable {
    public enum TelegramProblem: Equatable {
        case notInstalled
        case wrongBuildRunning(String)
        case refused(String)
    }

    public enum Permission: String, Equatable {
        case granted
        case denied
        case notDetermined = "not_determined"
        case unknown
    }

    public struct MacPermission: Equatable {
        public var id: String
        public var name: String
        public var state: Permission
        public var purpose: String

        public init(_ id: String, _ name: String, _ state: Permission, purpose: String) {
            self.id = id
            self.name = name
            self.state = state
            self.purpose = purpose
        }
    }

    public var version = ""
    public var phase: HarnessPhase = .notProvisioned
    public var phaseDetail = ""
    public var provisioned = false
    public var setupFailure: String?
    public var setupStep: String?
    public var setupFraction: Double?
    public var networkProblem: String?
    public var telegramProblem: TelegramProblem?
    public var telegramConnected = false
    public var paired = false
    public var pairingRequested = false
    public var pairingDeclined = false
    public var pairingUnverified = false
    public var pairingRenewal = false
    public var provider = ""
    public var providerTitle = ""
    public var model = ""
    public var hasModelKey = false
    public var signInEnded = false
    public var chatGPTSignInWaiting = false
    public var modelProblem: String?
    public var agentReady = false
    public var lockdown = false
    public var pluginInstalling: String?
    public var installedPlugins: [String] = []
    public var autoUpdateAgent: Bool?
    public var agentUpdateAvailable: String?
    public var agentUpdateRunning = false
    public var appUpdateReady: String?
    public var appAutoInstall: Bool?
    public var permissions: [MacPermission] = []
    public var dictationReady: Bool?
    public var dictationDetail: String?
    public var opensAtLogin: Bool?
    public var menuBarOnly: Bool?
    public var keepsMacAwake: Bool?
    public var incidents: [String] = []

    public init() {
    }
}

public struct SetupReport: Equatable {
    public enum State: String, Equatable {
        case done
        case inProgress = "in_progress"
        case needsAction = "needs_action"
        case needsHuman = "needs_human"
        case failed
        case blocked
        case notApplicable = "not_applicable"
    }

    public struct NextAction: Equatable {
        public enum Kind: String, Equatable {
            case setupCommand = "setup_command"
            case openURL = "open_url"
            case openSettings = "open_settings"
            case wait
        }

        public var kind: Kind
        public var value: String

        public init(_ kind: Kind, _ value: String) {
            self.kind = kind
            self.value = value
        }

        public var json: [String: Any] {
            ["kind": kind.rawValue, "value": value]
        }
    }

    public struct Step: Equatable {
        public var id: String
        public var title: String
        public var state: State
        public var detail: String
        public var required: Bool
        public var progress: Double?
        public var needsHuman = false
        public var humanAction: String?
        public var nextAction: NextAction?
        public var docs: String?

        public init(_ id: String, _ title: String, _ state: State, _ detail: String, required: Bool) {
            self.id = id
            self.title = title
            self.state = state
            self.detail = detail
            self.required = required
        }

        func human(_ action: String) -> Step {
            var step = self
            step.needsHuman = true
            step.humanAction = action
            return step
        }

        func next(_ kind: NextAction.Kind, _ value: String) -> Step {
            var step = self
            step.nextAction = NextAction(kind, value)
            return step
        }

        func progress(_ value: Double?) -> Step {
            var step = self
            step.progress = value.map { min(max($0, 0), 1) }
            return step
        }

        func docs(_ value: String) -> Step {
            var step = self
            step.docs = value
            return step
        }

        public var json: [String: Any] {
            var json: [String: Any] = ["id": id, "title": title, "state": state.rawValue, "detail": detail, "required": required, "needsHuman": needsHuman]
            if let progress {
                json["progress"] = (progress * 100).rounded() / 100
            }
            if let humanAction {
                json["humanAction"] = humanAction
            }
            if let nextAction {
                json["nextAction"] = nextAction.json
            }
            if let docs {
                json["docs"] = docs
            }
            return json
        }
    }

    public static let version = 1

    public var appVersion: String
    public var ready: Bool
    public var steps: [Step]

    public func step(_ id: String) -> Step? {
        return steps.first { $0.id == id }
    }

    public var next: Step? {
        return steps.first { $0.required && $0.state != .done } ?? steps.first { $0.state != .done && $0.state != .notApplicable && $0.state != .blocked }
    }

    public var json: [String: Any] {
        var json: [String: Any] = ["version": SetupReport.version, "appVersion": appVersion, "ready": ready, "steps": steps.map(\.json)]
        if let next {
            json["next"] = next.id
        }
        return json
    }

    static func command(_ text: String) -> String {
        return "dictator setup " + text
    }

    public static func build(_ snapshot: SetupSnapshot) -> SetupReport {
        var steps: [Step] = []
        steps.append(telegramApp(snapshot))
        steps.append(computer(snapshot))
        steps.append(network(snapshot))
        steps.append(model(snapshot))
        steps.append(pairing(snapshot))
        steps.append(agent(snapshot))
        steps.append(lockdown(snapshot))
        steps.append(contentsOf: snapshot.permissions.map(permission))
        steps.append(dictation(snapshot))
        steps.append(loginItem(snapshot))
        steps.append(agentUpdates(snapshot))
        steps.append(appUpdates(snapshot))
        steps.append(plugins(snapshot))
        steps.append(incidents(snapshot))
        let ready = steps.filter(\.required).allSatisfy { $0.state == .done }
        return SetupReport(appVersion: snapshot.version, ready: ready, steps: steps)
    }

    static func telegramApp(_ snapshot: SetupSnapshot) -> Step {
        let title = "Telegram app" //TODOLANG
        switch snapshot.telegramProblem {
        case .notInstalled:
            return Step("telegram_app", title, .needsHuman, "The Telegram build that works with Dictator isn't installed.", required: true) //TODOLANG
                .human("Install the Telegram build for Dictator: Dictator's Telegram page has the download link.") //TODOLANG
                .next(.setupCommand, command("open telegram"))
        case let .wrongBuildRunning(name):
            return Step("telegram_app", title, .needsHuman, "\(name) is running, but it isn't the Telegram build that works with Dictator.", required: true) //TODOLANG
                .human("Quit \(name) and open the Telegram build for Dictator.") //TODOLANG
                .next(.setupCommand, command("open telegram"))
        case let .refused(name):
            return Step("telegram_app", title, .needsHuman, "\(name) tried to connect but Dictator refused it: it is too old or not signed by Telegram.", required: true) //TODOLANG
                .human("Update \(name) to the latest Telegram build for Dictator.") //TODOLANG
                .next(.setupCommand, command("open telegram"))
        case nil:
            if snapshot.telegramConnected {
                return Step("telegram_app", title, .done, "Telegram is running and talks to Dictator.", required: true) //TODOLANG
            }
            return Step("telegram_app", title, .needsHuman, "Telegram isn't running or hasn't reached Dictator yet.", required: true) //TODOLANG
                .human("Open the Telegram build for Dictator and keep it running.") //TODOLANG
                .next(.wait, "10")
        }
    }

    static func computer(_ snapshot: SetupSnapshot) -> Step {
        let title = "Agent computer (Linux VM)" //TODOLANG
        if snapshot.phase == .provisioning {
            let detail = snapshot.setupStep ?? (snapshot.phaseDetail.isEmpty ? "Setting up the agent's computer." : snapshot.phaseDetail) //TODOLANG
            return Step("vm", title, .inProgress, detail, required: true).progress(snapshot.setupFraction).next(.wait, "30")
        }
        if snapshot.provisioned {
            return Step("vm", title, .done, "The agent's Linux computer is set up.", required: true) //TODOLANG
        }
        if snapshot.phase == .failed || snapshot.setupFailure != nil {
            var step = Step("vm", title, .failed, snapshot.setupFailure ?? snapshot.phaseDetail, required: true).next(.setupCommand, command("provision"))
            if snapshot.networkProblem != nil {
                step = step.human("Fix the Mac's internet connection (see the network step), then try the setup again.") //TODOLANG
            }
            return step
        }
        return Step("vm", title, .needsAction, "Not set up yet. Setup downloads Linux and installs the agent in about \(max(SetupProgress.typicalMinutes, 1)) minutes; it can run before a model is chosen.", required: true) //TODOLANG
            .next(.setupCommand, command("provision"))
    }

    static func network(_ snapshot: SetupSnapshot) -> Step {
        let title = "Network check" //TODOLANG
        if let problem = snapshot.networkProblem {
            return Step("network", title, .failed, problem, required: false)
                .human("Check the Mac's internet connection, VPN, proxy or firewall so the agent's computer can reach the sites named here, then ask to retry.") //TODOLANG
                .next(.setupCommand, command("provision"))
        }
        if snapshot.provisioned || snapshot.phase == .provisioning {
            return Step("network", title, .done, "No network problems were seen during setup.", required: false) //TODOLANG
        }
        return Step("network", title, .notApplicable, "Checked while the agent's computer is set up.", required: false) //TODOLANG
    }

    static var keyPages: String {
        return LLMProviders.all.filter { !$0.isLocal && !$0.signIn }.map { "\($0.title): \($0.keyPage)" }.joined(separator: "; ")
    }

    static func model(_ snapshot: SetupSnapshot) -> Step {
        let title = "Model provider" //TODOLANG
        if snapshot.chatGPTSignInWaiting {
            return Step("model", title, .needsHuman, "A ChatGPT sign-in is waiting in the browser on this Mac.", required: true) //TODOLANG
                .human("Sign in to ChatGPT in the browser window Dictator opened and allow plan usage.") //TODOLANG
                .next(.wait, "15")
        }
        if snapshot.hasModelKey {
            let name = snapshot.providerTitle.isEmpty ? snapshot.provider : snapshot.providerTitle
            if let problem = snapshot.modelProblem {
                return Step("model", title, .failed, problem, required: true)
                    .human("Make sure \(name) is running and has the model loaded.") //TODOLANG
                    .next(.setupCommand, command("open model"))
            }
            return Step("model", title, .done, "\(name), model \(snapshot.model).", required: true) //TODOLANG
        }
        if snapshot.signInEnded {
            return Step("model", title, .needsHuman, "The ChatGPT session ended.", required: true) //TODOLANG
                .human("Sign in to ChatGPT again in the browser when Dictator opens it.") //TODOLANG
                .next(.setupCommand, command("chatgpt"))
        }
        return Step("model", title, .needsHuman, "No model is connected yet.", required: true) //TODOLANG
            .human("Choose how the agent thinks: give an API key (OpenRouter, Anthropic, OpenAI, xAI or Ollama Cloud), sign in with a ChatGPT plan, or run Ollama or LM Studio on this Mac.") //TODOLANG
            .next(.setupCommand, command("provider --provider <id> --api-key-stdin"))
            .docs(keyPages)
    }

    static func pairing(_ snapshot: SetupSnapshot) -> Step {
        let title = "Connection to Telegram" //TODOLANG
        if snapshot.paired {
            return Step("pairing", title, .done, "Telegram is connected to Dictator.", required: true) //TODOLANG
        }
        if snapshot.pairingUnverified {
            return Step("pairing", title, .blocked, "Waiting for the Keychain: Dictator checks the connection to Telegram once the Mac is unlocked. Nothing to do.", required: true).next(.wait, "30") //TODOLANG
        }
        if snapshot.telegramProblem != nil {
            return Step("pairing", title, .blocked, "Waits for the Telegram build for Dictator.", required: true) //TODOLANG
        }
        if snapshot.pairingRequested {
            let detail = snapshot.pairingRenewal ? "After this update Telegram has to be connected again once: Telegram is asking whether to connect Dictator." : "Telegram is asking whether to connect Dictator." //TODOLANG
            return Step("pairing", title, .needsHuman, detail, required: true)
                .human("Click Allow in the Telegram window that asks to connect Dictator. Only you can approve it.") //TODOLANG
                .next(.wait, "10")
        }
        let detail = snapshot.pairingDeclined ? "The last request was declined in Telegram." : "Not connected yet." //TODOLANG
        return Step("pairing", title, .needsAction, detail, required: true)
            .human("When Telegram asks to connect Dictator, click Allow.") //TODOLANG
            .next(.setupCommand, command("connect"))
    }

    static func agent(_ snapshot: SetupSnapshot) -> Step {
        let title = "Agent" //TODOLANG
        if snapshot.agentReady {
            return Step("agent", title, .done, "The agent is running.", required: true) //TODOLANG
        }
        switch snapshot.phase {
        case .starting, .installingPlugin:
            return Step("agent", title, .inProgress, snapshot.phaseDetail.isEmpty ? "Starting the agent." : snapshot.phaseDetail, required: true).next(.wait, "15") //TODOLANG
        case .provisioning:
            return Step("agent", title, .blocked, "Starts when the agent's computer is set up.", required: true) //TODOLANG
        default:
            break
        }
        if !snapshot.provisioned {
            return Step("agent", title, .blocked, "Starts when the agent's computer is set up.", required: true) //TODOLANG
        }
        if !snapshot.hasModelKey {
            return Step("agent", title, .blocked, "Starts when a model provider is connected.", required: true) //TODOLANG
        }
        if snapshot.phase == .failed {
            return Step("agent", title, .failed, snapshot.phaseDetail, required: true).next(.setupCommand, command("provision"))
        }
        return Step("agent", title, .needsAction, "The agent is stopped.", required: true).next(.setupCommand, command("provision")) //TODOLANG
    }

    static func lockdown(_ snapshot: SetupSnapshot) -> Step {
        let title = "Lockdown" //TODOLANG
        guard snapshot.lockdown else {
            return Step("lockdown", title, .notApplicable, "Lockdown is off.", required: false) //TODOLANG
        }
        return Step("lockdown", title, .needsHuman, "Lockdown is on: the agent has no internet and asks before everything. This is the user's choice.", required: false) //TODOLANG
            .human("Leave Lockdown on if you want it. Only you can turn it off, in Dictator.") //TODOLANG
    }

    static func permission(_ permission: SetupSnapshot.MacPermission) -> Step {
        let id = "permission_" + permission.id
        let title = "macOS permission: \(permission.name)" //TODOLANG
        switch permission.state {
        case .granted:
            return Step(id, title, .done, "Allowed. \(permission.purpose)", required: false) //TODOLANG
        case .notDetermined:
            return Step(id, title, .needsHuman, "Not asked yet. \(permission.purpose)", required: false) //TODOLANG
                .human("Click Allow when macOS asks whether Dictator may use \(permission.name).") //TODOLANG
                .next(.openSettings, permission.id)
        case .denied, .unknown:
            return Step(id, title, .needsHuman, "Not allowed. \(permission.purpose)", required: false) //TODOLANG
                .human("In System Settings → Privacy & Security → \(permission.name), turn on Dictator.") //TODOLANG
                .next(.openSettings, permission.id)
        }
    }

    static func dictation(_ snapshot: SetupSnapshot) -> Step {
        let title = "Dictation" //TODOLANG
        guard let ready = snapshot.dictationReady else {
            return Step("dictation", title, .notApplicable, "Dictation isn't available in this build.", required: false) //TODOLANG
        }
        if ready {
            return Step("dictation", title, .done, snapshot.dictationDetail ?? "Dictation is ready.", required: false) //TODOLANG
        }
        return Step("dictation", title, .needsHuman, snapshot.dictationDetail ?? "Dictation isn't set up.", required: false) //TODOLANG
            .human("Finish the dictation setup in Dictator: pick a shortcut and allow the microphone.") //TODOLANG
            .next(.setupCommand, command("open dictation"))
    }

    static func loginItem(_ snapshot: SetupSnapshot) -> Step {
        let title = "Open at login" //TODOLANG
        guard let on = snapshot.opensAtLogin else {
            return Step("login_item", title, .notApplicable, "Unknown in this mode.", required: false) //TODOLANG
        }
        if on {
            return Step("login_item", title, .done, "Dictator opens when the user logs in.", required: false) //TODOLANG
        }
        return Step("login_item", title, .needsAction, "Dictator doesn't open at login, so the agent isn't there after a restart until it is opened.", required: false) //TODOLANG
            .next(.setupCommand, command("preferences --launch-at-login on"))
    }

    static func agentUpdates(_ snapshot: SetupSnapshot) -> Step {
        let title = "Agent updates" //TODOLANG
        if snapshot.agentUpdateRunning {
            return Step("agent_updates", title, .inProgress, "The agent is being updated.", required: false).next(.wait, "60") //TODOLANG
        }
        let available = snapshot.agentUpdateAvailable.map { " Version \($0) is available." } ?? "" //TODOLANG
        guard let automatic = snapshot.autoUpdateAgent else {
            return Step("agent_updates", title, .notApplicable, "Unknown in this mode.", required: false) //TODOLANG
        }
        if automatic {
            return Step("agent_updates", title, .done, "Agent updates install on their own." + available, required: false) //TODOLANG
        }
        return Step("agent_updates", title, .needsAction, "Agent updates wait for the user." + available, required: false) //TODOLANG
            .next(.setupCommand, command("preferences --auto-update-agent on"))
    }

    static func appUpdates(_ snapshot: SetupSnapshot) -> Step {
        let title = "Dictator updates" //TODOLANG
        if let version = snapshot.appUpdateReady {
            return Step("app_updates", title, .needsHuman, "Dictator \(version) is downloaded.", required: false) //TODOLANG
                .human("Restart Dictator to install the update when it suits you.") //TODOLANG
                .next(.setupCommand, command("open updates"))
        }
        guard let automatic = snapshot.appAutoInstall else {
            return Step("app_updates", title, .notApplicable, "Unknown in this mode.", required: false) //TODOLANG
        }
        if automatic {
            return Step("app_updates", title, .done, "Dictator updates install on their own.", required: false) //TODOLANG
        }
        return Step("app_updates", title, .needsAction, "Dictator updates wait for the user.", required: false) //TODOLANG
            .next(.setupCommand, command("preferences --auto-install-updates on"))
    }

    static func plugins(_ snapshot: SetupSnapshot) -> Step {
        let title = "Plugins" //TODOLANG
        if let installing = snapshot.pluginInstalling {
            return Step("plugins", title, .inProgress, "Installing \(installing).", required: false).next(.wait, "30") //TODOLANG
        }
        if snapshot.installedPlugins.isEmpty {
            return Step("plugins", title, .notApplicable, "No plugins installed. Plugins are optional; install them when the user asks for one.", required: false) //TODOLANG
        }
        return Step("plugins", title, .done, "Installed: \(snapshot.installedPlugins.joined(separator: ", ")).", required: false) //TODOLANG
    }

    static func incidents(_ snapshot: SetupSnapshot) -> Step {
        let title = "Problems" //TODOLANG
        if snapshot.incidents.isEmpty {
            return Step("incidents", title, .done, "No open problems.", required: false) //TODOLANG
        }
        return Step("incidents", title, .needsHuman, snapshot.incidents.joined(separator: "; "), required: false)
            .human("Look at the problems on Dictator's Home page.") //TODOLANG
            .next(.setupCommand, command("open overview"))
    }

    public var text: String {
        var lines = ["Dictator \(appVersion): \(ready ? "ready" : "not ready yet")"] //TODOLANG
        for step in steps {
            lines.append("[\(step.state.rawValue)] \(step.title): \(step.detail)")
            if let human = step.humanAction, step.state != .done {
                lines.append("    the user: \(human)") //TODOLANG
            }
            if let action = step.nextAction, step.state != .done {
                switch action.kind {
                case .setupCommand:
                    lines.append("    next: \(action.value)") //TODOLANG
                case .openURL:
                    lines.append("    open: \(action.value)") //TODOLANG
                case .openSettings:
                    lines.append("    next: dictator setup open \(action.value)") //TODOLANG
                case .wait:
                    lines.append("    wait about \(action.value) s and check again") //TODOLANG
                }
            }
        }
        if let next {
            lines.append("Next step: \(next.title)") //TODOLANG
        }
        return lines.joined(separator: "\n")
    }
}
