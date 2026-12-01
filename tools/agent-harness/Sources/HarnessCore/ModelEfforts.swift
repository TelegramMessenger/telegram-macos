import Foundation

public struct ReasoningLevel: Codable, Equatable {
    public let id: String
    public let title: String
    public let detail: String

    public init(id: String, title: String? = nil, detail: String? = nil) {
        self.id = id
        self.title = title ?? ModelEffortCatalog.title(id)
        self.detail = detail ?? ModelEffortCatalog.detail(id)
    }

    public var json: [String: Any] {
        return ["id": id, "title": title, "description": detail]
    }
}

public struct ModelEfforts: Codable, Equatable {
    public let levels: [ReasoningLevel]
    public let defaultLevel: String
    public let source: String
    public let thinkingBudget: Bool

    public init(levels: [ReasoningLevel], defaultLevel: String, source: String, thinkingBudget: Bool = false) {
        self.levels = levels
        self.defaultLevel = levels.contains(where: { $0.id == defaultLevel }) ? defaultLevel : ""
        self.source = source
        self.thinkingBudget = thinkingBudget
    }

    public var ids: [String] {
        return levels.map(\.id)
    }

    public static let unsupported = ModelEfforts(levels: [], defaultLevel: "", source: "none")
}

public enum ModelEffortCatalog {
    public static let order = ["none", "minimal", "low", "medium", "high", "xhigh", "max"]
    public static let apiProviders: Set<String> = ["chatgpt", "openrouter", "anthropic"]
    public static let localProviders: Set<String> = ["ollama", "lmstudio", "custom", "omniroute"]

    public static func title(_ id: String) -> String {
        switch id {
        case "none": return CoreL10n.tr("modelEfforts.none") //TODOLANG
        case "minimal": return CoreL10n.tr("modelEfforts.minimal") //TODOLANG
        case "low": return CoreL10n.tr("modelEfforts.low") //TODOLANG
        case "medium": return CoreL10n.tr("modelEfforts.medium") //TODOLANG
        case "high": return CoreL10n.tr("modelEfforts.high") //TODOLANG
        case "xhigh": return CoreL10n.tr("modelEfforts.extra.high") //TODOLANG
        case "max": return CoreL10n.tr("modelEfforts.max") //TODOLANG
        case "": return CoreL10n.tr("modelEfforts.default") //TODOLANG
        default: return id.prefix(1).uppercased() + id.dropFirst()
        }
    }

    public static func detail(_ id: String) -> String {
        switch id {
        case "none": return CoreL10n.tr("modelEfforts.answers.right.away.without.thinking") //TODOLANG
        case "minimal": return CoreL10n.tr("modelEfforts.barely.thinks.fastest.answers") //TODOLANG
        case "low": return CoreL10n.tr("modelEfforts.quick.answers.light.thinking") //TODOLANG
        case "medium": return CoreL10n.tr("modelEfforts.thinks.before.answering") //TODOLANG
        case "high": return CoreL10n.tr("modelEfforts.thinks.longer.for.hard.tasks") //TODOLANG
        case "xhigh": return CoreL10n.tr("modelEfforts.thinks.much.longer.for.complex.work") //TODOLANG
        case "max": return CoreL10n.tr("modelEfforts.thinks.as.long.as.it.needs.uses.the") //TODOLANG
        default: return ""
        }
    }

    static func sorted(_ ids: [String]) -> [String] {
        let known = order.filter { ids.contains($0) }
        return known + ids.filter { !order.contains($0) && !$0.isEmpty }
    }

