import CoreGraphics
import InputDataUI
import LoomCore
import Postbox

final class PanelViewportPlanner {
    private static let document = try? LoomScreenSource.bundled(id: "entertainment.emoji.viewport", bundle: .module).bundledDocument()
    private let runtime = PanelViewportPlanner.document.map { LoomRuntime(document: $0, trust: .app) }
    private var groupCount = 0

    struct Mode {
        let supported: Bool
        let builtin: Bool
        let reactionsFirst: Bool
        let animatedRecent: Bool
        let groupPack: Bool
        let templateOnly: Bool
        let orderedLists: [String]
        let topReactions: String
        let recentReactions: String
        let sendPayload: String
        let extraSource: String?
        let analytics: String?
    }

    func mode(_ mode: EmojiesControllerMode) -> Mode {
        _ = runtime?.handle("configureWindow", [.string(mode.rawValue)])
        let result = record("modeRules")
        let reactionLists: LoomRecord? = if case let .record(lists)? = result?["reactionLists"] { lists } else { nil }
        return Mode(supported: result?["supported"] == .bool(true), builtin: result?["builtin"] == .bool(true),
                    reactionsFirst: result?["reactionsFirst"] == .bool(true), animatedRecent: result?["animatedRecent"] == .bool(true),
                    groupPack: result?["groupPack"] == .bool(true), templateOnly: result?["templateOnly"] == .bool(true),
                    orderedLists: (result?["orderedLists"]?.asList ?? []).compactMap { $0.asString },
                    topReactions: reactionLists?["top"]?.asString ?? "", recentReactions: reactionLists?["recent"]?.asString ?? "",
                    sendPayload: result?["sendPayload"]?.asString ?? "", extraSource: result?["extraSource"]?.asString, analytics: result?["analytics"]?.asString)
    }

    struct CatalogLoading {
        struct FeaturedStage {
            enum Action: String {
                case idle
                case placeholder
                case fetch
            }

            let warm: Bool
            let action: Action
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
        let windowTimeout: Double?
        let installedFirst: Bool
        let waitForReveal: Bool
        let upgradeDelay: Double
        let featuredDelay: Double
        let previewLimit: Int?
        private let featuredStages: [StageKey: FeaturedStage]

        init(record: LoomRecord?) {
            fullLimit = record?["fullLimit"]?.asInt ?? 0
            initialLimit = record?["initialLimit"]?.asInt
            reactionPreviewLimit = record?["reactionPreviewLimit"]?.asInt
            reactionPreviewBudget = record?["reactionPreviewBudget"]?.asInt ?? 0
            windowTimeout = record?["windowTimeout"]?.asFiniteDouble
            installedFirst = record?["installedFirst"] == .bool(true)
            waitForReveal = record?["waitForReveal"] == .bool(true)
            upgradeDelay = record?["upgradeDelay"]?.asFiniteDouble ?? 0
            featuredDelay = record?["featuredDelay"]?.asFiniteDouble ?? 0
            previewLimit = record?["previewLimit"]?.asInt
            var stages: [StageKey: FeaturedStage] = [:]
            for value in record?["featuredStages"]?.asList ?? [] {
                guard case let .record(stage) = value,
                      let action = stage["action"]?.asString.flatMap(FeaturedStage.Action.init(rawValue:)) else { continue }
                let key = StageKey(active: stage["active"] == .bool(true), warm: stage["warm"] == .bool(true), linked: stage["linked"] == .bool(true))
                stages[key] = FeaturedStage(warm: stage["nextWarm"] == .bool(true), action: action)
            }
            featuredStages = stages
        }

        func featuredStage(active: Bool, warm: Bool, linked: Bool) -> FeaturedStage {
            featuredStages[StageKey(active: active, warm: warm, linked: linked)] ?? FeaturedStage(warm: warm, action: .idle)
        }
    }

    func premiumCatalogLoading(status: Bool) -> CatalogLoading {
        guard runtime?.handle("planPremiumCatalogLoading", [.bool(status)]) == true else {
            return CatalogLoading(record: nil)
        }
        return CatalogLoading(record: record("catalogLoading"))
    }

    func catalogLoading(mode: EmojiesControllerMode, windowed: Bool, defersFullSet: Bool, hasLists: Bool) -> CatalogLoading {
        guard runtime?.handle("planCatalogLoading", [.string(mode.rawValue), .bool(windowed), .bool(defersFullSet), .bool(hasLists)]) == true else {
            return CatalogLoading(record: nil)
        }
        return CatalogLoading(record: record("catalogLoading"))
    }

