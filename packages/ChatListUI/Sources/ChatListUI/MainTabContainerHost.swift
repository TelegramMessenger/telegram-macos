import AppKit
import TGUIKit
import TelegramContext

public protocol MainTabContainer: ViewController {
    var current: ViewController? { get }
    var contentBottomInset: CGFloat { get }
    var didChangedIndex: (Int) -> Void { get set }
    var allowsTabReordering: Bool { get set }
    var didReorderTabs: () -> Void { get set }
    var count: Int { get }
    var isEmpty: Bool { get }
    func add(tab: TabItem)
    func insert(tab: TabItem, at index: Int)
    func remove(at index: Int)
    func replace(tab: TabItem, at index: Int)
    func tab(at index: Int) -> TabItem
    func index(of controller: ViewController) -> Int?
    func select(index: Int)
    func control(for index: Int) -> Control
    func hideTabView(_ hide: Bool)
    func installChrome(context: any AccountContextProtocol, menus: MainTabBarMenus?)
}

public func makeMainTabContainer() -> MainTabContainerHost {
    MainTabContainerHost()
}

public final class MainTabContainerHost: ViewController, MainTabContainer, MainTabBarContainer {
    static let barInset: CGFloat = 64
    static let fadeDuration: Double = 0.15

    private var tabs: [TabItem] = []
    public private(set) var selectedTabIndex: Int = 0
    public private(set) var tabBarHidden = false
    public var didChangedIndex: (Int) -> Void = { _ in }
    public var didReorderTabs: () -> Void = {}
    public var didChangeTabs: () -> Void = {}
    public var identifyTab: (ViewController) -> String? = { _ in nil }
    public var allowsTabReordering = false {
        didSet {
            if allowsTabReordering != oldValue {
                surface.reload()
            }
        }
    }

    lazy var surface = MainTabContainerLoomBar(container: self)

    public weak var current: ViewController? {
        didSet {
            current?.navigationController = self.navigationController
        }
    }

    public override var navigationController: NavigationViewController? {
        didSet {
            current?.navigationController = self.navigationController
        }
    }

    public override var redirectUserInterfaceCalls: Bool {
        return true
    }

    public var contentBottomInset: CGFloat {
        return tabBarHidden ? 0 : MainTabContainerHost.barInset
    }

    public var count: Int {
        return tabs.count
    }

    public var tabCount: Int {
        return tabs.count
    }

    public var isEmpty: Bool {
        return tabs.isEmpty
    }

    private var genericView: MainTabContainerView {
        return view as! MainTabContainerView
    }

    public override func viewClass() -> AnyClass {
        return MainTabContainerView.self
    }

    public override func loadView() {
        super.loadView()
        genericView.autoresizingMask = []
        genericView.layoutBar = { [weak self] size, transition in
            self?.surface.layout(size: size, transition: transition)
        }
        genericView.updateBarTheme = { [weak self] theme in
            self?.surface.updateLocalizationAndTheme(theme: theme)
        }
        genericView.install(bar: surface.view)
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        for tab in tabs where tab.controller.isLoaded() {
            tab.controller.updateLocalizationAndTheme(theme: theme)
        }
    }

    public func installChrome(context: any AccountContextProtocol, menus: MainTabBarMenus?) {
        surface.installChrome(context: context, menus: menus)
    }

    public func tab(at index: Int) -> TabItem {
        return tabs[index]
    }

    public func tabIdentifier(at index: Int) -> String {
        guard tabs.indices.contains(index) else {
            return ""
        }
        return identifyTab(tabs[index].controller) ?? ""
    }

    public func index(of controller: ViewController) -> Int? {
        return tabs.firstIndex(where: { $0.controller === controller })
    }

    public func add(tab: TabItem) {
        insert(tab: tab, at: tabs.count)
    }

    public func insert(tab: TabItem, at index: Int) {
        guard (0 ... tabs.count).contains(index), self.index(of: tab.controller) == nil else {
            return
        }
        if !tabs.isEmpty && selectedTabIndex >= index {
            selectedTabIndex += 1
        }
        tabs.insert(tab, at: index)
        surface.inserted(at: index)
        tab.controller.updateContainerContentInsets(contentInsets, transition: .immediate)
        didChangeTabs()
    }

    public func remove(at index: Int) {
        guard tabs.indices.contains(index) else {
            return
        }
        let removedSelection = index == selectedTabIndex
        tabs.remove(at: index)
        if selectedTabIndex > index {
            selectedTabIndex -= 1
        } else if removedSelection {
            selectedTabIndex = min(index, max(0, tabs.count - 1))
        }
        surface.removed(at: index)
        if removedSelection, tabs.indices.contains(selectedTabIndex) {
            show(tabs[selectedTabIndex], index: selectedTabIndex)
        }
        didChangeTabs()
    }

