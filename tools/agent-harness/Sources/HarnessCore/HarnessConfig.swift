import Foundation

public struct HarnessConfig: Codable, Equatable {
    public var model: String
    public var allowedModels: [String]
    public var llmBaseURL: String
    public var dailyRequestLimit: Int
    public var maxTokens: Int
    public var toolsets: [String]
    public var cpus: Int
    public var memoryMB: UInt64
    public var diskGB: UInt64
    public var hermesChannel: String
    public var provider: String = "openrouter"
    public var paired = false
    public var pairingSeal = ""
    public var providerConfigured = false
    public var internet = true
    public var autoApprove = true
    public var reviewReports = true
    public var autoSpeed = true
    public var telegramFastPath = true
    public var telegramRouterOnDevice = false
    public var chatGPTWebSocket = true
    public var fastModel = ""
    public var providerModels: [String: String] = [:]
    public var effort = ""
    public var verbosity = ""
    public var serviceTier = ""
    public var embeddingModel = ""
    public var vmServers: [VMServer] = []
    public var retiredVMServers: [String] = []
    public var customProviders: [CustomLLMEndpoint] = []
    public var vmLocation = ""
    public var agentVersion = ""
    public var agentCommit = ""
    public var autoUpdateAgent = false
    public var agentFailedVersion = ""
    public var lockdown = false
    public var lockdownRestore: LockdownRestore?
    public var gatewayBlocked = false

    public struct LockdownRestore: Codable, Equatable {
        public var internet: Bool
        public var autoApprove: Bool

        public init(internet: Bool, autoApprove: Bool) {
            self.internet = internet
            self.autoApprove = autoApprove
        }
    }

    public mutating func applyLockdown(_ enabled: Bool) -> Bool {
        guard lockdown != enabled else {
            return false
        }
        if enabled {
            lockdownRestore = LockdownRestore(internet: internet, autoApprove: autoApprove)
            internet = false
            autoApprove = false
        } else {
            if let restore = lockdownRestore {
                internet = restore.internet
                autoApprove = restore.autoApprove
            }
            lockdownRestore = nil
        }
        lockdown = enabled
        return true
    }

    public struct VMServer: Codable, Equatable {
        public var id: String
        public var command: String
        public var args: [String]
        public var secrets: [String]

        public init(id: String, command: String, args: [String] = [], secrets: [String] = []) {
            self.id = id
            self.command = command
            self.args = args
            self.secrets = secrets
        }

        public static func isValidId(_ id: String) -> Bool {
            return id.range(of: "^[a-z0-9][a-z0-9_-]{0,31}$", options: .regularExpression) != nil && !id.replacingOccurrences(of: "-", with: "_").contains("__")
        }

        public var json: [String: Any] {
            return ["id": id, "command": command, "args": args, "secrets": secrets]
        }
    }

    public static let efforts = ["", "none", "minimal", "low", "medium", "high", "xhigh", "max"]
    public static let verbosities = ["", "low", "medium", "high"]
    public static let serviceTiers = ["", "auto", "default", "flex", "priority"]

    public var responseOptions: [String: Any] {
        var options: [String: Any] = [:]
        if provider == "chatgpt" {
            if !verbosity.isEmpty {
                options["verbosity"] = verbosity
            }
            if !serviceTier.isEmpty {
                options["service_tier"] = serviceTier
            }
        }
        return options
    }

    public static let `default` = HarnessConfig(
        model: "anthropic/claude-sonnet-5.5",
        allowedModels: [],
        llmBaseURL: "https://openrouter.ai/api/v1",
        dailyRequestLimit: UsageCounter.unlimited,
        maxTokens: 16384,
        toolsets: ["terminal", "file", "skills", "todo", "cronjob"],
        cpus: 2,
        memoryMB: 4096,
        diskGB: 16,
        hermesChannel: "stable"
    )