    func viewportSize(measured: CGSize?) -> CGSize {
        let measuredWidth: Value = measured.map { .double(Double($0.width)) } ?? .null
        let measuredHeight: Value = measured.map { .double(Double($0.height)) } ?? .null
        guard runtime?.handle("resolveViewportSize", [measuredWidth, measuredHeight]) == true, let size = record("viewportSize"),
              let width = size["width"]?.asFiniteDouble, let height = size["height"]?.asFiniteDouble else { return .zero }
        return CGSize(width: width, height: height)
    }

    var motion: (direction: String, changedAt: Double, speed: CGFloat) {
        let value = record("motion")
        return (value?["direction"]?.asString ?? "none", value?["changedAt"]?.asFiniteDouble ?? 0,
                CGFloat(value?["speed"]?.asFiniteDouble ?? 0))
    }

    func observe(offset: CGFloat, height: CGFloat, time: Double) {
        _ = runtime?.handle("observeScroll", [.double(Double(offset)), .double(Double(height)), .double(time)])
    }

    func stopVelocity() {
        _ = runtime?.handle("stopVelocity")
    }

    func reset() {
        setGeometry(PanelSkeletonLayout(), weights: [])
        runtime?.set("viewportPlan", .null)
        runtime?.set("missingGroups", .list([]))
        _ = runtime?.handle("resetScroll")
    }

    func setGeometry(_ layout: PanelSkeletonLayout, weights: [Int]) {
        groupCount = layout.count
        runtime?.set("viewportGeometry", [
            "minimums": .list(layout.minY.map { .double(Double($0)) }),
            "maximums": .list(layout.maxY.map { .double(Double($0)) }),
            "weights": .list(weights.map(Value.int))
        ])
    }

    func missingGroups(_ viewport: CGRect, loaded: Set<Int>) -> [Int] {
        guard let runtime else { return [] }
        runtime.set("missingGroups", .list([]))
        guard runtime.handle("missingVisibleGroups", [.double(Double(viewport.minY)), .double(Double(viewport.maxY)), .list(loaded.map(Value.int))]) else { return [] }
        return indices(runtime.value(of: "missingGroups"))
    }

    func plan(viewport: CGRect, direction: String, speed: CGFloat, loaded: Set<Int>, present: Set<Int>, inFlight: Set<Int>, allowEvict: Bool) -> (batch: [Int], evict: [Int]) {
        guard let runtime else { return ([], []) }
        runtime.set("viewportPlan", .null)
        guard runtime.handle("planViewport", [
            .double(Double(viewport.minY)), .double(Double(viewport.maxY)), .string(direction), .double(Double(speed)),
            .list(loaded.map(Value.int)), .list(present.map(Value.int)), .list(inFlight.sorted().map(Value.int)), .bool(allowEvict), .null
        ]), let result = record("viewportPlan") else { return ([], []) }
        return (indices(result["batch"]), indices(result["evict"]))
    }

    private func record(_ name: String) -> LoomRecord? {
        guard case let .record(record)? = runtime?.value(of: name) else { return nil }
        return record
    }

    private func indices(_ value: Value?) -> [Int] {
        (value?.asList ?? []).compactMap { item in
            guard let index = item.asInt, index >= 0, index < groupCount else { return nil }
            return index
        }
    }

    static func initialWindows(heights: [CGFloat], weights: [Int], counts: [Int], mode: EmojiesControllerMode) -> [Int] {
        guard let document else { return [] }
        let runtime = LoomRuntime(document: document, trust: .app)
        guard runtime.handle("planInitialWindows", [
            .list(heights.map { .double(Double($0)) }), .list(weights.map(Value.int)), .list(counts.map(Value.int)), .string(mode.rawValue)
        ]) else { return [] }
        return (runtime.value(of: "initialGroups")?.asList ?? []).compactMap { item in
            guard let index = item.asInt, heights.indices.contains(index) else { return nil }
            return index
        }
    }

    struct Section {
        let id: String
        let tabId: String
        let segmentId: Int
        let height: CGFloat
    }

    private static let sectionShape = LoomShape.builder(["id", "tabId", "segmentId", "height", "pack"])
    private(set) var packWindows: (refs: [EmojiPanelWindowRef], layout: PanelSkeletonLayout) = ([], PanelSkeletonLayout())

