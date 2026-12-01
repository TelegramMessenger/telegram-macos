import Foundation

public struct LLMProvider: Equatable {
    public let id: String
    public let title: String
    public let baseURL: String
    public let defaultModel: String
    public let preferredModels: [String]
    public let keyPage: String
    public var isLocal: Bool = false
    public var signIn: Bool = false
    public var isCustom: Bool = false
    public var publicModelList: Bool = false

    public static let localKey = "local"

    public func headers(key: String) -> [(String, String)] {
        if isCustom && (key.isEmpty || key == LLMProvider.localKey) {
            return []
        }
        var headers = [("Authorization", "Bearer \(key)")]
        switch id {
        case "anthropic":
            headers.append(("x-api-key", key))
            headers.append(("anthropic-version", "2023-06-01"))
        case "openrouter":
            headers.append(("HTTP-Referer", "https://telegram.org"))
            headers.append(("X-Title", "Telegram Dictator"))
        default:
            break
        }
        return headers
    }

    public func pickModel(from available: [String]) -> String {
        let set = Set(available)
        if set.contains(defaultModel) {
            return defaultModel
        }
        if let preferred = preferredModels.first(where: set.contains) {
            return preferred
        }
        for prefix in preferredModels {
            if let match = available.sorted(by: >).first(where: { $0.hasPrefix(prefix) }) {
                return match
            }
        }
        if signIn, let first = available.first {
            return first
        }
        if isLocal, let first = available.sorted().first(where: { !$0.contains("embed") }) ?? available.first {
            return first
        }
        return defaultModel
    }

    public var json: [String: Any] {
        ["id": id, "title": title, "keyPage": keyPage, "defaultModel": defaultModel, "local": isLocal, "signIn": signIn, "custom": isCustom, "baseURL": isLocal || isCustom ? baseURL : ""]
    }
}

public struct CustomLLMEndpoint: Codable, Equatable {
    public var id: String
    public var name: String
    public var baseURL: String
    public var model: String
    public var hasKey: Bool

    public init(id: String, name: String, baseURL: String, model: String, hasKey: Bool) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.model = model
        self.hasKey = hasKey
    }
}

public enum LLMProviders {
    public static let all: [LLMProvider] = [
        LLMProvider(
            id: "openrouter",
            title: "OpenRouter",
            baseURL: "https://openrouter.ai/api/v1",
            defaultModel: "anthropic/claude-sonnet-5.5",
            preferredModels: ["anthropic/claude-sonnet-5.5", "anthropic/claude-opus-5.5", "openai/gpt-5", "anthropic/claude-sonnet"],
            keyPage: "https://openrouter.ai/keys"
        ),
        LLMProvider(
            id: "anthropic",
            title: "Claude (Anthropic)",
            baseURL: "https://api.anthropic.com/v1",
            defaultModel: "claude-sonnet-5-5",
            preferredModels: ["claude-sonnet-5-5", "claude-opus-5-5", "claude-sonnet", "claude-opus"],
            keyPage: "https://console.anthropic.com/settings/keys"
        ),
        LLMProvider(
            id: "openai",
            title: CoreL10n.tr("lLMProviders.openai.api.key"),
            baseURL: "https://api.openai.com/v1",
            defaultModel: "gpt-5",
            preferredModels: ["gpt-5.5", "gpt-5.1", "gpt-5", "gpt-4.1", "gpt-4o"],
            keyPage: "https://platform.openai.com/api-keys"
        ),
        LLMProvider(
            id: "chatgpt",
            title: CoreL10n.tr("lLMProviders.chatgpt.plan.sign.in"),
            baseURL: "https://api.openai.com/v1",
            defaultModel: "",
            preferredModels: ["gpt-6.1-sol", "gpt-6.1", "gpt-6", "gpt-5.5", "gpt-5"],
            keyPage: "https://chatgpt.com/#settings/Usage",
            signIn: true
        ),
        LLMProvider(
            id: "xai",
            title: "Grok (xAI)",
            baseURL: "https://api.x.ai/v1",
            defaultModel: "grok-4",
            preferredModels: ["grok-4", "grok-4-fast", "grok-3"],
            keyPage: "https://console.x.ai"
        ),
        LLMProvider(
            id: "ollama-cloud",
            title: "Ollama Cloud",
            baseURL: "https://ollama.com/v1",
            defaultModel: "glm-5.3",
            preferredModels: ["glm-5.3", "kimi-k3", "deepseek-v4.1-flash", "gpt-oss:120b"],
            keyPage: "https://ollama.com/settings/keys",
            publicModelList: true
        ),
        LLMProvider(
            id: "ollama",
            title: CoreL10n.tr("lLMProviders.ollama.local"),
            baseURL: "http://127.0.0.1:11434/v1",
            defaultModel: "",
            preferredModels: ["qwen3", "gpt-oss", "llama3.3", "gemma3", "mistral", "llama3"],
            keyPage: "https://ollama.com/download",
            isLocal: true
        ),
        LLMProvider(
            id: "lmstudio",
            title: CoreL10n.tr("lLMProviders.lm.studio.local"),
            baseURL: "http://127.0.0.1:1234/v1",
            defaultModel: "",
            preferredModels: ["qwen3", "openai/gpt-oss", "gpt-oss", "llama-3.3", "gemma-3", "mistral"],
            keyPage: "https://lmstudio.ai",
            isLocal: true
        )
    ]

