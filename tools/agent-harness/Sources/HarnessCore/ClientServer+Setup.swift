import Foundation

public final class SetupRouteHook {
    private let lock = NSLock()
    private var snapshotValue: () -> SetupSnapshot = { SetupSnapshot() }
    private var actions: [String: ([String: Any]) -> (Int, [String: Any])] = [:]
    private var defaultsInstalled = false

    public init() {
    }

    public var snapshot: () -> SetupSnapshot {
        get {
            lock.lock()
            defer { lock.unlock() }
            return snapshotValue
        }
        set {
            lock.lock()
            snapshotValue = newValue
            lock.unlock()
        }
    }

    public func claimDefaults() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !defaultsInstalled else {
            return false
        }
        defaultsInstalled = true
        return true
    }

    public func on(_ action: SetupAction, _ body: @escaping ([String: Any]) -> (Int, [String: Any])) {
        lock.lock()
        actions[action.rawValue] = body
        lock.unlock()
    }

    public func run(_ action: SetupAction, _ object: [String: Any]) -> (Int, [String: Any]) {
        lock.lock()
        let body = actions[action.rawValue]
        lock.unlock()
        guard let body else {
            return (404, ["error": "\(action.rawValue) is only available while the Dictator app is running"])
        }
        return body(object)
    }

    public func report() -> SetupReport {
        return SetupReport.build(snapshot())
    }
}

public enum SetupAction: String, CaseIterable {
    case provision
    case provider
    case chatGPT = "chatgpt/start"
    case connect
    case open
    case installPlugin = "plugins/install"
    case preferences

    public var path: String {
        return "/v1/setup/" + rawValue
    }
}

public enum SetupTargets {
    public struct Pane: Equatable {
        public let id: String
        public let url: String
        public let name: String
    }