    public init(model: String, allowedModels: [String], llmBaseURL: String, dailyRequestLimit: Int, maxTokens: Int, toolsets: [String], cpus: Int, memoryMB: UInt64, diskGB: UInt64, hermesChannel: String) {
        self.model = model
        self.allowedModels = allowedModels
        self.llmBaseURL = llmBaseURL
        self.dailyRequestLimit = dailyRequestLimit
        self.maxTokens = maxTokens
        self.toolsets = toolsets
        self.cpus = cpus
        self.memoryMB = memoryMB
        self.diskGB = diskGB
        self.hermesChannel = hermesChannel
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = HarnessConfig.default
        model = try container.decodeIfPresent(String.self, forKey: .model) ?? fallback.model
        allowedModels = try container.decodeIfPresent([String].self, forKey: .allowedModels) ?? fallback.allowedModels
        llmBaseURL = try container.decodeIfPresent(String.self, forKey: .llmBaseURL) ?? fallback.llmBaseURL
        dailyRequestLimit = try container.decodeIfPresent(Int.self, forKey: .dailyRequestLimit) ?? fallback.dailyRequestLimit
        maxTokens = try container.decodeIfPresent(Int.self, forKey: .maxTokens) ?? fallback.maxTokens
        toolsets = try container.decodeIfPresent([String].self, forKey: .toolsets) ?? fallback.toolsets
        cpus = try container.decodeIfPresent(Int.self, forKey: .cpus) ?? fallback.cpus
        memoryMB = try container.decodeIfPresent(UInt64.self, forKey: .memoryMB) ?? fallback.memoryMB
        diskGB = try container.decodeIfPresent(UInt64.self, forKey: .diskGB) ?? fallback.diskGB
        hermesChannel = try container.decodeIfPresent(String.self, forKey: .hermesChannel) ?? fallback.hermesChannel
        provider = try container.decodeIfPresent(String.self, forKey: .provider) ?? LLMProviders.provider(baseURL: llmBaseURL)?.id ?? "custom"
        paired = try container.decodeIfPresent(Bool.self, forKey: .paired) ?? false
        pairingSeal = try container.decodeIfPresent(String.self, forKey: .pairingSeal) ?? ""
        providerConfigured = try container.decodeIfPresent(Bool.self, forKey: .providerConfigured) ?? false
        internet = try container.decodeIfPresent(Bool.self, forKey: .internet) ?? true
        autoApprove = try container.decodeIfPresent(Bool.self, forKey: .autoApprove) ?? true
        reviewReports = try container.decodeIfPresent(Bool.self, forKey: .reviewReports) ?? true
        autoSpeed = try container.decodeIfPresent(Bool.self, forKey: .autoSpeed) ?? true
        telegramFastPath = try container.decodeIfPresent(Bool.self, forKey: .telegramFastPath) ?? true
        telegramRouterOnDevice = try container.decodeIfPresent(Bool.self, forKey: .telegramRouterOnDevice) ?? false
        chatGPTWebSocket = try container.decodeIfPresent(Bool.self, forKey: .chatGPTWebSocket) ?? true
        fastModel = try container.decodeIfPresent(String.self, forKey: .fastModel) ?? ""
        providerModels = try container.decodeIfPresent([String: String].self, forKey: .providerModels) ?? [:]
        effort = try container.decodeIfPresent(String.self, forKey: .effort) ?? ""
        verbosity = try container.decodeIfPresent(String.self, forKey: .verbosity) ?? ""
        serviceTier = try container.decodeIfPresent(String.self, forKey: .serviceTier) ?? ""
        embeddingModel = try container.decodeIfPresent(String.self, forKey: .embeddingModel) ?? ""
        vmServers = try container.decodeIfPresent([VMServer].self, forKey: .vmServers) ?? []
        retiredVMServers = try container.decodeIfPresent([String].self, forKey: .retiredVMServers) ?? []
        customProviders = try container.decodeIfPresent([CustomLLMEndpoint].self, forKey: .customProviders) ?? []
        vmLocation = try container.decodeIfPresent(String.self, forKey: .vmLocation) ?? ""
        agentVersion = try container.decodeIfPresent(String.self, forKey: .agentVersion) ?? ""
        agentCommit = try container.decodeIfPresent(String.self, forKey: .agentCommit) ?? ""
        autoUpdateAgent = try container.decodeIfPresent(Bool.self, forKey: .autoUpdateAgent) ?? false
        agentFailedVersion = try container.decodeIfPresent(String.self, forKey: .agentFailedVersion) ?? ""
        lockdown = try container.decodeIfPresent(Bool.self, forKey: .lockdown) ?? false
        lockdownRestore = try container.decodeIfPresent(LockdownRestore.self, forKey: .lockdownRestore)
        gatewayBlocked = try container.decodeIfPresent(Bool.self, forKey: .gatewayBlocked) ?? false
    }