    public static let customId = "custom"

    public static let customTemplate: LLMProvider = {
        var provider = LLMProvider(id: customId, title: CoreL10n.tr("lLMProviders.custom.openai.compatible"), baseURL: "", defaultModel: "", preferredModels: [], keyPage: "") //TODOLANG
        provider.isCustom = true
        return provider
    }()

    public static let omniRouteId = "omniroute"
    public static let omniRouteName = "OmniRoute"

    public static let omniRouteTemplate: LLMProvider = {
        var provider = LLMProvider(id: omniRouteId, title: CoreL10n.tr("lLMProviders.omniroute.ai.gateway"), baseURL: "http://127.0.0.1:20128/v1", defaultModel: "", preferredModels: [], keyPage: "https://github.com/diegosouzapw/OmniRoute") //TODOLANG
        provider.isCustom = true
        return provider
    }()

    public static func isCustomId(_ id: String) -> Bool {
        return id == customId || id.hasPrefix(customId + "-")
    }

    public static func custom(_ endpoint: CustomLLMEndpoint) -> LLMProvider {
        var provider = LLMProvider(id: endpoint.id, title: endpoint.name, baseURL: endpoint.baseURL, defaultModel: endpoint.model, preferredModels: endpoint.model.isEmpty ? [] : [endpoint.model], keyPage: "")
        provider.isCustom = true
        return provider
    }

    public static func customAddress(_ value: String) -> String? {
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in ["/chat/completions", "/completions", "/models"] where text.lowercased().hasSuffix(suffix) {
            text = String(text.dropLast(suffix.count))
        }
        while text.hasSuffix("/") {
            text.removeLast()
        }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), let host = url.host, !host.isEmpty, url.query == nil else {
            return nil
        }
        guard scheme == "https" || (scheme == "http" && isPrivateAddress(text)) else {
            return nil
        }
        return text
    }

    public static func isPrivateAddress(_ value: String) -> Bool {
        guard let host = URL(string: value)?.host?.lowercased() else {
            return false
        }
        if isLocalAddress(value) || host.hasSuffix(".local") {
            return true
        }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, host.split(separator: ".").count == 4 else {
            return false
        }
        return parts[0] == 10 || (parts[0] == 192 && parts[1] == 168) || (parts[0] == 172 && (16 ... 31).contains(parts[1])) || parts[0] == 127
    }

    public static func isLocalAddress(_ value: String) -> Bool {
        guard let url = URL(string: value), url.scheme == "http" || url.scheme == "https", let host = url.host?.lowercased() else {
            return false
        }
        return host == "127.0.0.1" || host == "localhost" || host == "::1"
    }

    public static func provider(id: String) -> LLMProvider? {
        all.first { $0.id == id }
    }

    public static func explain(_ reply: String, provider: LLMProvider?) -> String {
        guard reply.count < 600 else {
            return reply
        }
        let title = provider?.title ?? "The model provider"
        let lowered = reply.lowercased()
        if lowered.contains("credits exhausted") || lowered.contains("insufficient_quota") || (lowered.contains("http 402") && (lowered.contains("credit") || lowered.contains("billing"))) {
            return "\(title) is out of credits, so I can't answer right now. Add credits to your account or paste another key in Dictator → Model\(provider.flatMap { $0.keyPage.isEmpty ? nil : " (\($0.keyPage))" } ?? "")." //TODOLANG
        }
        if lowered.contains("http 401") && (lowered.contains("key") || lowered.contains("auth")) {
            return "\(title) rejected the model key. Paste a working key in Dictator → Model\(provider.flatMap { $0.keyPage.isEmpty ? nil : " (\($0.keyPage))" } ?? "")." //TODOLANG
        }
        if lowered.contains("http 429") && lowered.contains("rate") {
            return "\(title) is rate limiting requests. Try again in a minute." //TODOLANG
        }
        return reply
    }

    public static func provider(baseURL: String) -> LLMProvider? {
        let normalized = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return all.first { $0.baseURL == normalized }
    }
}

public enum KeyValidation: Equatable {
    case valid(model: String)
    case rejected(String)
    case unreachable(String)
}

public struct LLMKeyValidator {
    public typealias Fetch = (URLRequest) -> (status: Int, body: Data)?

