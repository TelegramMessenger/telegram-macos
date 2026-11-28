import Foundation

public struct LocalModelHealth: Equatable {
    public enum Kind: String {
        case ok
        case notRunning
        case noModel
        case modelMissing
        case otherAddress
        case badAddress
    }

    public let kind: Kind
    public let provider: String
    public let message: String?
    public var suggestedBaseURL: String? = nil
    public var gateway: Bool = false

    public var reachable: Bool {
        return kind == .ok
    }

    public var json: [String: Any] {
        var json: [String: Any] = ["reachable": reachable, "kind": kind.rawValue, "provider": LocalModelHealth.name(provider)]
        if let message {
            json["problem"] = message
        }
        if let suggestedBaseURL {
            json["suggestedBaseURL"] = suggestedBaseURL
        }
        if gateway {
            json["gateway"] = true
        }
        return json
    }

    public static func name(_ title: String) -> String {
        return title.replacingOccurrences(of: " (local)", with: "")
    }

    public static let lmStudioPorts = [1234, 1235]

    public static func alternates(provider: LLMProvider, baseURL: String) -> [String] {
        guard provider.id == "lmstudio", var components = URLComponents(string: baseURL), let port = components.port ?? URL(string: provider.baseURL)?.port, lmStudioPorts.contains(port) else {
            return []
        }
        return lmStudioPorts.filter { $0 != port }.compactMap { other in
            components.port = other
            return components.string
        }
    }

    public static func notRunning(provider: LLMProvider, baseURL: String) -> LocalModelHealth {
        return LocalModelHealth(kind: .notRunning, provider: provider.title, message: CoreL10n.tr("modelConnection.isn.t.running.at.start.it.and.try.again", CoreL10n.argument(name(provider.title)), CoreL10n.argument(baseURL)))
    }

    public static func otherAddress(provider: LLMProvider, baseURL: String, answering: String) -> LocalModelHealth {
        let port = URL(string: baseURL)?.port.map { ":\($0)" } ?? baseURL
        return LocalModelHealth(kind: .otherAddress, provider: provider.title, message: CoreL10n.tr("modelConnection.is.answering.at.not", CoreL10n.argument(name(provider.title)), CoreL10n.argument(answering), CoreL10n.argument(port)), suggestedBaseURL: answering) //TODOLANG
    }

    public static func noModel(provider: LLMProvider) -> LocalModelHealth {
        if !provider.isLocal {
            return LocalModelHealth(kind: .noModel, provider: provider.title, message: CoreL10n.tr("modelConnection.doesn.t.list.any.models.for.this.api.key", CoreL10n.argument(name(provider.title)), CoreL10n.argument(name(provider.title))), gateway: true) //TODOLANG
        }
        let text = provider.id == "ollama" ? CoreL10n.tr("modelConnection.ollama.has.no.models.yet.run.ollama.pull.qwen3") : CoreL10n.tr("modelConnection.has.no.models.loaded.download.one.then.try.again", CoreL10n.argument(name(provider.title)))
        return LocalModelHealth(kind: .noModel, provider: provider.title, message: text)
    }

    public static func missing(provider: LLMProvider, model: String, available: [String]) -> LocalModelHealth {
        let title = name(provider.title)
        guard !provider.isLocal else {
            return LocalModelHealth(kind: .modelMissing, provider: provider.title, message: CoreL10n.tr("modelConnection.doesn.t.have.load.it.in.or.choose.another", CoreL10n.argument(title), CoreL10n.argument(model), CoreL10n.argument(title))) //TODOLANG
        }
        let near = closest(model, in: available)
        let hint = near.isEmpty ? "" : CoreL10n.tr("modelConnection.it.offers", CoreL10n.argument(near.joined(separator: ", "))) //TODOLANG
        return LocalModelHealth(kind: .modelMissing, provider: provider.title, message: CoreL10n.tr("modelConnection.doesn.t.offer.to.this.api.key.check.the", CoreL10n.argument(title), CoreL10n.argument(model), CoreL10n.argument(title), CoreL10n.argument(hint)), gateway: true) //TODOLANG
    }

