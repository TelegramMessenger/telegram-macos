import LoomCore

package final class PanelCatalogLoading {
    private let runtime: LoomRuntime?

    package init(document: Document?) {
        runtime = document.map { LoomRuntime(document: $0, trust: .app) }
    }

    package struct Mode {
        package let builtin: Bool
        package let reactionsFirst: Bool
        package let groupPack: Bool
        package let templateOnly: Bool
        package let orderedLists: [String]
        package let topReactions: String
        package let recentReactions: String
        package let sendPayload: String
        package let extraSource: String?
        package let analytics: String?
        package let categoryFeed: String

        init(_ record: LoomRecord?) {
            func flag(_ key: String) -> Bool { record?[key] == .bool(true) }
            let lists: LoomRecord? = if case let .record(lists)? = record?["reactionLists"] { lists } else { nil }
            builtin = flag("builtin")
            reactionsFirst = flag("reactionsFirst")
            groupPack = flag("groupPack")
            templateOnly = flag("templateOnly")
            orderedLists = (record?["orderedLists"]?.asList ?? []).compactMap(\.asString)
            topReactions = lists?["top"]?.asString ?? ""
            recentReactions = lists?["recent"]?.asString ?? ""
            sendPayload = record?["sendPayload"]?.asString ?? ""
            extraSource = record?["extraSource"]?.asString
            analytics = record?["analytics"]?.asString
            categoryFeed = record?["categories"]?.asString ?? ""
        }
    }

    package struct Plan {
        package enum Stage: String {
            case idle
            case placeholder
            case fetch
        }

        private struct StageKey: Hashable {
            let active: Bool
            let warm: Bool
            let linked: Bool
        }

        package let fullLimit: Int
        package let initialLimit: Int?
        package let reactionPreviewLimit: Int?
        package let reactionPreviewBudget: Int
        package let waitForReveal: Bool
        package let upgradeDelay: Double
        package let featuredDelay: Double
        package let previewLimit: Int?
        private let stages: [StageKey: (warm: Bool, action: Stage)]

        init(_ record: LoomRecord?) {
            fullLimit = record?["fullLimit"]?.asInt ?? 0
            initialLimit = record?["initialLimit"]?.asInt
            reactionPreviewLimit = record?["reactionPreviewLimit"]?.asInt
            reactionPreviewBudget = record?["reactionPreviewBudget"]?.asInt ?? 0
            waitForReveal = record?["waitForReveal"] == .bool(true)
            upgradeDelay = record?["upgradeDelay"]?.asFiniteDouble ?? 0
            featuredDelay = record?["featuredDelay"]?.asFiniteDouble ?? 0
            previewLimit = record?["previewLimit"]?.asInt
            var stages: [StageKey: (warm: Bool, action: Stage)] = [:]
            for case let .record(stage) in record?["featuredStages"]?.asList ?? [] {
                guard let action = stage["action"]?.asString.flatMap(Stage.init(rawValue:)) else { continue }
                let key = StageKey(active: stage["active"] == .bool(true), warm: stage["warm"] == .bool(true), linked: stage["linked"] == .bool(true))
                stages[key] = (stage["nextWarm"] == .bool(true), action)
            }
            self.stages = stages
        }

        package func featuredStage(active: Bool, warm: Bool, linked: Bool) -> (warm: Bool, action: Stage) {
            stages[StageKey(active: active, warm: warm, linked: linked)] ?? (warm, .idle)
        }
    }

    package func mode(_ mode: String) -> Mode {
        Mode(result("modeRules", after: "configure", [.string(mode)]))
    }

    package func load(mode: String, defersFullSet: Bool, hasLists: Bool) -> Plan {
        Plan(result("catalogLoading", after: "planCatalogLoading", [.string(mode), .bool(defersFullSet), .bool(hasLists)]))
    }

    package func premium(status: Bool) -> Plan {
        Plan(result("catalogLoading", after: "planPremiumCatalogLoading", [.bool(status)]))
    }

    private func result(_ name: String, after event: String, _ args: [Value]) -> LoomRecord? {
        guard let runtime, runtime.handle(event, args), case let .record(record)? = runtime.value(of: name) else { return nil }
        return record
    }
}
