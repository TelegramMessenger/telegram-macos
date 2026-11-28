import Foundation

public enum LLMDecision: Equatable {
    case forward(path: String, body: Data, rewrittenModel: String?)
    case reject(status: Int, message: String)
}

public struct LLMPolicy {
    public static let allowedPaths: Set<String> = ["chat/completions", "embeddings", "models", "generation", "key"]

    public let defaultModel: String
    public let allowedModels: Set<String>
    public let maxTokens: Int
    public let effort: String
    public let provider: String
    public let lanes: [AgentLane: LaneRoute]

    public struct LaneRoute: Equatable {
        public let model: String
        public let effort: String

        public init(model: String, effort: String) {
            self.model = model
            self.effort = effort
        }
    }

    public init(defaultModel: String, allowedModels: [String], maxTokens: Int, effort: String = "", provider: String = "", lanes: [AgentLane: LaneRoute] = [:]) {
        self.defaultModel = defaultModel
        self.allowedModels = Set(allowedModels + [defaultModel] + lanes.values.map(\.model))
        self.maxTokens = maxTokens
        self.effort = effort
        self.provider = provider
        self.lanes = lanes
    }

    public static func lanes(_ config: HarnessConfig) -> [AgentLane: LaneRoute] {
        var routes: [AgentLane: LaneRoute] = [:]
        for lane in AgentLane.allCases {
            let route = config.lane(lane)
            routes[lane] = LaneRoute(model: route.model, effort: route.effort)
        }
        return routes
    }

    static func applyEffort(_ effort: String, provider: String, maxTokens: Int, efforts: ModelEfforts? = nil, to object: inout [String: Any]) {
        if let efforts, efforts.levels.isEmpty, ["openai", "xai"].contains(provider) {
            object.removeValue(forKey: "reasoning_effort")
        }
        if let efforts, !efforts.levels.isEmpty, let sent = object["reasoning_effort"] as? String, !efforts.ids.contains(sent) {
            object["reasoning_effort"] = ModelEffortCatalog.resolve(sent, efforts: efforts)
        }
        let effort = ModelEffortCatalog.resolve(effort, efforts: efforts)
        guard !effort.isEmpty else {
            return
        }
        switch provider {
        case "openrouter":
            object["reasoning"] = ["effort": effort]
        case "openai", "xai", "chatgpt":
            object["reasoning_effort"] = effort
        case "anthropic":
            if let efforts, !efforts.thinkingBudget {
                object["output_config"] = ["effort": effort]
                return
            }
            guard effort != "low" else {
                object.removeValue(forKey: "thinking")
                return
            }
            let budget = min(effort == "medium" ? 4000 : 12000, maxTokens - 1024)
            if budget >= 1024 {
                object["thinking"] = ["type": "enabled", "budget_tokens": budget]
                object.removeValue(forKey: "temperature")
            }
        default:
            break
        }
    }

    static func raisesDisabledReasoning(_ efforts: ModelEfforts?, requested: String) -> Bool {
        guard let efforts, !efforts.levels.isEmpty else {
            return true
        }
        return !efforts.ids.contains(requested)
    }

    static func disablesReasoning(_ value: Any?) -> Bool {
        guard let reasoning = value as? [String: Any] else {
            return false
        }
        return reasoning["enabled"] as? Bool == false || reasoning["exclude"] as? Bool == true && reasoning["effort"] == nil || ["none", "minimal"].contains(reasoning["effort"] as? String ?? "") || (reasoning["max_tokens"] as? NSNumber)?.intValue == 0
    }

