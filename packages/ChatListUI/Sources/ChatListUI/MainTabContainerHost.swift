import Foundation
import InputDataUI
import LoomUI
import LoomAppKit; import FoundationUtils; import TelegramTheme
import TelegramContext

public protocol MainTabContainer: AnyObject {
    var current: LoomScreenHost? { get }
    func add(tab: TabAnimatedItem)
    func insert(tab: TabAnimatedItem, at index: Int)
    func remove(at index: Int)
    func index(of controller: LoomScreenHost) -> Int?
    func select(index: Int)
}

public func makeMainTabContainer(context: (any AccountContextProtocol)? = nil) -> MainTabContainerHost {
    MainTabContainerHost(context: context)
}

private final class TabOwner {
    weak var host: MainTabContainerHost?
}

public final class MainTabContainerHost: MainTabContainer, MainTabBarContainer {
    private let context: (any AccountContextProtocol)?
    public private(set) lazy var controller: LoomScreenHost = makeScreen()
    private var screen: LoomScreenController? { controller as? LoomScreenController }

    init(context: (any AccountContextProtocol)? = nil) {
        self.context = context
    }

    public static func active(in controller: LoomScreenHost?) -> LoomScreenHost? {
        let owner: TabOwner? = (controller as? LoomScreenController)?.hostObject("main.tabs")
        return owner?.host?.current
    }

    private func makeScreen() -> LoomScreenHost {
        let environment = (context as? LoomUIContextProviding)?.loomUI ?? LoomUIEnvironment {
            LoomUIContext(theme: .light, localize: { $0 })
        }
        let media: LoomNativeControlFactory = { [weak self] element, _ in
            guard let self else { return nil }
            let key = element.style.image
            if key == "tabbar", let chrome = self.surface.chrome {
                return LoomDocumentModalView.HostedControl(view: chrome.view)
            }
            guard let page = self.tabs.first(where: { MainTabBarModel.key($0) == key }) else { return nil }
            return LoomDocumentModalView.HostedControl(view: page.controller.view)
        }
        guard let screen = LoomScreens.make(.bundled(id: "main.tabs", bundle: .module), environment: environment, account: context, media: media) as? LoomScreenController else { return LoomScreenHost() }
        screen.isEmbeddedPage = true
        screen.hostObject("main.tabs", make: TabOwner.init).host = self
        screen.onEvent = { [weak self] event, args in
            guard let self else { return }
            if event == "size", args.count == 2, let width = args[0].asFiniteDouble, let height = args[1].asFiniteDouble {
                self.surface.layout(size: NSSize(width: width, height: height))
            }
            if event == "insets" { self.applyInsets() }
        }
        surface.onInstall = { [weak screen] in
            screen?.set("chrome", .bool(true))
            screen?.loomView?.updateNow()
        }
        screen.set("chrome", .bool(surface.chrome != nil))
        return screen
    }
    private var stack = LoomSectionStack<TabAnimatedItem>()
    private var tabs: [TabAnimatedItem] { stack.items }
    public var selectedTabIndex: Int { stack.selectedIndex }
    public private(set) var tabBarHidden = false
    public var didChangedIndex: (Int) -> Void = { _ in }
    public var didReorderTabs: () -> Void = {}
    public var presentSeparately: ((LoomScreenHost) -> Bool)?
    public var didChangeTabs: () -> Void = {}
    public var identifyTab: (LoomScreenHost) -> String? = { _ in nil }
    public var allowsTabReordering = false {
        didSet { if allowsTabReordering != oldValue { surface.reload() } }
    }

    lazy var surface = MainTabContainerLoomBar(container: self)

    public weak var current: LoomScreenHost? {
        didSet { current?.navigationController = navigationController }
    }

    public weak var navigationController: LoomNavigationHost? {
        didSet { current?.navigationController = navigationController }
    }

    public var contentBottomInset: CGFloat {
        controller.loadViewIfNeeded()
        return CGFloat(screen?.currentState["inset"]?.asDouble ?? 0)
    }

    public var count: Int { tabs.count }
    public var tabCount: Int { count }
    public var isEmpty: Bool { tabs.isEmpty }

    public func updateLocalizationAndTheme(theme: PresentationTheme) {
        controller.updateLocalizationAndTheme(theme: theme)
        for tab in tabs where tab.controller.isLoaded() {
            tab.controller.updateLocalizationAndTheme(theme: theme)
        }
    }

    public func installChrome(context: any AccountContextProtocol, menus: MainTabBarMenus?) {
        surface.installChrome(context: context, menus: menus)
    }

    public func tab(at index: Int) -> TabAnimatedItem {
        return tabs[index]
    }

    public func tabIdentifier(at index: Int) -> String {
        guard tabs.indices.contains(index) else {
            return ""
        }
        return identifyTab(tabs[index].controller) ?? ""
    }