    public static func badAddress(provider: LLMProvider, baseURL: String, body: Data) -> LocalModelHealth {
        let title = name(provider.title)
        let trimmed = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let page = String(decoding: body.prefix(4000), as: UTF8.self).lowercased()
        let openWebUI = page.contains("open webui") || page.contains("open-webui") || title.lowercased().replacingOccurrences(of: " ", with: "").contains("openwebui")
        if openWebUI, !trimmed.lowercased().hasSuffix("/api") {
            let suggested = trimmed + "/api"
            return LocalModelHealth(kind: .badAddress, provider: provider.title, message: CoreL10n.tr("modelConnection.answered.with.its.web.page.at.not.its.model", CoreL10n.argument(title), CoreL10n.argument(baseURL), CoreL10n.argument(suggested)), suggestedBaseURL: suggested, gateway: !provider.isLocal) //TODOLANG
        }
        return LocalModelHealth(kind: .badAddress, provider: provider.title, message: CoreL10n.tr("modelConnection.answered.at.with.something.that.isn.t.a.model", CoreL10n.argument(title), CoreL10n.argument(baseURL)), gateway: !provider.isLocal) //TODOLANG
    }

    static func closest(_ model: String, in available: [String], limit: Int = 3) -> [String] {
        let wanted = Set(tokens(model))
        guard !wanted.isEmpty else {
            return []
        }
        let scored = available.compactMap { id -> (id: String, shared: Int, distance: Int)? in
            let shared = Set(tokens(id)).intersection(wanted).count
            return shared > 0 ? (id, shared, abs(id.count - model.count)) : nil
        }
        return scored.sorted { $0.shared != $1.shared ? $0.shared > $1.shared : $0.distance < $1.distance }.prefix(limit).map(\.id)
    }

    static func tokens(_ value: String) -> [String] {
        return value.lowercased().split(whereSeparator: { "-_.:/ ".contains($0) }).map(String.init).filter { $0.count > 1 }
    }

