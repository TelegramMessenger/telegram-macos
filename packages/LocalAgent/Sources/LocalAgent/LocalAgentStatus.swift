import Foundation
import Localization

public struct LocalAgentModelHealth: Equatable {
    public let reachable: Bool
    public let kind: String
    public let provider: String
    public let problem: String?
    public let gateway: Bool

    public init(reachable: Bool, kind: String, provider: String, problem: String? = nil, gateway: Bool = false) {
        self.reachable = reachable
        self.kind = kind
        self.provider = provider
        self.problem = problem
        self.gateway = gateway
    }

    public init?(_ value: Any?) {
        guard let object = value as? [String: Any], let reachable = object["reachable"] as? Bool else {
            return nil
        }
        self.init(reachable: reachable, kind: object["kind"] as? String ?? "", provider: object["provider"] as? String ?? "", problem: object["problem"] as? String, gateway: object["gateway"] as? Bool ?? false)
    }

    public var isRunning: Bool {
        return kind != "notRunning" && kind != "otherAddress"
    }
}

public struct LocalAgentStatus: Equatable {
    public enum Phase: String {
        case notProvisioned
        case stopped
        case provisioning
        case installingPlugin
        case starting
        case ready
        case failed
    }

    public var phase: Phase
    public var detail: String
    public var progress: Double?
    public var ready: Bool
    public var paired: Bool
    public var pairingRequested: Bool
    public var hasKey: Bool
    public var signInEnded: Bool
    public var provider: String
    public var providerTitle: String
    public var model: String
    public var voice: Bool
    public var plugins: [String]
    public var learnUsage: Bool
    public var deepMemory: Bool?
    public var hooks: Int
    public var hooksVersion: Int
    public var editableTurnQueue = false
    public var features: Set<String>
    public var localModel: LocalAgentModelHealth?

    public init(phase: Phase = .stopped, detail: String = "", progress: Double? = nil, ready: Bool = false, paired: Bool = false, pairingRequested: Bool = false, hasKey: Bool = false, signInEnded: Bool = false, provider: String = "", providerTitle: String = "", model: String = "", voice: Bool = false, plugins: [String] = [], learnUsage: Bool = false, deepMemory: Bool? = nil, hooks: Int = 0, hooksVersion: Int = 0, features: Set<String> = [], localModel: LocalAgentModelHealth? = nil) {
        self.features = features
        self.localModel = localModel
        self.phase = phase
        self.detail = detail
        self.progress = progress
        self.ready = ready
        self.paired = paired
        self.pairingRequested = pairingRequested
        self.hasKey = hasKey
        self.signInEnded = signInEnded
        self.provider = provider
        self.providerTitle = providerTitle
        self.model = model
        self.voice = voice
        self.plugins = plugins
        self.learnUsage = learnUsage
        self.deepMemory = deepMemory
        self.hooks = hooks
        self.hooksVersion = hooksVersion
    }

    public init(_ object: [String: Any]) {
        self.init(
            phase: (object["phase"] as? String).flatMap(Phase.init(rawValue:)) ?? .stopped,
            detail: object["detail"] as? String ?? "",
            progress: (object["progress"] as? NSNumber).map { min(max($0.doubleValue, 0), 1) },
            ready: object["ready"] as? Bool ?? false,
            paired: (object["paired"] as? Bool ?? false) && object["pairing"] as? String != Pairing.unverified.rawValue,
            pairingRequested: object["pairingRequested"] as? Bool ?? false,
            hasKey: object["hasKey"] as? Bool ?? false,
            signInEnded: object["signInEnded"] as? Bool ?? false,
            provider: object["provider"] as? String ?? "",
            providerTitle: object["providerTitle"] as? String ?? "",
            model: object["model"] as? String ?? "",
            voice: object["voice"] as? Bool ?? false,
            plugins: object["plugins"] as? [String] ?? [],
            learnUsage: object["learnUsage"] as? Bool ?? false,
            deepMemory: object["deepMemory"] as? Bool,
            hooks: (object["hooks"] as? NSNumber)?.intValue ?? 0,
            hooksVersion: (object["hooksVersion"] as? NSNumber)?.intValue ?? 0,
            features: Set(object["features"] as? [String] ?? []),
            localModel: LocalAgentModelHealth(object["modelStatus"])
        )
        self.editableTurnQueue = object["editableTurnQueue"] as? Bool == true
        self.appUpdate = LocalAgentAppUpdate(object["appUpdate"])
        self.lockdown = object["lockdown"] as? Bool
        self.pairing = (object["pairing"] as? String).flatMap(Pairing.init(rawValue:))
        self.permissionsVersion = object["permissionsVersion"] as? String
    }