    public func index(of controller: LoomScreenHost) -> Int? {
        return tabs.firstIndex(where: { $0.controller === controller })
    }

    public func add(tab: TabAnimatedItem) {
        insert(tab: tab, at: tabs.count)
    }

    public func insert(tab: TabAnimatedItem, at index: Int) {
        guard (0 ... tabs.count).contains(index), self.index(of: tab.controller) == nil else {
            return
        }
        stack.insert(tab, at: index)
        surface.reload()
        tab.controller.updateContainerContentInsets(contentInsets, transition: .immediate)
        didChangeTabs()
    }

    public func remove(at index: Int) {
        guard tabs.indices.contains(index) else {
            return
        }
        let removedSelection = index == selectedTabIndex
        detach(stack.remove(at: index).controller)
        surface.reload()
        if removedSelection, tabs.indices.contains(selectedTabIndex) {
            show(tabs[selectedTabIndex], index: selectedTabIndex)
        }
        didChangeTabs()
    }

    public func replace(tab: TabAnimatedItem, at index: Int) {
        guard tabs.indices.contains(index), (self.index(of: tab.controller) ?? index) == index else {
            return
        }
        if tab.accessibilityTitle == nil {
            tab.accessibilityTitle = tabs[index].accessibilityTitle
        }
        let previous = tabs[index].controller
        let replacingPage = previous !== tab.controller
        let wasCurrent = previous === current
        stack.replace(at: index, with: tab)
        if replacingPage {
            detach(previous)
            if wasCurrent {
                show(tab, index: index)
            } else {
                tab.controller.updateContainerContentInsets(contentInsets, transition: .immediate)
            }
        }
        surface.reload()
        didChangeTabs()
    }

    public func moveTab(from: Int, to: Int) {
        guard tabs.indices.contains(from), tabs.indices.contains(to), from != to else {
            return
        }
        stack.move(from: from, to: to)
        surface.reload()
        didReorderTabs()
        didChangeTabs()
    }

    public func select(index: Int) {
        let valid = tabs.indices.contains(index)
        let currentMatches = valid && current === tabs[index].controller
        if surface.select(index: index, count: tabs.count, selectedIndex: selectedTabIndex, currentMatches: currentMatches) {
            return
        }
        guard valid else {
            return
        }
        if index != selectedTabIndex || !currentMatches {
            selectTab(at: index)
        }
    }

    public func selectTab(at index: Int) {
        guard tabs.indices.contains(index) else {
            return
        }
        if presentSeparately?(tabs[index].controller) == true { surface.reload(); return }
        stack.select(index)
        surface.reload()
        show(tabs[index], index: index)
    }

    public func repeatTab() {
        current?.scrollup()
    }

    public func hideTabView(_ hide: Bool) {
        tabBarHidden = hide
        surface.reload()
        controller.loadViewIfNeeded()
        screen?.handle("visibility", [.bool(hide)])
        applyInsets()
    }

    private func applyInsets() {
        for tab in tabs {
            tab.controller.updateContainerContentInsets(contentInsets, transition: .immediate)
        }
    }

    private var contentInsets: NSEdgeInsets {
        var insets = controller.containerContentInsets
        insets.bottom += contentBottomInset
        return insets
    }

    private func detach(_ page: LoomScreenHost) {
        guard page.isLoaded() else { return }
        if current === page {
            _ = page.window?.makeFirstResponder(nil)
            page.viewWillDisappear(false)
            current = nil
            unmount(page)
            page.viewDidDisappear(false)
        } else {
            unmount(page)
        }
        surface.chrome?.stopFade(page)
    }

    private func unmount(_ page: LoomScreenHost) {
        screen?.handle("remove", [.string(MainTabBarModel.key(page))])
        screen?.loomView?.updateNow()
    }

    private func show(_ item: TabAnimatedItem, index: Int) {
        let controller = item.controller
        guard current !== controller else {
            return
        }
        let animated = current != nil && !LoomView.isReplacingAppearance
        if let previous = current {
            _ = previous.window?.makeFirstResponder(nil)
            previous.viewWillDisappear(false)
            let fading = animated && (surface.chrome?.fade(previous, out: true, completion: { [weak self, weak previous] in
                guard let self, let previous, self.current !== previous else { return }
                self.unmount(previous)
                self.surface.chrome?.stopFade(previous)
            }) ?? false)
            if !fading {
                unmount(previous)
            }
            previous.viewDidDisappear(false)
        }
        controller._frameRect = self.controller.bounds
        surface.chrome?.stopFade(controller)
        controller.updateContainerContentInsets(contentInsets, transition: .immediate)
        controller.viewWillAppear(false)
        screen?.handle("show", [.string(MainTabBarModel.key(item))])
        screen?.loomView?.updateNow()
        if animated {
            _ = surface.chrome?.fade(controller, out: false, completion: nil)
        }
        controller.viewDidAppear(false)
        current = controller
        didChangedIndex(index)
    }
}