    public static func classify(provider: LLMProvider, baseURL: String, model: String, response: (status: Int, body: Data)?) -> LocalModelHealth {
        guard let response else {
            return notRunning(provider: provider, baseURL: baseURL)
        }
        guard response.status == 200 else {
            if noModelLoaded(String(decoding: response.body.prefix(2000), as: UTF8.self)) {
                return noModel(provider: provider)
            }
            return LocalModelHealth(kind: .notRunning, provider: provider.title, message: CoreL10n.tr("modelConnection.answered.try.again.later", CoreL10n.argument(name(provider.title)), CoreL10n.argument(response.status)))
        }
        guard let object = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any] else {
            return badAddress(provider: provider, baseURL: baseURL, body: response.body)
        }
        let entries = modelEntries(object)
        guard !entries.isEmpty else {
            return noModel(provider: provider)
        }
        let wanted = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !wanted.isEmpty, !entries.contains(where: { $0.contains(where: { matches($0, wanted) }) }) {
            return missing(provider: provider, model: wanted, available: entries.compactMap(\.first))
        }
        return LocalModelHealth(kind: .ok, provider: provider.title, message: nil, gateway: !provider.isLocal)
    }

    static func matches(_ id: String, _ wanted: String) -> Bool {
        let id = id.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let wanted = wanted.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if id == wanted || id.hasPrefix(wanted + ":") || wanted.hasPrefix(id + ":") || id.hasSuffix("/" + wanted) {
            return true
        }
        let targets = Set(forms(wanted).map(canonical))
        return forms(id).contains { targets.contains(canonical($0)) }
    }

    static func canonical(_ value: String) -> String {
        return value.replacingOccurrences(of: ":", with: "-")
    }

    static func forms(_ value: String) -> [String] {
        var result = [value]
        var rest = value
        if let dot = value.firstIndex(of: "."), let slash = value.firstIndex(of: "/"), dot < slash, value[..<dot].allSatisfy({ $0.isLetter || $0 == "-" || $0 == "_" }) {
            rest = String(value[value.index(after: dot)...])
            result.append(rest)
        }
        if let slash = rest.lastIndex(of: "/") {
            result.append(String(rest[rest.index(after: slash)...]))
        }
        return result
    }

    static func modelEntries(_ object: [String: Any]) -> [[String]] {
        if let data = object["data"] as? [[String: Any]] {
            return data.compactMap { entry in
                var names = [entry["id"], entry["name"]].compactMap { $0 as? String }.filter { !$0.isEmpty }
                if let info = entry["info"] as? [String: Any], let base = info["base_model_id"] as? String, !base.isEmpty {
                    names.append(base)
                }
                return names.isEmpty ? nil : names
            }
        }
        if let models = object["models"] as? [[String: Any]] {
            return models.compactMap { entry in
                let names = [entry["name"], entry["model"], entry["id"]].compactMap { $0 as? String }.filter { !$0.isEmpty }
                return names.isEmpty ? nil : names
            }
        }
        return []
    }

    static func modelIds(_ body: Data) -> [String] {
        guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            return []
        }
        return modelEntries(object).compactMap(\.first)
    }

    static func verdict(listed: LocalModelHealth, provider: LLMProvider, model: String, response: (status: Int, body: Data)?) -> LocalModelHealth {
        guard let response else {
            return listed
        }
        if (200..<300).contains(response.status) {
            return LocalModelHealth(kind: .ok, provider: provider.title, message: nil, gateway: true)
        }
        if response.status == 401 || response.status == 403 {
            return LocalModelHealth(kind: .modelMissing, provider: provider.title, message: CoreL10n.tr("modelConnection.refused.this.api.key.for.check.the.key.in", CoreL10n.argument(name(provider.title)), CoreL10n.argument(model)), gateway: true) //TODOLANG
        }
        let text = String(decoding: response.body.prefix(4000), as: UTF8.self).lowercased()
        let unknownModel = text.contains("model") && ["not found", "does not exist", "doesn't exist", "unknown model", "not available", "no such model", "invalid model", "not supported"].contains(where: text.contains)
        if (400..<500).contains(response.status), unknownModel {
            return listed
        }
        return LocalModelHealth(kind: .ok, provider: provider.title, message: nil, gateway: true)
    }

    public static func noModelLoaded(_ text: String) -> Bool {
        let lowered = text.lowercased()
        return lowered.contains("no models loaded") || lowered.contains("no model loaded") || lowered.contains("model is not loaded") || lowered.contains("model not loaded")
    }
}

public final class LocalModelMonitor {
    public typealias Fetch = (URLRequest) -> (status: Int, body: Data)?
    public typealias Target = (provider: LLMProvider, baseURL: String, model: String, key: String)

    public static let maxAge: TimeInterval = 15
    public static let timeout: TimeInterval = 2
    public static let verdictAge: TimeInterval = 600
    public static let completionTimeout: TimeInterval = 20

    private let fetch: Fetch
    private let target: () -> Target?
    private let now: () -> Date
    private let lock = NSLock()
    private var cached: (health: LocalModelHealth, at: Date, address: String)?
    private var verdicts: [String: (health: LocalModelHealth, at: Date)] = [:]
    private var refreshing = false
    public var onRecovered: (() -> Void)?

    public init(fetch: Fetch? = nil, now: @escaping () -> Date = Date.init, target: @escaping () -> Target?) {
        self.fetch = fetch ?? LLMKeyValidator.urlSessionFetch
        self.target = target
        self.now = now
    }

    public static func watches(provider: LLMProvider?, baseURL: String) -> Bool {
        guard let provider, !provider.signIn else {
            return false
        }
        return provider.isLocal || LLMProviders.isPrivateAddress(baseURL)
    }