    public static let panes: [Pane] = [
        Pane(id: "accessibility", url: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility", name: "Accessibility"),
        Pane(id: "microphone", url: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone", name: "Microphone"),
        Pane(id: "speech", url: "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition", name: "Speech Recognition"),
        Pane(id: "automation", url: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation", name: "Automation"),
        Pane(id: "screen_recording", url: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture", name: "Screen & System Audio Recording"),
        Pane(id: "login_items", url: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension", name: "Login Items")
    ]

    public static let sections = ["overview", "dictation", "plugins", "model", "computer", "telegram", "mac", "memory", "updates"]

    public static func pane(_ id: String) -> Pane? {
        return panes.first { $0.id == id }
    }

    public static var all: [String] {
        return sections + panes.map(\.id)
    }

    public static func humanAction(for target: String) -> String {
        if let pane = pane(target) {
            if pane.id == "login_items" {
                return "In System Settings → General → Login Items, allow Dictator." //TODOLANG
            }
            return "In System Settings → Privacy & Security → \(pane.name), turn on Dictator." //TODOLANG
        }
        return "Dictator shows its \(target) page; follow what it asks there." //TODOLANG
    }
}

public enum SetupPreferences {
    public static let keys = ["launchAtLogin", "menuBarOnly", "keepAwake", "autoUpdateAgent", "autoInstallUpdates"]

    public static func parse(_ object: [String: Any]) -> Result<[String: Bool], SetupRefusal> {
        var values: [String: Bool] = [:]
        for (key, value) in object {
            guard keys.contains(key) else {
                return .failure(SetupRefusal(400, "unknown preference \(key); use \(keys.joined(separator: ", "))"))
            }
            guard let flag = value as? Bool else {
                return .failure(SetupRefusal(400, "\(key) must be true or false"))
            }
            values[key] = flag
        }
        guard !values.isEmpty else {
            return .failure(SetupRefusal(400, "give at least one of \(keys.joined(separator: ", "))"))
        }
        if values["autoUpdateAgent"] == false || values["autoInstallUpdates"] == false {
            return .failure(SetupRefusal(403, "setup only turns updates on; turning them off is the user's choice, in Dictator"))
        }
        return .success(values)
    }
}

public enum SetupProviderRequest {
    public static let fields: Set<String> = ["provider", "apiKey", "model", "baseURL"]

    public static func validate(_ object: [String: Any], providerConfigured: Bool) -> Result<[String: Any], SetupRefusal> {
        guard let id = (object["provider"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else {
            return .failure(SetupRefusal(400, "give provider: \(LLMProviders.all.filter { !$0.signIn }.map(\.id).joined(separator: ", "))"))
        }
        if LLMProviders.isCustomId(id) || id == LLMProviders.omniRouteId {
            return .failure(SetupRefusal(403, "custom endpoints are added by the user in Dictator → Model, not by setup"))
        }
        guard let provider = LLMProviders.provider(id: id) else {
            return .failure(SetupRefusal(400, "no provider \(id); use \(LLMProviders.all.map(\.id).joined(separator: ", "))"))
        }
        if provider.signIn {
            return .failure(SetupRefusal(400, "ChatGPT uses a browser sign-in: POST /v1/setup/chatgpt/start (dictator setup chatgpt)"))
        }
        if providerConfigured {
            return .failure(SetupRefusal(409, "a model provider was set up before; only the user changes it, in Dictator → Model"))
        }
        if let unknown = object.keys.first(where: { !fields.contains($0) }) {
            return .failure(SetupRefusal(400, "unknown field \(unknown)"))
        }
        var request: [String: Any] = ["provider": provider.id]
        if let model = (object["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty {
            request["model"] = model
        }
        if provider.isLocal {
            if let address = (object["baseURL"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !address.isEmpty {
                guard LLMProviders.isLocalAddress(address) else {
                    return .failure(SetupRefusal(403, "\(provider.title) must run on this Mac or the local network"))
                }
                request["baseURL"] = address
            }
            return .success(request)
        }
        if object["baseURL"] != nil {
            return .failure(SetupRefusal(403, "\(provider.title) always uses its own address; custom addresses are added by the user in Dictator → Model"))
        }
        guard let key = (object["apiKey"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            return .failure(SetupRefusal(400, "give the API key the user created at \(provider.keyPage)"))
        }
        request["apiKey"] = key
        return .success(request)
    }
}

public enum SetupCooldown {
    public static let first: TimeInterval = 60
    public static let longest: TimeInterval = 3600

    public static func remaining(count: Int, last: Date?, now: Date) -> TimeInterval? {
        guard count > 0, let last else {
            return nil
        }
        let wait = min(longest, first * pow(2, Double(min(count, 12) - 1)))
        let left = wait - now.timeIntervalSince(last)
        return left > 0 ? left.rounded(.up) : nil
    }

    public static func reply(_ wait: TimeInterval, _ reason: String) -> (Int, [String: Any]) {
        return (429, ["error": "\(reason); try again in \(Int(wait)) s", "retryAfter": Int(wait)])
    }
}

public final class SetupPromptLimiter {
    public static let shared = SetupPromptLimiter()
    private let lock = NSLock()
    private var shown: [String: (count: Int, last: Date)] = [:]
    public var persist: (([String: Any]) -> Void)?

    public init() {
    }

    public func restore(_ state: [String: Any]) {
        lock.lock()
        for (target, value) in state {
            guard let entry = value as? [String: Any], let count = (entry["count"] as? NSNumber)?.intValue, let last = (entry["last"] as? NSNumber)?.doubleValue else { continue }
            shown[target] = (count, Date(timeIntervalSince1970: last))
        }
        lock.unlock()
    }

    public func allow(_ target: String, now: Date = Date()) -> TimeInterval? {
        lock.lock()
        let previous = shown[target]
        if let wait = SetupCooldown.remaining(count: previous?.count ?? 0, last: previous?.last, now: now) {
            lock.unlock()
            return wait
        }
        shown[target] = ((previous?.count ?? 0) + 1, now)
        let state: [String: Any] = shown.mapValues { ["count": $0.count, "last": $0.last.timeIntervalSince1970] }
        let persist = self.persist
        lock.unlock()
        persist?(state)
        return nil
    }
}

public struct SetupRefusal: Error, Equatable {
    public let status: Int
    public let message: String

    public init(_ status: Int, _ message: String) {
        self.status = status
        self.message = message
    }
}

public enum SetupPlugins {
    public static func name(_ id: String) -> String {
        return HarnessPlugins.all.first { $0.id == id }?.name ?? PluginLibrary.builtIn.first { $0.id == id }?.name ?? id
    }

    public static func kind(_ id: String) -> String? {
        if HarnessPlugins.all.contains(where: { $0.id == id }) {
            return "vm"
        }
        if PluginLibrary.builtIn.contains(where: { $0.id == id }) {
            return "integration"
        }
        return nil
    }
}

extension ClientServer {
    static let setupRefusal = "The Dictator setup tool can only read the setup report and run setup steps. Messages, Telegram actions, Lockdown, pairing approval and permissions stay with the user in Dictator and Telegram."

    func handleSetup(_ request: HTTPRequest, writer: SocketWriter) -> Bool {
        guard request.path == "/v1/setup" || request.path.hasPrefix("/v1/setup/") else {
            return false
        }
        guard let setup else {
            writer.respondJSON(status: 404, ["error": "the setup report is only available while the Dictator app is running"])
            return true
        }
        if request.method == "GET", request.path == "/v1/setup" {
            writer.respondJSON(status: 200, setup.report().json)
            return true
        }
        guard request.method == "POST", let action = SetupAction.allCases.first(where: { $0.path == request.path }) else {
            writer.respondJSON(status: 404, ["error": "no setup route \(request.method) \(request.path)"])
            return true
        }
        let object: [String: Any]
        if request.body.isEmpty {
            object = [:]
        } else if let parsed = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] {
            object = parsed
        } else {
            writer.respondJSON(status: 400, ["error": "expected a json object"])
            return true
        }
        let (status, body) = setup.run(action, object)
        journal.log("setup", "\(action.rawValue): \(status)")
        writer.respondJSON(status: status, body)
        return true
    }
}