    public func replace(tab: TabItem, at index: Int) {
        guard tabs.indices.contains(index), (self.index(of: tab.controller) ?? index) == index else {
            return
        }
        if tab.accessibilityTitle == nil {
            tab.accessibilityTitle = tabs[index].accessibilityTitle
        }
        tabs[index] = tab
        surface.replaced(at: index)
        didChangeTabs()
    }

    public func moveTab(from: Int, to: Int) {
        guard tabs.indices.contains(from), tabs.indices.contains(to), from != to else {
            return
        }
        let selected = tabs.indices.contains(selectedTabIndex) ? tabs[selectedTabIndex] : nil
        tabs.insert(tabs.remove(at: from), at: to)
        if let selected, let index = tabs.firstIndex(where: { $0 === selected }) {
            selectedTabIndex = index
        }
        surface.moved(from: from, to: to)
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
        selectedTabIndex = index
        surface.reload()
        show(tabs[index], index: index)
    }

    public func repeatTab() {
        current?.scrollup()
    }

    public func control(for index: Int) -> Control {
        return anchorControl(for: index)
    }

    public func anchorControl(for index: Int) -> Control {
        return surface.anchorControl(for: index)
    }

    public func hideTabView(_ hide: Bool) {
        tabBarHidden = hide
        surface.reload()
        current?.view.frame = bounds
        for tab in tabs {
            tab.controller.updateContainerContentInsets(contentInsets, transition: .immediate)
        }
    }

    private var contentInsets: NSEdgeInsets {
        var insets = containerContentInsets
        insets.bottom += contentBottomInset
        return insets
    }

    public override func updateContainerContentInsets(_ insets: NSEdgeInsets, transition: ContainedViewLayoutTransition) {
        super.updateContainerContentInsets(insets, transition: transition)
        guard isLoaded() else {
            return
        }
        for tab in tabs {
            tab.controller.updateContainerContentInsets(contentInsets, transition: transition)
        }
    }

    public override func updateFrame(_ frame: NSRect, transition: ContainedViewLayoutTransition) {
        super.updateFrame(frame, transition: transition)
        genericView.updateFrame(frame, transition: transition)
    }

    private func show(_ item: TabItem, index: Int) {
        let controller = item.controller
        guard current !== controller else {
            return
        }
        let animated = current != nil
        if let previous = current {
            _ = previous.window?.makeFirstResponder(nil)
            previous.viewWillDisappear(false)
            previous.view.layer?.animateAlpha(from: 1, to: 0, duration: MainTabContainerHost.fadeDuration, removeOnCompletion: false, completion: { [weak self, weak previous] _ in
                if self?.current !== previous {
                    previous?.view.removeFromSuperview()
                }
            })
            previous.viewDidDisappear(false)
        }
        controller._frameRect = bounds
        controller.view.frame = controller._frameRect
        controller.view.layer?.removeAnimation(forKey: "opacity")
        controller.updateContainerContentInsets(contentInsets, transition: .immediate)
        controller.viewWillAppear(false)
        genericView.addPage(controller.view)
        if animated {
            controller.view.layer?.animateAlpha(from: 0, to: 1, duration: MainTabContainerHost.fadeDuration)
        }
        controller.viewDidAppear(false)
        current = controller
        didChangedIndex(index)
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        current?.viewWillAppear(animated)
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        current?.viewDidAppear(animated)
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        current?.viewWillDisappear(animated)
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        current?.viewDidDisappear(animated)
    }
}

final class MainTabContainerView: View {
    private(set) weak var barView: NSView?
    var layoutBar: ((NSSize, ContainedViewLayoutTransition) -> Void)?
    var updateBarTheme: ((PresentationTheme) -> Void)?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        background = .clear
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func install(bar: NSView) {
        barView?.removeFromSuperview()
        barView = bar
        bar.frame = bounds
        addSubview(bar)
        layoutBar?(bounds.size, .immediate)
    }

    func addPage(_ page: NSView) {
        if let barView, barView.superview === self {
            addSubview(page, positioned: .below, relativeTo: barView)
        } else {
            addSubview(page)
        }
    }

    var pages: [NSView] {
        return subviews.filter { $0 !== barView }
    }

    func updateFrame(_ frame: NSRect, transition: ContainedViewLayoutTransition) {
        for page in pages {
            transition.updateFrame(view: page, frame: frame.size.bounds)
        }
        layoutBar?(frame.size, transition)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        updateFrame(frame, transition: .immediate)
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        background = .clear
        updateBarTheme?(theme)
    }
}