    private let fetch: Fetch

    public init(fetch: Fetch? = nil) {
        self.fetch = fetch ?? LLMKeyValidator.urlSessionFetch
    }

    public func models(baseURL: String, provider: LLMProvider, key: String) -> Result<[String], HarnessFailure> {
        return modelsAndEfforts(baseURL: baseURL, provider: provider, key: key).map(\.ids)
    }

    public func modelsAndEfforts(baseURL: String, provider: LLMProvider, key: String) -> Result<(ids: [String], efforts: [String: ModelEfforts]), HarnessFailure> {
        guard let url = URL(string: baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/models") else {
            return .failure(HarnessFailure(CoreL10n.message("modelConnection.bad.provider.address")))
        }
        var request = URLRequest(url: url, timeoutInterval: 15)
        for (name, value) in provider.headers(key: key) {
            request.setValue(value, forHTTPHeaderField: name)
        }
        guard let response = fetch(request) else {
            return .failure(HarnessFailure(provider.isLocal ? CoreL10n.message("modelConnection.isn.t.running.at.start.it.and.try.again", provider.title, baseURL) : CoreL10n.message("modelConnection.couldn.t.reach.check.the.internet.connection", provider.title)))
        }
        guard response.status == 200 else {
            return .failure(HarnessFailure(response.status == 401 || response.status == 403 ? CoreL10n.message("modelConnection.rejected.this.key", provider.title) : CoreL10n.message("modelConnection.answered.try.again.later", provider.title, response.status)))
        }
        return .success((ResponsesBridge.modelIds(fromResponse: response.body), ModelEffortCatalog.parse(provider: provider.id, body: response.body)))
    }

    public func validateLocal(provider: LLMProvider, baseURL: String) -> KeyValidation {
        guard LLMProviders.isLocalAddress(baseURL) else {
            return .rejected(CoreL10n.tr("modelConnection.local.models.must.run.on.this.mac.127.0"))
        }
        switch models(baseURL: baseURL, provider: provider, key: LLMProvider.localKey) {
        case let .failure(error):
            return .unreachable(error.localizedMessage)
        case let .success(ids) where ids.isEmpty:
            return .rejected(provider.id == "ollama" ? CoreL10n.tr("modelConnection.ollama.has.no.models.yet.run.ollama.pull.qwen3") : CoreL10n.tr("modelConnection.has.no.models.loaded.download.one.then.try.again", CoreL10n.argument(provider.title)))
        case let .success(ids):
            return .valid(model: provider.pickModel(from: ids))
        }
    }