    func setSections(_ sections: [Section], windowRefs: [String: EmojiPanelWindowRef] = [:]) {
        guard let runtime else { return }
        var packTokens: [ItemCollectionId: Int] = [:]
        let rows = sections.map { section in
            let pack: Value
            if let ref = windowRefs[section.tabId] {
                let token = packTokens[ref.id] ?? packTokens.count
                packTokens[ref.id] = token
                pack = .int(token)
            } else {
                pack = .null
            }
            return Self.sectionShape.make(.string(section.id), .string(section.tabId), .int(section.segmentId),
                                          .double(Double(section.height)), pack)
        }
        guard runtime.handle("layoutSections", [.list(rows)]),
              let windows = runtime.value(of: "packWindows")?.asList else {
            packWindows = ([], PanelSkeletonLayout())
            return
        }
        let groups: [(ref: EmojiPanelWindowRef, minY: CGFloat, maxY: CGFloat)] = windows.compactMap { value in
            guard case let .record(row) = value,
                  let i = row["index"]?.asInt, sections.indices.contains(i),
                  let ref = windowRefs[sections[i].tabId],
                  let minY = row["minY"]?.asFiniteDouble, let maxY = row["maxY"]?.asFiniteDouble else { return nil }
            return (ref, CGFloat(minY), CGFloat(maxY))
        }
        packWindows = (groups.map(\.ref), PanelSkeletonLayout(groups: groups.map { ($0.minY, $0.maxY) }))
    }

    enum ScrollNavigation {
        case top(CGFloat)
        case pin(CGFloat)
        case revealHeader(String, String)
        case section
    }

    func scrollNavigation(target: String, mode: EmojiesControllerMode, windowed: Bool,
                          packId: String?, packTitle: String?) -> ScrollNavigation? {
        guard let runtime, runtime.handle("planScrollNavigation", [
            .string(target), .string(mode.rawValue), .bool(windowed), packId.map(Value.string) ?? .null, packTitle.map(Value.string) ?? .null,
        ]), let plan = record("scrollNavigation") else { return nil }
        switch plan["route"]?.asString {
        case "top":
            return plan["offset"]?.asFiniteDouble.map { .top(CGFloat($0)) }
        case "pin":
            return plan["offset"]?.asFiniteDouble.map { .pin(CGFloat($0)) }
        case "revealHeader":
            guard let header = plan["header"]?.asString, let edge = plan["edge"]?.asString else { return nil }
            return .revealHeader(header, edge)
        case "section":
            return .section
        default:
            return nil
        }
    }

    struct ScrollAnchor {
        let initialOffset: CGFloat
        let destination: CGFloat
        let preload: CGRect?
    }

    func scrollAnchor(target: String, matchRow: Bool, measured: CGFloat?, viewport: CGSize?) -> ScrollAnchor? {
        guard let runtime, runtime.handle("resolveScrollAnchor", [
            .string(target), .bool(matchRow), scrollValue(measured), scrollValue(viewport?.width), scrollValue(viewport?.height),
        ]), let anchor = record("scrollAnchor"), let initial = anchor["initial"]?.asFiniteDouble,
           let destination = anchor["destination"]?.asFiniteDouble else { return nil }
        let preload: CGRect?
        if let width = anchor["width"]?.asFiniteDouble, let height = anchor["height"]?.asFiniteDouble {
            preload = CGRect(x: 0, y: initial, width: width, height: height)
        } else {
            preload = nil
        }
        return ScrollAnchor(initialOffset: CGFloat(initial), destination: CGFloat(destination), preload: preload)
    }

    func scrollDestination(measured: CGFloat?, fallback: CGFloat) -> CGFloat? {
        guard let runtime, runtime.handle("resolveScrollDestination", [scrollValue(measured), scrollValue(fallback)]),
              let offset = runtime.value(of: "scrollDestination")?.asFiniteDouble else { return nil }
        return CGFloat(offset)
    }

    func shouldCorrectHeader(headerY: CGFloat, scrollY: CGFloat) -> Bool {
        guard let runtime, runtime.handle("resolveHeaderCorrection", [scrollValue(headerY), scrollValue(scrollY)]) else { return false }
        return runtime.value(of: "shouldCorrectHeader") == .bool(true)
    }

    private func scrollValue(_ value: CGFloat?) -> Value {
        value.map { .double(Double($0)) } ?? .null
    }

    func visibleSection(offset: CGFloat, anchor: String?) -> Value {
        guard let runtime else { return ["tabId": "", "segmentId": 0] }
        runtime.set("visibleRow", .null)
        guard runtime.handle("selectVisibleRow", [.double(Double(offset)), anchor.map(Value.string) ?? .null]),
              case let .record(row)? = runtime.value(of: "visibleRow") else { return ["tabId": "", "segmentId": 0] }
        return .record(row)
    }
}