    public func current() -> LocalModelHealth? {
        guard let target = target() else {
            return nil
        }
        let address = LocalModelMonitor.address(target)
        lock.lock()
        let cached = self.cached.flatMap { $0.address == address ? $0 : nil }
        let stale = cached.map { now().timeIntervalSince($0.at) >= LocalModelMonitor.maxAge } ?? true
        let start = stale && !refreshing
        if start {
            refreshing = true
        }
        lock.unlock()
        if start {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard let self else {
                    return
                }
                _ = self.probe(target)
                self.lock.lock()
                self.refreshing = false
                self.lock.unlock()
            }
        }
        return cached?.health
    }

    public func check() -> LocalModelHealth? {
        guard let target = target() else {
            return nil
        }
        return probe(target)
    }

    public func note(_ health: LocalModelHealth) {
        guard let target = target() else {
            return
        }
        store(health, address: LocalModelMonitor.address(target))
    }

    private static func address(_ target: Target) -> String {
        return target.baseURL + "|" + target.model
    }

    private func probe(_ target: Target) -> LocalModelHealth {
        var health = LocalModelMonitor.probe(target, fetch: fetch)
        if health.kind == .notRunning, let answering = LocalModelMonitor.answering(target, fetch: fetch) {
            health = LocalModelHealth.otherAddress(provider: target.provider, baseURL: target.baseURL, answering: answering)
        }
        if health.kind == .modelMissing, !target.provider.isLocal {
            health = verified(target, listed: health)
        }
        store(health, address: LocalModelMonitor.address(target))
        return health
    }

    private func verified(_ target: Target, listed: LocalModelHealth) -> LocalModelHealth {
        let address = LocalModelMonitor.address(target)
        lock.lock()
        let known = verdicts[address].flatMap { now().timeIntervalSince($0.at) < LocalModelMonitor.verdictAge ? $0.health : nil }
        lock.unlock()
        if let known {
            return known
        }
        let health = LocalModelHealth.verdict(listed: listed, provider: target.provider, model: target.model, response: LocalModelMonitor.completionProbe(target, fetch: fetch))
        lock.lock()
        verdicts[address] = (health, now())
        lock.unlock()
        return health
    }

    static func completionProbe(_ target: Target, fetch: Fetch) -> (status: Int, body: Data)? {
        guard let url = URL(string: target.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/chat/completions"),
              let body = try? JSONSerialization.data(withJSONObject: ["model": target.model, "messages": [["role": "user", "content": "ping"]], "max_tokens": 1, "stream": false]) else {
            return nil
        }
        var request = URLRequest(url: url, timeoutInterval: LocalModelMonitor.completionTimeout)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (name, value) in target.provider.headers(key: target.key) {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return fetch(request)
    }

    static func probe(_ target: Target, fetch: Fetch) -> LocalModelHealth {
        guard let url = URL(string: target.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/models") else {
            return LocalModelHealth.notRunning(provider: target.provider, baseURL: target.baseURL)
        }
        var request = URLRequest(url: url, timeoutInterval: LocalModelMonitor.timeout)
        for (name, value) in target.provider.headers(key: target.key) {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return LocalModelHealth.classify(provider: target.provider, baseURL: target.baseURL, model: target.model, response: fetch(request))
    }

    public static func answering(_ target: Target, fetch: Fetch) -> String? {
        for other in LocalModelHealth.alternates(provider: target.provider, baseURL: target.baseURL) {
            let health = probe((target.provider, other, target.model, target.key), fetch: fetch)
            if health.kind != .notRunning {
                return other
            }
        }
        return nil
    }

    private func store(_ health: LocalModelHealth, address: String) {
        lock.lock()
        let previous = cached.flatMap { $0.address == address ? $0.health : nil }
        cached = (health, now(), address)
        lock.unlock()
        if health.reachable, let previous, !previous.reachable {
            onRecovered?()
        }
    }
}
