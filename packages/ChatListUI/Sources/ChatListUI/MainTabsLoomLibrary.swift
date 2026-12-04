import Foundation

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
        var order: [MainTab] = []
        for tab in saved.compactMap(MainTab.init(rawValue:)) + MainTab.allCases where !order.contains(tab) {
            order.append(tab)
        }
        if !saved.contains(MainTab.news.rawValue), let chatIndex = order.firstIndex(of: .chats), let newsIndex = order.firstIndex(of: .news), newsIndex != chatIndex + 1 {
            order.remove(at: newsIndex)
            order.insert(.news, at: order.firstIndex(of: .chats).map { $0 + 1 } ?? order.count)
        }
        return order
    }

    public func initialTabs(showsNews: Bool, showsContactsSlot: Bool) -> [MainTab] {
        tabs.filter { ($0 != .news || showsNews) && ($0 != .contacts || showsContactsSlot) }
    }

    public func insertionIndex(of tab: MainTab, isShown: (MainTab) -> Bool) -> Int? {
        var count = 0
        for current in tabs {
            if current == tab {
                return count
            }
            if isShown(current) {
                count += 1
            }
        }
        return nil
    }

    public static func visibleOrder(index: (MainTab) -> Int?) -> [MainTab] {
        MainTab.allCases.compactMap { tab in index(tab).map { (index: $0, tab: tab) } }.sorted { $0.index < $1.index }.map(\.tab)
    }

    public mutating func save(visible: [MainTab]) {
        var order = visible
        for (index, tab) in tabs.enumerated() where !visible.contains(tab) {
            order.insert(tab, at: min(index, order.count))
        }
        tabs = order
        defaults.set(order.map(\.rawValue), forKey: MainTabOrder.defaultsKey)
    }
}