    public func validate(provider: LLMProvider, key: String) -> KeyValidation {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 8, trimmed.count <= 512, !trimmed.contains(where: { $0.isWhitespace || $0.isNewline }) else {
            return .rejected(CoreL10n.tr("modelConnection.this.doesn.t.look.like.an.api.key"))
        }
        guard let url = URL(string: provider.baseURL + "/models") else {
            return .unreachable(CoreL10n.tr("modelConnection.bad.provider.address"))
        }
        var request = URLRequest(url: url, timeoutInterval: 15)
        for (name, value) in provider.headers(key: trimmed) {
            request.setValue(value, forHTTPHeaderField: name)
        }
        guard let response = fetch(request) else {
            return .unreachable(CoreL10n.tr("modelConnection.couldn.t.reach.check.the.internet.connection", CoreL10n.argument(provider.title)))
        }
        switch response.status {
        case 200:
            let object = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any]
            let ids = (object?["data"] as? [[String: Any]])?.compactMap { $0["id"] as? String } ?? []
            let model = provider.pickModel(from: ids)
            return provider.publicModelList ? probeKey(provider: provider, key: trimmed, model: model) : .valid(model: model)
        case 401, 403:
            return .rejected(CoreL10n.tr("modelConnection.rejected.this.key", CoreL10n.argument(provider.title)))
        default:
            return .unreachable(CoreL10n.tr("modelConnection.answered.try.again.later", CoreL10n.argument(provider.title), CoreL10n.argument(response.status)))
        }
    }

    private func probeKey(provider: LLMProvider, key: String, model: String) -> KeyValidation {
        guard let url = URL(string: provider.baseURL + "/chat/completions") else {
            return .unreachable(CoreL10n.tr("modelConnection.bad.provider.address"))
        }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (name, value) in provider.headers(key: key) {
            request.setValue(value, forHTTPHeaderField: name)
        }
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["model": model, "messages": [["role": "user", "content": "Hi"]], "max_tokens": 1])
        guard let response = fetch(request) else {
            return .unreachable(CoreL10n.tr("modelConnection.couldn.t.reach.check.the.internet.connection", CoreL10n.argument(provider.title)))
        }
        switch response.status {
        case 200, 402, 429:
            return .valid(model: model)
        case 401, 403:
            return .rejected(CoreL10n.tr("modelConnection.rejected.this.key", CoreL10n.argument(provider.title)))
        default:
            return .unreachable(CoreL10n.tr("modelConnection.answered.try.again.later", CoreL10n.argument(provider.title), CoreL10n.argument(response.status)))
        }
    }

    public func validateCustom(baseURL: String, model: String, key: String?) -> KeyValidation {
        let host = URL(string: baseURL)?.host ?? baseURL
        let provider = LLMProviders.custom(CustomLLMEndpoint(id: LLMProviders.customId, name: host, baseURL: baseURL, model: model, hasKey: key != nil))
        let headers = provider.headers(key: key ?? "")
        guard let url = URL(string: baseURL + "/models") else {
            return .rejected(CoreL10n.tr("modelConnection.enter.the.endpoint.s.address.like.https.api.example")) //TODOLANG
        }
        var listing = URLRequest(url: url, timeoutInterval: 15)
        for (name, value) in headers {
            listing.setValue(value, forHTTPHeaderField: name)
        }
        guard let listed = fetch(listing) else {
            return .unreachable(CoreL10n.tr("modelConnection.couldn.t.reach.check.the.address.and.the.connection", CoreL10n.argument(host))) //TODOLANG
        }
        switch listed.status {
        case 200:
            if !model.isEmpty {
                return .valid(model: model)
            }
            let ids = ResponsesBridge.modelIds(fromResponse: listed.body)
            guard let first = ids.first(where: { !$0.lowercased().contains("embed") }) ?? ids.first else {
                return .rejected(CoreL10n.tr("modelConnection.lists.no.models.enter.the.model.name", CoreL10n.argument(host))) //TODOLANG
            }
            return .valid(model: first)
        case 401, 403:
            return .rejected(key == nil ? CoreL10n.tr("modelConnection.needs.an.api.key", CoreL10n.argument(host)) : CoreL10n.tr("modelConnection.rejected.this.api.key", CoreL10n.argument(host))) //TODOLANG
        default:
            break
        }
        guard !model.isEmpty else {
            return .rejected(CoreL10n.tr("modelConnection.doesn.t.list.its.models.http.enter.the.model", CoreL10n.argument(host), CoreL10n.argument(listed.status))) //TODOLANG
        }
        guard let completions = URL(string: baseURL + "/chat/completions") else {
            return .rejected(CoreL10n.tr("modelConnection.enter.the.endpoint.s.address.like.https.api.example")) //TODOLANG
        }
        var probe = URLRequest(url: completions, timeoutInterval: 30)
        probe.httpMethod = "POST"
        probe.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (name, value) in headers {
            probe.setValue(value, forHTTPHeaderField: name)
        }
        probe.httpBody = try? JSONSerialization.data(withJSONObject: ["model": model, "messages": [["role": "user", "content": "Hi"]], "max_tokens": 1])
        guard let answered = fetch(probe) else {
            return .unreachable(CoreL10n.tr("modelConnection.couldn.t.reach.check.the.address.and.the.connection", CoreL10n.argument(host))) //TODOLANG
        }
        switch answered.status {
        case 200:
            return .valid(model: model)
        case 401, 403:
            return .rejected(key == nil ? CoreL10n.tr("modelConnection.needs.an.api.key", CoreL10n.argument(host)) : CoreL10n.tr("modelConnection.rejected.this.api.key", CoreL10n.argument(host))) //TODOLANG
        case 404:
            return .rejected(CoreL10n.tr("modelConnection.there.s.no.openai.compatible.api.at.the.address", CoreL10n.argument(baseURL))) //TODOLANG
        default:
            let object = (try? JSONSerialization.jsonObject(with: answered.body)) as? [String: Any]
            let message = ((object?["error"] as? [String: Any])?["message"] as? String) ?? (object?["error"] as? String) ?? (object?["message"] as? String)
            return .rejected("\(host) answered \(answered.status)" + (message.map { ": \($0.prefix(200))" } ?? ".")) //TODOLANG
        }
    }

    static func fetchWait(_ request: URLRequest) -> TimeInterval {
        return min(max(request.timeoutInterval, 1), 60) + 5
    }

    static func urlSessionFetch(_ request: URLRequest) -> (status: Int, body: Data)? {
        let done = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var result: (Int, Data)?
        let task = URLSession.shared.dataTask(with: request) { data, response, _ in
            if let response = response as? HTTPURLResponse {
                lock.lock()
                result = (response.statusCode, data ?? Data())
                lock.unlock()
            }
            done.signal()
        }
        task.resume()
        if done.wait(timeout: .now() + fetchWait(request)) == .timedOut {
            task.cancel()
        }
        lock.lock()
        defer { lock.unlock() }
        return result
    }
}
