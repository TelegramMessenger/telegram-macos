import InputDataUI
import LoomCore
import TelegramCore

final class PanelCatalogLoading {
    private static let document = try? LoomScreenSource.bundled(id: "entertainment.picker.loading", bundle: .module).bundledDocument()
    private let runtime = PanelCatalogLoading.document.map { LoomRuntime(document: $0, trust: .app) }

    struct Mode {
        let builtin: Bool
        let reactionsFirst: Bool
        let groupPack: Bool
        let templateOnly: Bool
        let orderedLists: [String]
        let topReactions: String
        let recentReactions: String
        let sendPayload: String
        let extraSource: String?
        let analytics: String?
        let categories: EmojiSearchCategories.Kind?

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
            let kinds: [String: EmojiSearchCategories.Kind] = ["emoji": .emoji, "status": .status, "avatar": .avatar]
            categories = kinds[record?["categories"]?.asString ?? ""]
        }
    }

    struct Plan {
        enum Stage: String {
            case idle
            case placeholder
            case fetch
        }

        private struct StageKey: Hashable {
            let active: Bool
            let warm: Bool
            let linked: Bool
        }

        let fullLimit: Int
        let initialLimit: Int?
        let reactionPreviewLimit: Int?
        let reactionPreviewBudget: Int
        let waitForReveal: Bool
        let upgradeDelay: Double
        let featuredDelay: Double
        let previewLimit: Int?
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

        func featuredStage(active: Bool, warm: Bool, linked: Bool) -> (warm: Bool, action: Stage) {
            stages[StageKey(active: active, warm: warm, linked: linked)] ?? (warm, .idle)
        }
    }

    func mode(_ mode: EmojiesControllerMode) -> Mode {
        Mode(result("modeRules", after: "configure", [.string(mode.rawValue)]))
    }

    func load(mode: EmojiesControllerMode, defersFullSet: Bool, hasLists: Bool) -> Plan {
        Plan(result("catalogLoading", after: "planCatalogLoading", [.string(mode.rawValue), .bool(defersFullSet), .bool(hasLists)]))
    }

    func premium(status: Bool) -> Plan {
        Plan(result("catalogLoading", after: "planPremiumCatalogLoading", [.bool(status)]))
    }

    private func result(_ name: String, after event: String, _ args: [Value]) -> LoomRecord? {
        guard let runtime, runtime.handle(event, args), case let .record(record)? = runtime.value(of: name) else { return nil }
        return record
    }
}