    public static func load(from url: URL) throws -> HarnessConfig {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return .default
        }
        return try JSONDecoder().decode(HarnessConfig.self, from: Data(contentsOf: url))
    }

    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    public var llmProvider: LLMProvider? {
        customProviders.first { $0.id == provider }.map(LLMProviders.custom) ?? LLMProviders.provider(id: provider)
    }

    public func customEndpoint(_ id: String) -> CustomLLMEndpoint? {
        return customProviders.first { $0.id == id }
    }

    public var nextCustomId: String {
        var index = customProviders.count + 1
        while customProviders.contains(where: { $0.id == "\(LLMProviders.customId)-\(index)" }) {
            index += 1
        }
        return "\(LLMProviders.customId)-\(index)"
    }

    public mutating func store(_ endpoint: CustomLLMEndpoint) {
        if let index = customProviders.firstIndex(where: { $0.id == endpoint.id }) {
            customProviders[index] = endpoint
        } else {
            customProviders.append(endpoint)
        }
    }

    public var resolvedEmbeddingModel: String? {
        switch embeddingModel {
        case "off": return nil
        case "": return Embedder.defaultModel(provider: provider)
        default: return embeddingModel
        }
    }

    public func embedder(key: String) -> Embedder? {
        guard let model = resolvedEmbeddingModel else {
            return nil
        }
        return .openAICompatible(baseURL: llmBaseURL, model: model, headers: llmProvider?.headers(key: key) ?? [("Authorization", "Bearer \(key)")])
    }

    public var showsConfiguredProvider: Bool {
        return !providerModels.isEmpty || !customProviders.isEmpty || provider != HarnessConfig.default.provider || model != HarnessConfig.default.model
    }

    public mutating func use(_ provider: LLMProvider, model: String, baseURL: String? = nil) {
        if self.provider != provider.id {
            fastModel = ""
        }
        self.provider = provider.id
        providerConfigured = true
        llmBaseURL = baseURL ?? provider.baseURL
        self.model = model
        providerModels[provider.id] = model
        allowedModels = []
    }

    public mutating func set(_ key: String, _ value: String) throws {
        func list() -> [String] {
            value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        func number<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
            guard let parsed = T(value) else { throw HarnessError.invalidArgument("\(key) expects a number") }
            return parsed
        }
        switch key {
        case "model": model = value
        case "allowedModels": allowedModels = list()
        case "llmBaseURL": llmBaseURL = value
        case "dailyRequestLimit": dailyRequestLimit = try number(Int.self)
        case "maxTokens": maxTokens = try number(Int.self)
        case "toolsets": toolsets = list()
        case "cpus": cpus = try number(Int.self)
        case "memoryMB": memoryMB = try number(UInt64.self)
        case "diskGB": diskGB = try number(UInt64.self)
        case "hermesChannel": hermesChannel = value
        case "embeddingModel": embeddingModel = value == "default" ? "" : value
        case "fastModel": fastModel = value == "default" ? "" : value
        case "effort":
            let normalized = value == "default" ? "" : value.lowercased()
            guard HarnessConfig.efforts.contains(normalized) else {
                throw HarnessError.invalidArgument("effort must be default, none, minimal, low, medium, high, xhigh or max")
            }
            effort = normalized
        case "verbosity":
            let normalized = value == "default" ? "" : value.lowercased()
            guard HarnessConfig.verbosities.contains(normalized) else {
                throw HarnessError.invalidArgument("verbosity must be default, low, medium or high")
            }
            verbosity = normalized
        case "serviceTier":
            let normalized = value == "default" ? "" : value.lowercased()
            guard HarnessConfig.serviceTiers.contains(normalized) else {
                throw HarnessError.invalidArgument("serviceTier must be default, auto, flex or priority")
            }
            serviceTier = normalized
        case "internet", "autoApprove", "reviewReports", "autoSpeed", "telegramFastPath", "telegramRouterOnDevice", "chatGPTWebSocket":
            let enabled: Bool
            switch value.lowercased() {
            case "true", "on", "yes", "1": enabled = true
            case "false", "off", "no", "0": enabled = false
            default: throw HarnessError.invalidArgument("\(key) expects on or off")
            }
            if key == "internet" {
                internet = enabled
            } else if key == "reviewReports" {
                reviewReports = enabled
            } else if key == "autoSpeed" {
                autoSpeed = enabled
            } else if key == "telegramFastPath" {
                telegramFastPath = enabled
            } else if key == "telegramRouterOnDevice" {
                telegramRouterOnDevice = enabled
            } else if key == "chatGPTWebSocket" {
                chatGPTWebSocket = enabled
            } else {
                autoApprove = enabled
            }
        case "provider":
            guard let provider = LLMProviders.provider(id: value) else {
                throw HarnessError.invalidArgument("provider must be one of \(LLMProviders.all.map(\.id).joined(separator: ", "))")
            }
            use(provider, model: provider.defaultModel)
        default: throw HarnessError.invalidArgument("unknown config key \(key)")
        }
    }
}