    public func decide(path: String, method: String, body: Data, efforts: (String) -> ModelEfforts? = { _ in nil }) -> LLMDecision {
        guard path.hasPrefix("/llm/v1/") else {
            return .reject(status: 404, message: "unknown llm route")
        }
        let upstreamPath = String(path.dropFirst("/llm/v1/".count))
        let isAllowed = LLMPolicy.allowedPaths.contains(where: { upstreamPath == $0 || upstreamPath.hasPrefix($0 + "/") })
        guard isAllowed, !upstreamPath.contains(".."), provider != "chatgpt" || ["chat/completions", "models"].contains(upstreamPath) else {
            return .reject(status: 403, message: "llm endpoint \(upstreamPath) is not allowed by the harness")
        }
        guard method == "POST", upstreamPath == "chat/completions" else {
            return .forward(path: upstreamPath, body: body, rewrittenModel: nil)
        }
        guard var object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            return .reject(status: 400, message: "request body is not a json object")
        }
        var rewrittenModel: String?
        let requested = object["model"] as? String ?? ""
        let lane = AgentLane.route(requested).flatMap { lanes[$0] }
        if let lane {
            object["model"] = lane.model
        } else if !allowedModels.contains(requested) {
            object["model"] = defaultModel
            rewrittenModel = requested
        }
        for key in ["max_tokens", "max_completion_tokens"] {
            if let value = (object[key] as? NSNumber)?.intValue, value > maxTokens {
                object[key] = maxTokens
            }
        }
        if object["max_tokens"] == nil && object["max_completion_tokens"] == nil {
            object["max_tokens"] = maxTokens
        }
        let modelEfforts = efforts(object["model"] as? String ?? "")
        let lowest = modelEfforts?.ids.first ?? "low"
        let sentEffort = (object["reasoning"] as? [String: Any])?["effort"] as? String ?? object["reasoning_effort"] as? String ?? "none"
        if provider == "openrouter", LLMPolicy.disablesReasoning(object["reasoning"]) || ["none", "minimal"].contains(object["reasoning_effort"] as? String ?? ""), LLMPolicy.raisesDisabledReasoning(modelEfforts, requested: sentEffort) {
            object.removeValue(forKey: "reasoning_effort")
            object["reasoning"] = ["effort": lowest]
        }
        if provider == "chatgpt", LLMPolicy.disablesReasoning(object["reasoning"]) || ["none", "minimal"].contains(object["reasoning_effort"] as? String ?? "") {
            object.removeValue(forKey: "reasoning")
            object["reasoning_effort"] = LLMPolicy.raisesDisabledReasoning(modelEfforts, requested: sentEffort) ? lowest : sentEffort
        }
        LLMPolicy.applyEffort(lane?.effort ?? effort, provider: provider, maxTokens: maxTokens, efforts: modelEfforts, to: &object)
        if provider == "openrouter" {
            if object["reasoning"] == nil, let requestedEffort = object["reasoning_effort"] as? String {
                object["reasoning"] = ["effort": requestedEffort]
            }
            object.removeValue(forKey: "reasoning_effort")
        }
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? body
        return .forward(path: upstreamPath, body: data, rewrittenModel: rewrittenModel)
    }
}

public final class UsageCounter {
    public static let unlimited = 0

    public static func isValid(limit: Int) -> Bool {
        return limit == unlimited || (10 ... 100_000).contains(limit)
    }

    public static func isLooser(_ limit: Int, than current: Int) -> Bool {
        if limit == unlimited {
            return current != unlimited
        }
        return current != unlimited && limit > current
    }

    public static func describe(limit: Int) -> String {
        return limit == unlimited ? "unlimited" : "\(limit)"
    }

    private let url: URL?
    private var limit: Int
    private let lock = NSLock()
    private var day: String
    private var count: Int

    public init(url: URL?, limit: Int, now: Date = Date()) {
        self.url = url
        self.limit = limit
        let today = UsageCounter.dayString(now)
        if let url, let data = try? Data(contentsOf: url), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], object["day"] as? String == today {
            day = today
            count = object["count"] as? Int ?? 0
        } else {
            day = today
            count = 0
        }
    }

    public var currentLimit: Int {
        lock.lock()
        defer { lock.unlock() }
        return limit
    }

    public func updateLimit(_ value: Int) {
        lock.lock()
        limit = value
        lock.unlock()
    }

    public static func usedToday(url: URL, now: Date = Date()) -> Int {
        guard let data = try? Data(contentsOf: url), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], object["day"] as? String == dayString(now) else {
            return 0
        }
        return object["count"] as? Int ?? 0
    }

    public func consume(now: Date = Date()) -> (allowed: Bool, count: Int) {
        lock.lock()
        defer { lock.unlock() }
        let today = UsageCounter.dayString(now)
        if today != day {
            day = today
            count = 0
        }
        guard limit == UsageCounter.unlimited || count < limit else {
            return (false, count)
        }
        count += 1
        if let url, let data = try? JSONSerialization.data(withJSONObject: ["day": day, "count": count]) {
            try? data.write(to: url, options: .atomic)
        }
        return (true, count)
    }

    private static func dayString(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }
}