    public var permissionsVersion: String?

    public enum Pairing: String {
        case paired
        case unpaired
        case unverified
    }

    public var appUpdate: LocalAgentAppUpdate?
    public var lockdown: Bool?
    public var pairing: Pairing?

    public var isPairingUnverified: Bool {
        return pairing == .unverified
    }

    public var isDefinitelyUnpaired: Bool {
        return !paired && pairing != .unverified
    }

    public func assistantEnabled(current: Bool) -> Bool {
        if isPairingUnverified {
            return current
        }
        if paired {
            return true
        }
        if isDefinitelyUnpaired && !pairingRequested {
            return false
        }
        return current
    }
}

public enum LocalAgentLockdownSync {
    public static let unsupportedRetry: TimeInterval = 600

    public static func shouldPost(local: Bool, remote: Bool?, unsupportedSince: Date?, now: Date = Date()) -> Bool {
        if let remote {
            return remote != local
        }
        guard let unsupportedSince else {
            return true
        }
        return now.timeIntervalSince(unsupportedSince) >= unsupportedRetry
    }
}

public struct LocalAgentAppUpdate: Equatable {
    public let build: Int
    public let version: String
    public let state: String
    public let updateBuild: Int?
    public let updateVersion: String?
    public let error: String?

    public init?(_ value: Any?) {
        guard let object = value as? [String: Any], let build = (object["build"] as? NSNumber)?.intValue else {
            return nil
        }
        let update = object["update"] as? [String: Any]
        self.build = build
        self.version = object["version"] as? String ?? ""
        self.state = object["state"] as? String ?? "idle"
        self.updateBuild = (update?["build"] as? NSNumber)?.intValue
        self.updateVersion = update?["version"] as? String
        self.error = object["error"] as? String
    }

    public var hasUpdate: Bool {
        return ["available", "verifying", "ready", "installing"].contains(state)
    }

    public var detail: String {
        var text = "\(version) (\(build))"
        switch state {
        case "available", "verifying":
            text += L.localAgent.statusUpdateAvailable
        case "ready":
            text += L.localAgent.statusUpdateReady
        case "installing":
            text += L.localAgent.statusUpdating
        case "failed":
            text += L.localAgent.statusUpdateFailed
        default:
            break
        }
        return text
    }
}

public struct LocalAgentProvider: Equatable {
    public let id: String
    public let title: String
    public let defaultModel: String
    public let keyPage: String
    public let isLocal: Bool
    public let isSignIn: Bool
    public let isConnected: Bool

    public init(id: String, title: String, defaultModel: String, keyPage: String, isLocal: Bool = false, isSignIn: Bool = false, isConnected: Bool = false) {
        self.id = id
        self.title = title
        self.defaultModel = defaultModel
        self.keyPage = keyPage
        self.isLocal = isLocal
        self.isSignIn = isSignIn
        self.isConnected = isConnected
    }

    public init?(_ object: [String: Any]) {
        guard let id = object["id"] as? String, let title = object["title"] as? String else {
            return nil
        }
        self.init(id: id, title: title, defaultModel: object["defaultModel"] as? String ?? "", keyPage: object["keyPage"] as? String ?? "", isLocal: object["local"] as? Bool ?? false, isSignIn: object["signIn"] as? Bool ?? false, isConnected: object["connected"] as? Bool ?? false)
    }
}

public struct LocalAgentEffortLevel: Equatable {
    public let id: String
    public let title: String
    public let detail: String

    public init(id: String, title: String, detail: String) {
        self.id = id
        self.title = title
        self.detail = detail
    }

    public init?(_ object: [String: Any]) {
        guard let id = object["id"] as? String, !id.isEmpty else {
            return nil
        }
        self.init(id: id, title: object["title"] as? String ?? LocalAgentModelInfo.effortTitle(id), detail: object["description"] as? String ?? "")
    }
}

public struct LocalAgentModelInfo: Equatable {
    public static let efforts = ["", "low", "medium", "high"]

