import TGUIKit

public final class MainTabSlots {
    private let container: MainTabContainer
    public private(set) var order: MainTabOrder
    private let controller: (MainTab) -> ViewController?
    private let makeTab: (MainTab) -> TabItem?
    private var pending: [MainTab: Bool] = [:]
    public private(set) var isInstalled = false

    public init(container: MainTabContainer, order: MainTabOrder, controller: @escaping (MainTab) -> ViewController?, makeTab: @escaping (MainTab) -> TabItem?) {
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
