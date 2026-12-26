import Foundation; import PlatformServices
import InputDataUI
import LoomUI
import LoomCore

public enum MainTab: String, CaseIterable {
    case contacts, calls, news, chats, settings
}

public struct MainTabOrder {
    static var document: Document? {
        try? LoomScreenSource.bundled(id: "main.tabbar", bundle: .module).bundledDocument()
    }

    public static let defaultsKey = "MainTabOrder"

    public private(set) var tabs: [MainTab]
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .settings) {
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
        guard let document, let result = MainLayoutReply.read(document, handler, arguments, event: "tabOrderResult").asList else { return nil }
        let tabs = result.compactMap { $0.asString.flatMap(MainTab.init(rawValue:)) }
        return tabs.count == result.count ? tabs : nil
    }
}

public final class MainTabSlots {
    private let container: MainTabContainer
    public private(set) var order: MainTabOrder
    private let controller: (MainTab) -> LoomScreenHost?
    private let makeTab: (MainTab) -> TabAnimatedItem?
    private var pending: [MainTab: Bool] = [:]
    public private(set) var isInstalled = false

    public init(container: MainTabContainer, order: MainTabOrder, controller: @escaping (MainTab) -> LoomScreenHost?, makeTab: @escaping (MainTab) -> TabAnimatedItem?) {
        self.container = container
        self.order = order
        self.controller = controller
        self.makeTab = makeTab
        (container as? MainTabContainerHost)?.identifyTab = { [weak self] page in
            guard let self else { return nil }
            return MainTab.allCases.first { self.controller($0) === page }?.rawValue
        }
    }

    public func index(of tab: MainTab) -> Int? {
        return controller(tab).flatMap { container.index(of: $0) }
    }

    public func install(showsNews: Bool, showsContactsSlot: Bool) {
        guard !isInstalled else {
            return
        }
        isInstalled = true
        let initial = order.initialTabs(showsNews: showsNews, showsContactsSlot: showsContactsSlot)
        let shown = order.tabs.filter { pending[$0] ?? initial.contains($0) }
        pending = [:]
        for tab in shown {
            if let item = makeTab(tab) {
                container.add(tab: item)
            }
        }
    }

    public func setVisible(_ tab: MainTab, _ isVisible: Bool) {
        guard isInstalled else {
            pending[tab] = isVisible
            return
        }
        guard let target = controller(tab) else {
            return
        }
        if let index = container.index(of: target) {
            guard !isVisible else {
                return
            }
            if container.current === target {
                container.select(index: self.index(of: .chats) ?? 0)
            }
            container.remove(at: index)
        } else if isVisible, let index = order.insertionIndex(of: tab, isShown: { self.index(of: $0) != nil }), let item = makeTab(tab) {
            container.insert(tab: item, at: index)
        }
    }

    public func saveOrder() {
        order.save(visible: MainTabOrder.visibleOrder { self.index(of: $0) })
    }
}
