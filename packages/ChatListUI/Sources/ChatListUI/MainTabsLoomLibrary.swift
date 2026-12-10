import Foundation
import LoomCore

public enum MainTab: String, CaseIterable {
    case contacts, calls, chats, news, settings
}

public struct MainTabOrder {
    public static let defaultsKey = "MainTabOrder"

    public private(set) var tabs: [MainTab]
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.tabs = MainTabOrder.merge(saved: defaults.stringArray(forKey: MainTabOrder.defaultsKey) ?? [])
    }

    static func merge(saved: [String]) -> [MainTab] {
        tabOrder("tabOrderLoad", [.list(saved.map(Value.string)), tabIDs(MainTab.allCases)]) ?? MainTab.allCases
    }

    public func initialTabs(showsNews: Bool, showsContactsSlot: Bool) -> [MainTab] {
        Self.tabOrder("tabOrderInitial", [Self.tabIDs(tabs), .bool(showsNews), .bool(showsContactsSlot)]) ?? [.calls, .chats, .settings]
    }

    public func insertionIndex(of tab: MainTab, isShown: (MainTab) -> Bool) -> Int? {
        guard let preceding = Self.tabOrder("tabOrderPredecessors", [Self.tabIDs(tabs), .string(tab.rawValue)]) else {
            return nil
        }
        return preceding.filter(isShown).count
    }

    public static func visibleOrder(index: (MainTab) -> Int?) -> [MainTab] {
        let positions: [Value] = MainTab.allCases.map { tab in
            .record(["id": .string(tab.rawValue), "index": index(tab).map(Value.int) ?? .null])
        }
        return tabOrder("tabOrderVisible", [.list(positions)]) ?? []
    }

    public mutating func save(visible: [MainTab]) {
        guard let order = Self.tabOrder("tabOrderSave", [Self.tabIDs(tabs), Self.tabIDs(visible)]) else {
            return
        }
        tabs = order
        defaults.set(order.map(\.rawValue), forKey: MainTabOrder.defaultsKey)
    }

    private static func tabIDs(_ tabs: [MainTab]) -> Value {
        .list(tabs.map { .string($0.rawValue) })
    }

    private static func tabOrder(_ handler: String, _ arguments: [Value]) -> [MainTab]? {
        guard let document = MainTabOrderDocument.bundled else { return nil }
        let runtime = LoomRuntime(document: document, trust: .app)
        let reply = MainTabOrderReply()
        runtime.delegate = reply
        guard runtime.handle(handler, arguments), let result = reply.tabs else { return nil }
        let tabs = result.compactMap { $0.asString.flatMap(MainTab.init(rawValue:)) }
        return tabs.count == result.count ? tabs : nil
    }
}

private final class MainTabOrderReply: LoomRuntimeDelegate {
    private(set) var tabs: [Value]?

    func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
        if name == "tabOrderResult" {
            tabs = args.first?.asList
        }
    }

    func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
}

private enum MainTabOrderDocument {
    static let bundled: Document? = {
        guard let file = Bundle.module.url(forResource: "main.tabbar", withExtension: "loomb", subdirectory: "Loom") else {
            return nil
        }
        return try? Document(data: Data(contentsOf: file), limits: .bundled)
    }()
}
