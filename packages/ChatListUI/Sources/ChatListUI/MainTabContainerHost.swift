import Foundation
import InputDataUI
import LoomUI
import FoundationUtils; import TelegramTheme
import TelegramContext

private final class TabOwner {
    weak var host: MainTabContainerHost?
}

public final class MainTabContainerHost {
    private let context: (any AccountContextProtocol)?
    private var screen: LoomScreenController? { controller as? LoomScreenController }

    init(context: (any AccountContextProtocol)?) {
        self.context = context
    }
    deinit { cancelPendingShow?() }

    public static func active(in controller: LoomScreenHost?) -> LoomScreenHost? {
        let owner: TabOwner? = (controller as? LoomScreenController)?.hostObject("main.tabs")
        return owner?.host?.current
    }

    public private(set) lazy var controller: LoomScreenHost = {
        let environment = (context as? LoomUIContextProviding)?.loomUI ?? LoomUIEnvironment {
            LoomUIContext(theme: .light, localize: { $0 })
        }
        let media: LoomNativeControlFactory = { [weak self] element, _ in
            guard let self else { return nil }
            let key = element.style.image
            if key == "tabbar", let chrome = self.surface.chrome {
                return LoomDocumentModalView.HostedControl(view: chrome.screen.view)
            }
            guard let page = self.tabs.first(where: { MainTabBarModel.key($0) == key }) else { return nil }
            return LoomDocumentModalView.HostedControl(view: page.controller.view)
        }
        guard let screen = LoomScreens.controller("main.tabs", environment: environment, account: context, native: ["media": media]) as? LoomScreenController else { return LoomScreenHost() }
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
            screen?.platformView?.updateNow()
        }
        screen.set("chrome", .bool(surface.chrome != nil))
        return screen
    }()
    private var stack = LoomSectionStack<TabAnimatedItem>()
    private var tabs: [TabAnimatedItem] { stack.items }
    public var selectedTabIndex: Int { stack.selectedIndex }
    public private(set) var tabBarHidden = false
    public var didChangedIndex: (Int) -> Void = { _ in }
    public var didReorderTabs: () -> Void = {}
    var requestSelection: (LoomScreenHost, @escaping () -> Void) -> Void = { _, select in select() }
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
    private weak var mounted: LoomScreenHost?
    private var cancelPendingShow: (() -> Void)?

    public var contentBottomInset: CGFloat {
        controller.loadViewIfNeeded()
        return CGFloat(screen?.currentState["inset"]?.asDouble ?? 0)
    }

    public var count: Int { tabs.count }
    public var isEmpty: Bool { tabs.isEmpty }

    public func installChrome(context: any AccountContextProtocol, menus: MainTabBarMenus?) {
        surface.installChrome(context: context, menus: menus)
    }

    public func tab(at index: Int) -> TabAnimatedItem {
        return tabs[index]
    }

    func identifier(of tab: TabAnimatedItem) -> String { identifyTab(tab.controller) ?? "" }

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
        tab.controller.updateContainerContentInsets(contentInsets)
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
                tab.controller.updateContainerContentInsets(contentInsets)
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
        let currentMatches = tabs.indices.contains(index) && current === tabs[index].controller
        if surface.chrome?.select(index: index, count: tabs.count, selectedIndex: selectedTabIndex, currentMatches: currentMatches) != true,
           index != selectedTabIndex || !currentMatches {
            selectTab(at: index)
        }
    }

    public func selectTab(at index: Int) {
        guard tabs.indices.contains(index) else {
            return
        }
        let target = tabs[index].controller
        requestSelection(target) { [weak self, weak previous = current, weak target] in
            guard let self, self.current === previous, let target, let index = self.index(of: target) else { return }
            self.stack.select(index)
            self.surface.reload()
            self.show(self.tabs[index], index: index)
        }
        if current !== target { surface.reload() }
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
            tab.controller.updateContainerContentInsets(contentInsets)
        }
    }

    private var contentInsets: NSEdgeInsets {
        var insets = controller.containerContentInsets
        insets.bottom += contentBottomInset
        return insets
    }

    private func hide(_ page: LoomScreenHost, animated: Bool) {
        _ = page.window?.makeFirstResponder(nil)
        pages(of: page).forEach { $0.viewWillDisappear(animated) }
        let fading = animated && (surface.chrome?.fade(page, out: true, completion: { [weak self, weak page] in
            guard let self, let page, self.mounted !== page else { return }
            self.unmount(page)
            self.surface.chrome?.stopFade(page)
        }) ?? false)
        if !fading { unmount(page) }
        pages(of: page).forEach { $0.viewDidDisappear(animated) }
    }

    private func detach(_ page: LoomScreenHost) {
        if current === page { cancelPendingShow?(); cancelPendingShow = nil; current = nil }
        guard page.isLoaded() else { return }
        if mounted === page {
            mounted = nil
            hide(page, animated: false)
        } else {
            unmount(page)
        }
        surface.chrome?.stopFade(page)
    }

    private func pages(of tab: LoomScreenHost) -> [LoomScreenHost] {
        guard let navigation = tab as? LoomNavigationHost, !navigation.applyAppearOnLoad else { return [tab] }
        return [tab, navigation.controller]
    }

    private func unmount(_ page: LoomScreenHost) {
        screen?.handle("remove", [.string(MainTabBarModel.key(page))])
        screen?.platformView?.updateNow()
    }

    private func show(_ item: TabAnimatedItem, index: Int) {
        let controller = item.controller
        guard current !== controller else {
            return
        }
        cancelPendingShow?()
        cancelPendingShow = nil
        let animated = current != nil && !LoomPlatformView.isReplacingAppearance
        controller._frameRect = self.controller.bounds
        controller.updateContainerContentInsets(contentInsets)
        let mount: () -> Void = { [weak self, weak controller] in
            guard let self, let controller else { return }
            self.cancelPendingShow = nil
            guard self.mounted !== controller else { return }
            if let previous = self.mounted { self.hide(previous, animated: animated) }
            self.mounted = controller
            self.surface.chrome?.stopFade(controller)
            controller.updateContainerContentInsets(self.contentInsets)
            self.pages(of: controller).forEach { $0.viewWillAppear(false) }
            self.screen?.handle("show", [.string(MainTabBarModel.key(item))])
            self.screen?.platformView?.updateNow()
            if animated { _ = self.surface.chrome?.fade(controller, out: false, completion: nil) }
            self.pages(of: controller).forEach { $0.viewDidAppear(false) }
            (controller as? LoomNavigationHost)?.applyAppearOnLoad = false
        }
        current = controller
        if controller is LoomScreenController { controller.loadViewIfNeeded(self.controller.bounds) }
        if controller is LoomScreenController, !controller.didSetReady {
            var pending: (() -> Void)? = mount
            let showOnce = { let action = pending; pending = nil; action?() }
            let cancel = LoomController.waitUntilReady(controller, showOnce)
            if pending != nil { delay(LoomNavigationHost.readinessGrace, closure: showOnce) }
            cancelPendingShow = { pending = nil; cancel() }
        } else {
            mount()
        }
        didChangedIndex(index)
    }
}