    public let provider: String
    public let providerTitle: String
    public let model: String
    public let effort: String
    public let preferred: [String]
    public let providers: [LocalAgentProvider]
    public let levels: [LocalAgentEffortLevel]?
    public let defaultEffort: String
    public let effectiveEffort: String

    public init(provider: String, providerTitle: String, model: String, effort: String, preferred: [String], providers: [LocalAgentProvider], levels: [LocalAgentEffortLevel]? = nil, defaultEffort: String = "", effectiveEffort: String? = nil) {
        self.provider = provider
        self.providerTitle = providerTitle
        self.model = model
        self.effort = effort
        self.preferred = preferred
        self.providers = providers
        self.levels = levels
        self.defaultEffort = defaultEffort
        self.effectiveEffort = effectiveEffort ?? effort
    }

    public init?(_ object: [String: Any]) {
        guard let model = object["model"] as? String, !model.isEmpty else {
            return nil
        }
        let levels = object["levelsKnown"] as? Bool == true ? (object["levels"] as? [[String: Any]] ?? []).compactMap(LocalAgentEffortLevel.init) : nil
        self.init(provider: object["provider"] as? String ?? "", providerTitle: object["providerTitle"] as? String ?? "", model: model, effort: object["effort"] as? String ?? "", preferred: object["preferred"] as? [String] ?? [], providers: (object["providers"] as? [[String: Any]] ?? []).compactMap(LocalAgentProvider.init), levels: levels, defaultEffort: object["defaultEffort"] as? String ?? "", effectiveEffort: object["effectiveEffort"] as? String)
    }

    public var effortLevels: [LocalAgentEffortLevel] {
        if let levels {
            return levels
        }
        return LocalAgentModelInfo.efforts.filter { !$0.isEmpty }.map { LocalAgentEffortLevel(id: $0, title: LocalAgentModelInfo.effortTitle($0), detail: LocalAgentModelInfo.effortDetail($0)) }
    }

    public var hasEffortControl: Bool {
        return levels.map { !$0.isEmpty } ?? true
    }

    public var shownEffort: String {
        return effectiveEffort.isEmpty ? defaultEffort : effectiveEffort
    }

    public static func displayName(_ model: String) -> String {
        var name = model.split(separator: "/").last.map(String.init) ?? model
        name = name.split(separator: ":").first.map(String.init) ?? name
        var parts = name.split(separator: "-").map(String.init)
        if let last = parts.last, last.count == 8, Int(last) != nil {
            parts.removeLast()
        }
        if parts.first?.lowercased() == "claude", parts.count > 1 {
            parts.removeFirst()
        }
        var words: [String] = []
        for part in parts {
            if let previous = words.last, Int(part) != nil, previous.last?.isNumber == true {
                words[words.count - 1] = previous + "." + part
            } else {
                words.append(part)
            }
        }
        return words.map { word in
            let lower = word.lowercased()
            if ["gpt", "glm", "qwq"].contains(lower) {
                return word.uppercased()
            }
            if lower.hasPrefix("gpt") || lower.hasPrefix("o") && word.count <= 3 && word.dropFirst().allSatisfy({ $0.isNumber }) {
                return word.uppercased()
            }
            return word.prefix(1).uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }

    public static func effortTitle(_ effort: String) -> String {
        switch effort {
        case "none": return L.localAgent.statusNone
        case "minimal": return L.localAgent.statusMinimal
        case "low": return L.localAgent.statusLow
        case "medium": return L.localAgent.statusMedium
        case "high": return L.localAgent.statusHigh
        case "xhigh": return L.localAgent.statusExtraHigh
        case "max": return L.localAgent.statusMax
        case "": return L.localAgent.statusDefault
        default: return effort.prefix(1).uppercased() + effort.dropFirst()
        }
    }

    public static func effortDetail(_ effort: String) -> String {
        switch effort {
        case "low": return L.localAgent.statusLowDescription
        case "medium": return L.localAgent.statusMediumDescription
        case "high": return L.localAgent.statusHighDescription
        default: return ""
        }
    }

    public static func effortSymbol(_ effort: String) -> String {
        switch effort {
        case "none", "minimal": return "hare"
        case "low": return "bolt"
        case "medium": return "gauge.with.dots.needle.50percent"
        case "high": return "brain"
        case "xhigh", "max": return "brain.head.profile"
        default: return "sparkles"
        }
    }
}