    public static func parse(provider: String, body: Data) -> [String: ModelEfforts] {
        let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        var result: [String: ModelEfforts] = [:]
        if let models = object["models"] as? [[String: Any]] {
            for model in models {
                guard let id = model["slug"] as? String ?? model["id"] as? String else {
                    continue
                }
                let levels = (model["supported_reasoning_levels"] as? [[String: Any]] ?? []).compactMap { level -> ReasoningLevel? in
                    guard let effort = level["effort"] as? String, !effort.isEmpty else {
                        return nil
                    }
                    let description = (level["description"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    return ReasoningLevel(id: effort, detail: description)
                }
                result[id] = ModelEfforts(levels: levels, defaultLevel: model["default_reasoning_level"] as? String ?? "", source: "api")
            }
            return result
        }
        for model in object["data"] as? [[String: Any]] ?? [] {
            guard let id = model["id"] as? String else {
                continue
            }
            if let reasoning = model["reasoning"] as? [String: Any], let supported = reasoning["supported_efforts"] as? [String] {
                let ids = sorted(supported)
                result[id] = ModelEfforts(levels: ids.map { ReasoningLevel(id: $0) }, defaultLevel: reasoning["default_effort"] as? String ?? "", source: "api")
            } else if provider == "openrouter", model["supported_parameters"] != nil || model["reasoning"] != nil || model["pricing"] != nil {
                result[id] = ModelEfforts.unsupported
            } else if let capabilities = model["capabilities"] as? [String: Any] {
                let effort = capabilities["effort"] as? [String: Any] ?? [:]
                let supported = (effort["supported"] as? Bool ?? false) ? order.filter { ((effort[$0] as? [String: Any])?["supported"] as? Bool) == true } : []
                let thinking = (capabilities["thinking"] as? [String: Any])?["types"] as? [String: Any]
                let budget = ((thinking?["enabled"] as? [String: Any])?["supported"] as? Bool) ?? false
                if supported.isEmpty && budget {
                    result[id] = ModelEfforts(levels: ["low", "medium", "high"].map { ReasoningLevel(id: $0) }, defaultLevel: "low", source: "api", thinkingBudget: true)
                } else {
                    result[id] = ModelEfforts(levels: supported.map { ReasoningLevel(id: $0) }, defaultLevel: anthropicDefault(id), source: "api", thinkingBudget: budget)
                }
            }
        }
        return result
    }

    static func anthropicDefault(_ model: String) -> String {
        let id = model.lowercased()
        return id.contains("opus-5-5") || id.contains("haiku-5-5") || id.contains("opus-5.5") || id.contains("haiku-5.5") ? "medium" : "high"
    }

    public static func table(provider: String, model: String) -> ModelEfforts? {
        let id = (model.split(separator: "/").last.map(String.init) ?? model).lowercased()
        if localProviders.contains(provider) || provider.hasPrefix("custom") {
            return ModelEfforts.unsupported
        }
        switch provider {
        case "anthropic":
            let full = ["low", "medium", "high", "xhigh", "max"]
            if ["claude-fable-5", "claude-mythos-5", "claude-opus-5", "claude-opus-4-8", "claude-opus-4-7", "claude-sonnet-5", "claude-haiku-5"].contains(where: { id.hasPrefix($0) }) {
                return ModelEfforts(levels: full.map { ReasoningLevel(id: $0) }, defaultLevel: anthropicDefault(id), source: "table")
            }
            if id.hasPrefix("claude-opus-4-6") || id.hasPrefix("claude-sonnet-4-6") {
                return ModelEfforts(levels: ["low", "medium", "high", "max"].map { ReasoningLevel(id: $0) }, defaultLevel: "high", source: "table", thinkingBudget: true)
            }
            if id.hasPrefix("claude-opus-4-5") {
                return ModelEfforts(levels: ["low", "medium", "high"].map { ReasoningLevel(id: $0) }, defaultLevel: "high", source: "table", thinkingBudget: true)
            }
            return nil
        case "openai":
            if id.range(of: #"^o[134](-|$)"#, options: .regularExpression) != nil {
                return ModelEfforts(levels: ["low", "medium", "high"].map { ReasoningLevel(id: $0) }, defaultLevel: "medium", source: "table")
            }
            if ["gpt-5", "gpt-5-mini", "gpt-5-nano"].contains(id) {
                return ModelEfforts(levels: ["minimal", "low", "medium", "high"].map { ReasoningLevel(id: $0) }, defaultLevel: "medium", source: "table")
            }
            if id == "gpt-5.1" {
                return ModelEfforts(levels: ["none", "low", "medium", "high"].map { ReasoningLevel(id: $0) }, defaultLevel: "none", source: "table")
            }
            if id.hasPrefix("gpt-4") {
                return ModelEfforts.unsupported
            }
            return nil
        case "xai":
            if id.hasPrefix("grok-3-mini") {
                return ModelEfforts(levels: ["low", "high"].map { ReasoningLevel(id: $0) }, defaultLevel: "low", source: "table")
            }
            return ModelEfforts.unsupported
        default:
            return nil
        }
    }

    public static func resolve(_ requested: String, efforts: ModelEfforts?) -> String {
        guard let efforts, !requested.isEmpty else {
            return requested
        }
        guard !efforts.levels.isEmpty else {
            return ""
        }
        if efforts.ids.contains(requested) {
            return requested
        }
        guard let wanted = order.firstIndex(of: requested) else {
            return efforts.defaultLevel
        }
        let ranked = efforts.ids.compactMap { id in order.firstIndex(of: id).map { (id, abs($0 - wanted), $0) } }
        return ranked.min(by: { $0.1 != $1.1 ? $0.1 < $1.1 : $0.2 < $1.2 })?.0 ?? efforts.defaultLevel
    }

    public static func effective(_ requested: String, efforts: ModelEfforts?) -> String {
        let resolved = resolve(requested, efforts: efforts)
        return resolved.isEmpty ? efforts?.defaultLevel ?? "" : resolved
    }
}

public final class ModelEffortStore {
    private let lock = NSLock()
    private var byProvider: [String: [String: ModelEfforts]] = [:]
    private var fetchedAt: [String: Date] = [:]
    public static let refreshInterval: TimeInterval = 600

    public init() {}

    public func store(_ efforts: [String: ModelEfforts], provider: String, now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        if !efforts.isEmpty {
            byProvider[provider] = efforts
        }
        fetchedAt[provider] = now
    }

    public func efforts(provider: String, model: String) -> ModelEfforts? {
        lock.lock()
        let listed = byProvider[provider]?[model]
        lock.unlock()
        return listed ?? ModelEffortCatalog.table(provider: provider, model: model)
    }

    public func needsFetch(provider: String, model: String, now: Date = Date()) -> Bool {
        guard ModelEffortCatalog.apiProviders.contains(provider) else {
            return false
        }
        lock.lock()
        defer { lock.unlock() }
        if byProvider[provider]?[model] != nil, let fetched = fetchedAt[provider], now.timeIntervalSince(fetched) < 6 * 3600 {
            return false
        }
        guard let fetched = fetchedAt[provider] else {
            return true
        }
        return now.timeIntervalSince(fetched) >= ModelEffortStore.refreshInterval
    }

    public func markFetching(provider: String, now: Date = Date()) {
        lock.lock()
        fetchedAt[provider] = now
        lock.unlock()
    }
}