public enum AgentLane: String, CaseIterable {
    case fast
    case deep

    public static let routePrefix = "harness-"

    public var route: String {
        return AgentLane.routePrefix + rawValue
    }

    public static func route(_ model: String) -> AgentLane? {
        guard model.hasPrefix(routePrefix) else {
            return nil
        }
        return AgentLane(rawValue: String(model.dropFirst(routePrefix.count)))
    }

    public static func auto(_ text: String) -> AgentLane? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= quickLength, !trimmed.contains("\n") else {
            return nil
        }
        return .fast
    }

    static let quickLength = 60
}

extension HarnessConfig {
    public func lane(_ lane: AgentLane) -> (model: String, effort: String) {
        switch lane {
        case .fast: return (fastModel.isEmpty ? model : fastModel, "low")
        case .deep: return (model, "high")
        }
    }

    public func chatLane(_ text: String, agent: CustomAgent?) -> AgentLane? {
        if let lane = agent?.lane {
            return lane
        }
        return autoSpeed ? AgentLane.auto(text) : nil
    }
}

public struct HarnessResources: Equatable {
    public var cpus: Int
    public var memoryMB: UInt64
    public var diskGB: UInt64

    public init(cpus: Int, memoryMB: UInt64, diskGB: UInt64) {
        self.cpus = cpus
        self.memoryMB = memoryMB
        self.diskGB = diskGB
    }

    public init(_ config: HarnessConfig) {
        self.init(cpus: config.cpus, memoryMB: config.memoryMB, diskGB: config.diskGB)
    }

    public static var limits: (cpus: Int, memoryMB: UInt64) {
        let cpus = max(1, ProcessInfo.processInfo.activeProcessorCount - 1)
        let physical = ProcessInfo.processInfo.physicalMemory / (1024 * 1024)
        return (cpus, physical > 8192 ? min(physical - 4096, physical * 3 / 4) : 2048)
    }

    static let setupCPUs = 6
    static let setupMemoryMB: UInt64 = 6144

    public static func setup(_ config: HarnessConfig, plugins: [HarnessPlugin], limits: (cpus: Int, memoryMB: UInt64) = HarnessResources.limits) -> HarnessConfig {
        var setup = config
        setup.cpus = max(config.cpus, min(limits.cpus, setupCPUs))
        setup.memoryMB = max(config.memoryMB, plugins.map(\.minimumMemoryMB).max() ?? 0, min(limits.memoryMB, setupMemoryMB))
        return setup
    }
}
