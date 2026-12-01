import Cocoa
import Localization
import TGUIKit
import TelegramCore
import HiddenChats
import InAppSettings
import Postbox
import SwiftSignalKit
import KeyboardKey
import NewsUI
import AIAssistantUI
import LocalAgent

#if !APP_STORE
import Sparkle
import FoundationUtils
#endif

enum UpdateButtonState {
    case common
    case important
    case critical
}

final class UpdateTabView : Control {
    let textView: TextView = TextView()
    let imageView: ImageView = ImageView()
    let shimmer = ShimmerEffectView()
    let progressView: ProgressIndicator = ProgressIndicator(frame: NSMakeRect(0, 0, 24, 24))
    private let glassView = LiquidGlassView(frame: .zero, cornerRadius: 20)
    private var updateState: UpdateButtonState = .common
    
    var bottomOverlayChanged: (() -> Void)?

    override var isHidden: Bool {
        didSet {
            glassView.isHidden = isHidden
            if isHidden != oldValue {
                bottomOverlayChanged?()
            }
        }
    }

    var isChatList: Bool = false
    
    var isInstalling: Bool = false {
        didSet {
            updateContent(animated: isInstalling != oldValue)
        }
    }
    
    var layoutState: SplitViewState = .dual {
        didSet {
            updateContent(animated: false)
        }
    }

    var preferredWidth: CGFloat {
        if layoutState == .minimisize {
            return 40
        }
        return isInstalling ? 60 : textView.frame.width + 40
    }

    private func updateContent(animated: Bool) {
        shimmer.change(opacity: isInstalling ? 0 : 1, animated: animated)
        textView.isHidden = isInstalling || layoutState == .minimisize
        progressView.isHidden = !isInstalling
        imageView.isHidden = isInstalling || layoutState != .minimisize
        if isChatList, let superview, frame.width != preferredWidth {
            change(size: NSMakeSize(preferredWidth, frame.height), animated: animated, timingFunction: .spring)
            change(pos: NSMakePoint(superview.bounds.focus(frame.size).minX, frame.minY), animated: animated, timingFunction: .spring)
        }
        needsLayout = true
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backgroundColor = .clear
        layer?.masksToBounds = false
        glassView.isEventLess = true
        glassView.parksWhenHidden = true
        addSubview(glassView)
        interactiveGlassView = glassView
        scaleOnClick = true
        textView.userInteractionEnabled = false
        textView.isSelectable = false
        textView.disableBackgroundDrawing = true
        textView.isAccessibilityDecorative = true
        addSubview(textView)
        progressView.isEventLess = true
        progressView.isAccessibilityDecorative = true
        addSubview(progressView)
        imageView.isEventLess = true
        imageView.isAccessibilityDecorative = true
        addSubview(imageView)
        shimmer.isEventLess = true
        shimmer.layer?.masksToBounds = true
        addSubview(shimmer)
        shimmer.isStatic = true
        updateLocalizationAndTheme(theme: theme)
    }
    
    override func cursorUpdate(with event: NSEvent) {
        NSCursor.pointingHand.set()
    }
    
    func update(_ state: UpdateButtonState) {
        updateState = state
        updateLocalizationAndTheme(theme: theme)
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        let theme = theme as! TelegramPresentationTheme
        let tint: NSColor
        switch updateState {
        case .common:
            tint = theme.colors.accent
        case .important:
            tint = theme.colors.greenUI
        case .critical:
            tint = theme.colors.redUI
        }
        glassView.customTint = tint
        let foreground = tint.lightness > 0.8 ? NSColor(0x000000) : NSColor(0xffffff)
        let layout = TextViewLayout(.initialize(string: strings().updateUpdateTelegram, color: foreground, font: .medium(.title)), maximumNumberOfLines: 1)
        layout.measure(width: max(280, frame.width))
        textView.update(layout)
        imageView.image = NSImage(resource: .iconAppUpdate).precomposed(foreground)
        imageView.sizeToFit()
        progressView.progressColor = foreground
        setAccessibilityLabel(strings().updateUpdateTelegram)
        updateContent(animated: false)
    }

    override func layout() {
        super.layout()
        let cornerRadius: CGFloat = isChatList ? bounds.height / 2 : 0
        layer?.cornerRadius = cornerRadius
        glassView.cornerRadius = cornerRadius
        glassView.frame = bounds
        glassView.updateLayout(size: bounds.size, transition: .immediate)
        shimmer.frame = bounds
        shimmer.layer?.cornerRadius = cornerRadius
        if bounds.width > 0, bounds.height > 0 {
            shimmer.updateAbsoluteRect(bounds, within: bounds.size)
            shimmer.update(backgroundColor: .clear, foregroundColor: .clear, shimmeringColor: NSColor.white.withAlphaComponent(0.3), shapes: [.roundedRect(rect: bounds, cornerRadius: cornerRadius)], horizontal: true, size: bounds.size)
        }
        textView.center()
        progressView.center()
        imageView.center()
        bottomOverlayChanged?()
        
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

final class UpdateTabController: GenericViewController<UpdateTabView> {
    private let disposable = MetaDisposable()
    private let shakeDisposable = MetaDisposable()
    private let context: SharedAccountContext
    private var state: UpdateButtonState = .common {
        didSet {
            genericView.update(state)
        }
    }
    private var parentSize: NSSize = .zero
    private let stateDisposable = MetaDisposable()
    #if !APP_STORE
    private var appcastItem: SUAppcastItem? {
        didSet {
            
            genericView.isHidden = appcastItem == nil
            
            
            var state = self.state
            
            if appcastItem != oldValue {
                if let appcastItem = appcastItem {
                    if appcastItem.isCritical {
                        state = .critical
                        stateDisposable.set(nil)
                    } else if oldValue == nil {
                        state = .common
                        
                        let importantDelay: Double = 60 * 60 * 24
                        let criticalDelay: Double = 60 * 60 * 24
                        let updateSignal = Signal<UpdateButtonState, NoError>.single(.important) |> delay(importantDelay, queue: .mainQueue()) |> then(.single(.critical) |> delay(criticalDelay, queue: .mainQueue()))
                        
                        stateDisposable.set(updateSignal.start(next: { [weak self] newState in
                            self?.state = newState
                        }))
                        
                    }
                    
                } else {
                    stateDisposable.set(nil)
                }
            }
            self.state = state
//            self.updateLayout(self.context.layout, parentSize: parentSize, isChatList: true)
        }
    }
    #endif
    init(_ context: SharedAccountContext) {
        self.context = context
        super.init()
        self.bar = NavigationBarStyle(height: 0)
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        let context = self.context
        
        
        genericView.set(background: .clear, for: .Normal)
        genericView.isHidden = true
        
        #if APP_STORE
        
        let signal = Signal<Void, NoError>.single(Void()) |> then(.single(Void()) |> delay(24 * 60 * 60, queue: .mainQueue()) |> restart)

        disposable.set(signal.start(next: { [weak self] in
            checkForAppstoreUpdate(completion: { needToUpdate in
                self?.genericView.isHidden = !needToUpdate
                self?.state = .common
            })
        }))
        genericView.set(handler: { control in
            execute(inapp: inAppLink.external(link: itunesAppLink, false))
            control.isHidden = true
        }, for: .Click)
        #else
        disposable.set((appUpdateStateSignal |> deliverOnMainQueue).start(next: { [weak self] state in
            switch state.loadingState {
            case let .readyToInstall(item):
                self?.appcastItem = item
                self?.genericView.isInstalling = false
            case .installing:
                self?.genericView.isInstalling = true
            default:
                self?.appcastItem = nil
                self?.genericView.isInstalling = false
            }
        }))
        
        genericView.set(handler: { _ in
            updateApplication(sharedContext: context)
        }, for: .Click)
        #endif
        
        
        
    }
    
    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        #if !APP_STORE
        let item = self.appcastItem
        self.appcastItem = item
        #endif
    
    }
    
    func updateLayout(_ layout: SplitViewState, parentSize: NSSize, isChatList: Bool) {
        genericView.isChatList = isChatList
        genericView.layoutState = layout
        self.parentSize = parentSize
        if isChatList && layout == .minimisize {
            let side: CGFloat = 40
            genericView.setFrameSize(NSMakeSize(side, side))
            genericView.layer?.cornerRadius = side / 2
            genericView.centerX(y: parentSize.height - side - 10)
            shakeDisposable.set(nil)
        } else if isChatList {
            genericView.setFrameSize(NSMakeSize(genericView.preferredWidth, 40))
            genericView.layer?.cornerRadius = genericView.frame.height / 2
            let bottom = parentSize.height - genericView.frame.height
            genericView.centerX(y: bottom - 60)

            let shakeDelay: Double = 60 * 60


            let signal = Signal<Void, NoError>.single(Void()) |> delay(shakeDelay, queue: .mainQueue()) |> then(.single(Void()) |> delay(shakeDelay, queue: .mainQueue()) |> restart)
            self.shakeDisposable.set(signal.start(next: { [weak self] in
                self?.genericView.shake(beep: false)
            }))
        } else {
            genericView.setFrameSize(NSMakeSize(parentSize.width, 60))
            let bottom = parentSize.height - genericView.frame.height
            genericView.setFrameOrigin(NSMakePoint(0, layout == .minimisize ? bottom : bottom - 60))
            genericView.layer?.cornerRadius = 0
            shakeDisposable.set(nil)
        }
    }
    
    deinit {
        disposable.dispose()
        stateDisposable.dispose()
        shakeDisposable.dispose()
    }
}


final class MainController_View: View {
    private let bgView: View = View()
    private let contentView = View()
    private let glassView: LiquidGlassView

    /// 20pt on macOS 26+ to match the liquid-glass aesthetic (on macOS 27
    /// the window radius is raised to 28pt through private API, keeping
    /// this inset pane concentric). Older systems keep the subtle 8pt.
    private static var containerCornerRadius: CGFloat {
        if #available(macOS 26.0, *) {
            return 20
        }
        return 8
    }

    /// In single-window mode the surrounding chrome is smaller, so the
    /// inner corner shrinks to match: 14pt on macOS Tahoe (liquid glass),
    /// 4pt on older systems where the curve is already subtle.
    var compactCorners: Bool = false {
        didSet {
            if compactCorners != oldValue {
                applyCornerRadius()
            }
        }
    }

    private var currentCornerRadius: CGFloat {
        if compactCorners {
            return 0
        }
        return MainController_View.containerCornerRadius
    }

    private func applyCornerRadius() {
        let radius = currentCornerRadius
        bgView.layer?.cornerRadius = radius
        contentView.layer?.cornerRadius = radius
        glassView.cornerRadius = radius
    }

    required init(frame frameRect: NSRect) {
        let cornerRadius = MainController_View.containerCornerRadius
        glassView = LiquidGlassView(frame: frameRect.size.bounds, cornerRadius: cornerRadius, hasShadow: true, hasBorder: true, tintAlpha: 0, customTint: presentation.colors.background, forceBlur: true)
        super.init(frame: frameRect)

        self.layer?.masksToBounds = false
        self.backgroundColor = .clear

        bgView.backgroundColor = presentation.colors.background
        bgView.layer?.cornerRadius = cornerRadius
        bgView.layer?.masksToBounds = true

        contentView.backgroundColor = .clear
        contentView.layer?.cornerRadius = cornerRadius
        contentView.layer?.masksToBounds = true

        addSubview(bgView)
        addSubview(glassView)
        addSubview(contentView)
    }

    func addContentView(_ view: NSView) {
        contentView.addSubview(view)
    }

    override func accessibilityChildren() -> [Any]? {
        guard TGUIKitAccessibility.isEnabled else {
            return super.accessibilityChildren()
        }
        let base: [NSView] = [bgView, glassView, contentView]
        var content = NSAccessibility.unignoredChildren(from: base)
        let overlays = NSAccessibility.unignoredChildren(from: subviews.filter { view in !base.contains(where: { $0 === view }) })
        func frame(_ element: Any) -> CGRect {
            return (element as? NSAccessibilityProtocol)?.accessibilityFrame() ?? .zero
        }
        let overlayTop = overlays.map { frame($0).minY }.min() ?? 0
        let bottomTabs = content.indices
            .filter { (content[$0] as? NSAccessibilityProtocol)?.accessibilityRole() == .tabGroup && frame(content[$0]).maxY <= overlayTop + 1 }
            .min { frame(content[$0]).minY < frame(content[$1]).minY }
        content.insert(contentsOf: overlays, at: bottomTabs ?? content.count)
        return content
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        bgView.backgroundColor = theme.colors.background
        glassView.customTint = theme.colors.background
    }

    override func layout() {
        super.layout()
        updateLayout(size: bounds.size, transition: .immediate)
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        transition.updateFrame(view: bgView, frame: CGRect(origin: .zero, size: size))
        transition.updateFrame(view: contentView, frame: CGRect(origin: .zero, size: size))
        transition.updateFrame(view: glassView, frame: CGRect(origin: .zero, size: size))
        glassView.updateLayout(size: size, transition: transition)
    }
}

class MainViewController: TelegramGenericViewController<MainController_View> {

    private enum MainTab: String, CaseIterable {
        case contacts, calls, chats, news, settings
    }

    private static let tabOrderKey = "MainTabOrder"
    private lazy var tabOrder: [MainTab] = {
        let saved = UserDefaults.standard.stringArray(forKey: Self.tabOrderKey) ?? []
        var order: [MainTab] = []
        for tab in saved.compactMap(MainTab.init(rawValue:)) + MainTab.allCases where !order.contains(tab) {
            order.append(tab)
        }
        if !saved.contains(MainTab.news.rawValue), let chatIndex = order.firstIndex(of: .chats), let newsIndex = order.firstIndex(of: .news), newsIndex != chatIndex + 1 {
            order.remove(at: newsIndex)
            order.insert(.news, at: order.firstIndex(of: .chats).map { $0 + 1 } ?? order.count)
        }
        return order
    }()

    let chatList: ChatListController
    let navigation: NavigationViewController
    let tabController:TabBarController = TabBarController()

    override var agentScreen: AgentScreen {
        return tabController.current?.agentScreen ?? super.agentScreen
    }
    let contacts:NavigationViewController
    let settings:AccountViewController
    private let phoneCalls:RecentCallsViewController
    private let news: NewsController<AccountContext>
    private let layoutDisposable:MetaDisposable = MetaDisposable()
    private let updateController: UpdateTabController
    private let connectingStatusView: ConnectingStatusView = ConnectingStatusView(frame: NSRect(origin: .zero, size: ConnectingStatusView.collapsedSize))
    private let connectingStatusDisposable = MetaDisposable()

    override var containerCornerRadius: CGFloat {
        return 0
    }

    override func initializer() -> MainController_View {
        return MainController_View(frame: _frameRect)
    }

    override var backdorColor: NSColor {
        return .clear
    }

    override func viewDidResized(_ size: NSSize) {
        super.viewDidResized(size)
        self.genericView.updateLayout(size: bounds.size, transition: .immediate)
        tabController.view.frame = bounds
        self.navigation.frame = bounds
        self.contacts.frame = bounds
        updateController.updateLayout(context.layout, parentSize: size, isChatList: true)
        layoutConnectingStatusView()
        updateChatListBottomOverlays()
    }

    private func updateButtonBottomY(_ bottomY: CGFloat) -> CGFloat {
        if context.layout == .minimisize && !connectingStatusView.isHidden {
            return min(bottomY, connectingStatusView.frame.minY)
        }
        return bottomY
    }

    private func updateChatListBottomOverlays() {
        let updateView = updateController.genericView
        let activeController = tabController.current === navigation ? navigation.controller : nil
        if activeController?.isLoaded() != true || !(activeController?.view is PeerListContainerView) {
            let footer: CGFloat = showsAIAssistantTab && tabController.current === aiAssistantTab ? AIAssistantChats.tabFooterHeight : 0
            let bottom = updateButtonBottomY(bounds.height - tabController.contentBottomInset - footer)
            updateView.setFrameOrigin(NSMakePoint(updateView.frame.minX, bottom - updateView.frame.height - 12))
        }
        let updateContainer: (ViewController) -> Void = { [weak self, updateView] controller in
            guard controller.isLoaded(), let listView = controller.view as? PeerListContainerView else {
                return
            }
            listView.layoutBottomOverlay = { [weak self, weak listView, weak updateView] bottomY, transition in
                guard let self, self.tabController.current === self.navigation, self.navigation.controller.view === listView,
                      let listView, let updateView, !updateView.isHidden, let container = updateView.superview, listView.isDescendant(of: container) else {
                    return nil
                }
                let gap: CGFloat = 12
                let bottom = self.updateButtonBottomY(container.convert(NSMakePoint(0, bottomY), from: listView).y)
                var rect = updateView.frame
                rect.origin.y = bottom - rect.height - gap
                if rect != updateView.frame {
                    transition.updateFrame(view: updateView, frame: rect)
                }
                return listView.convert(rect, from: container)
            }
            listView.updateBottomControls(size: listView.frame.size, transition: .immediate)
        }
        updateContainer(navigation.controller)
        navigation.enumerateControllers { controller, _ in
            updateContainer(controller)
            return false
        }
    }

    override var absorbsNavigationHeaderOverflow: Bool {
        return true
    }

    private func layoutConnectingStatusView() {
        let size = connectingStatusView.frame.size
        let y = bounds.height - size.height - tabController.contentBottomInset - 12
        connectingStatusView.setFrameOrigin(NSMakePoint(20, y))
    }
    
    

    override func loadView() {
        
        
        self.contacts.applyAppearOnLoad = false
        self.contacts._frameRect = self._frameRect

        tabController._frameRect = self._frameRect
        self.navigation._frameRect = self._frameRect

        super.loadView()
        
        let context = self.context
        
        

        self.bar = .init(height: 0)
        self.tabController.bar = .init(height: 0)

        genericView.addContentView(self.tabController.view)

        if !context.isSupport {
            addSubview(updateController.view)
            updateController.genericView.bottomOverlayChanged = { [weak self] in
                self?.updateChatListBottomOverlays()
            }
        }

        navigation.controllerDidChange = { [weak self] in
            self?.updateChatListBottomOverlays()
        }

        connectingStatusView.isHidden = true
        addSubview(connectingStatusView)
        connectingStatusDisposable.set((context.networkStatusManager.statusSignal |> deliverOnMainQueue).start(next: { [weak self] status in
            guard let self = self else { return }
            self.connectingStatusView.isHidden = status == nil
            self.connectingStatusView.update(status: status, animated: true)
            self.layoutConnectingStatusView()
            if self.context.layout == .minimisize {
                self.updateChatListBottomOverlays()
            }
        }))
                
        showsAIAssistantTab = AIAssistantService.shared.isEnabled && DictatorInstaller.shared.value.app != nil
        let showsContactsSlot = showsAIAssistantTab || context.sharedContext.baseSettings.showContactsTab
        let showsNews = isNewsTabShown(appConfiguration: context.appConfiguration)
        for tab in tabOrder where (tab != .news || showsNews) && (tab != .contacts || showsContactsSlot) {
            tabController.add(tab: makeTab(tab))
        }
        tabController.allowsTabReordering = true
        tabController.didReorderTabs = { [weak self] in
            self?.saveTabOrder()
        }

        tabController.updateLocalizationAndTheme(theme: theme)

        updateTabAccessibility()

        self.ready.set(combineLatest(queue: prepareQueue, self.chatList.ready.get(), self.settings.ready.get()) |> map { $0 && $1 })
        
        
        
        layoutDisposable.set(context.layoutValue.start(next: { [weak self] state in
            guard let `self` = self else {
                return
            }
            self.tabController.hideTabView(state == .minimisize)
            if state == .minimisize {
                self.tabController.select(index: self.chatIndex)
            }
            self.updateController.updateLayout(state, parentSize: self.frame.size, isChatList: true)
            self.layoutConnectingStatusView()
            self.updateChatListBottomOverlays()
        }))
        
        tabController.didChangedIndex = { [weak self] index in
            self?.checkSettings(index)
            self?.updateChatListBottomOverlays()
            self?.recordTabUsage()
        }
    }

    private func recordTabUsage() {
        let current = tabController.current
        let features: [(ViewController, String)] = [(settings, "Settings"), (phoneCalls, "Calls"), (contacts, "Contacts"), (news, "News")]
        if let feature = features.first(where: { $0.0 === current })?.1 {
            LocalAgentUsageCollector.shared.recordFeature(feature)
        }
    }
    
    func prepareControllers() {
        chatList.loadViewIfNeeded(bounds)
        settings.loadViewIfNeeded(bounds)
        if isNewsTabShown(appConfiguration: context.appConfiguration) {
            news.preload()
        }
    }

    private lazy var aiAssistantTab: ViewController = {
        let controller = AIAssistantChats.shared(context: context).makeTabController()
        controller._frameRect = self._frameRect
        return controller
    }()

    private func makeAIAssistantTab() -> TabItem {
        let size = theme.icons.tab_contacts.backingSize
        let icons = AIAssistantChats.tabIcons(size: size)
        return TabItem(image: icons?.normal ?? theme.icons.tab_contacts, selectedImage: icons?.selected ?? theme.icons.tab_contacts_active, controller: aiAssistantTab, subNode: AIAssistantTabBadgeNode(count: AIAssistantChats.shared(context: context).unread), longHoverHandler: { [weak self] control in
            self?.showAIAssistantTabMenu(control)
        })
    }

    private var showsAIAssistantTab: Bool = false

    private func updateContactsTab(showAssistant: Bool, showContacts: Bool) {
        if showAssistant != showsAIAssistantTab {
            updateTabVisibility(.contacts, isVisible: false)
            showsAIAssistantTab = showAssistant
        }
        updateTabVisibility(.contacts, isVisible: showAssistant || showContacts)
    }

    private func controller(for tab: MainTab) -> ViewController {
        switch tab {
        case .contacts: return showsAIAssistantTab ? aiAssistantTab : contacts
        case .calls: return phoneCalls
        case .chats: return navigation
        case .news: return news
        case .settings: return settings
        }
    }

    private func makeTab(_ tab: MainTab) -> TabItem {
        switch tab {
        case .contacts:
            if showsAIAssistantTab {
                return makeAIAssistantTab()
            }
            return TabAnimatedItem(.tab_contacts, image: theme.icons.tab_contacts, selectedImage: theme.icons.tab_contacts_active, controller: contacts)
        case .calls:
            return TabAnimatedItem(.tab_calls, image: theme.icons.tab_calls, selectedImage: theme.icons.tab_calls_active, controller: phoneCalls)
        case .chats:
            return TabBadgeItem(context, controller: navigation, image: theme.icons.tab_chats, selectedImage: theme.icons.tab_chats_active, longHoverHandler: { [weak self] control in
                self?.showFastChatSettings(control)
            })
        case .news:
            return TabAnimatedItem(.tab_news, image: newsTabIcon(theme.colors.grayIcon), selectedImage: newsTabIcon(theme.colors.accentIcon), controller: news)
        case .settings:
            return TabAllBadgeItem(context, image: theme.icons.tab_settings, selectedImage: theme.icons.tab_settings_active, controller: settings, longHoverHandler: { [weak self] control in
                self?.showFastSettings(control)
            })
        }
    }

    private func saveTabOrder() {
        let visible = MainTab.allCases.compactMap { tab in
            tabController.index(of: controller(for: tab)).map { (index: $0, tab: tab) }
        }.sorted { $0.index < $1.index }.map(\.tab)
        var order = visible
        for (index, tab) in tabOrder.enumerated() where !visible.contains(tab) {
            order.insert(tab, at: min(index, order.count))
        }
        tabOrder = order
        UserDefaults.standard.set(order.map(\.rawValue), forKey: Self.tabOrderKey)
    }

    private func updateTabVisibility(_ tab: MainTab, isVisible: Bool) {
        let target = controller(for: tab)
        if let index = tabController.index(of: target) {
            guard !isVisible else { return }
            if tabController.current === target {
                tabController.select(index: chatIndex)
            }
            tabController.remove(at: index)
        } else if isVisible, let index = tabOrder.firstIndex(of: tab) {
            let visibleIndex = tabOrder[..<index].filter { tabController.index(of: controller(for: $0)) != nil }.count
            tabController.insert(tab: makeTab(tab), at: visibleIndex)
            updateTabAccessibility()
        }
    }

    override var removeAfterDisapper: Bool {
        return false
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
                
        tabController.navigationController = navigation
        context.bindings.rootNavigation().add(listener: WeakReference(value: self))
                
        let settings = baseAppSettings(accountManager: context.sharedContext.accountManager)
        prefDisposable.set((combineLatest(settings, AIAssistantService.shared.enabled) |> deliverOnMainQueue).start(next: { [weak self] settings, showAssistant in
            guard let self else { return }
            self.updateContactsTab(showAssistant: showAssistant, showContacts: settings.showContactsTab)
            self.updateTabVisibility(.calls, isVisible: settings.showCallsTab)
        }))

        newsTabDisposable.set((context.account.postbox.preferencesView(keys: [PreferencesKeys.appConfiguration])
        |> map { view -> Bool in
            let configuration = view.values[PreferencesKeys.appConfiguration]?.get(AppConfiguration.self) ?? AppConfiguration.defaultValue
            return isNewsTabShown(appConfiguration: configuration)
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { [weak self] show in
            self?.updateTabVisibility(.news, isVisible: show)
        }))
    }
    
    private func _showFastChatSettings(_ control: Control, unreadCount: Int32) {
        var items: [ContextMenuItem] = []
        let context = self.context
        
        if unreadCount > 0 {
            items.append(ContextMenuItem(strings().chatListPopoverReadAll, handler: {
                verifyAlert_button(for: context.window, information: strings().chatListPopoverConfirm, successHandler: { _ in
                    let hiddenPeerIds = HiddenChatsContext.context(for: context.account).current.hiddenPeerIds
                    let predicate: ChatListFilterPredicate? = hiddenPeerIds.isEmpty ? nil : ChatListFilterPredicate(includePeerIds: [], excludePeerIds: hiddenPeerIds, pinnedPeerIds: [], messageCounterKind: nil, includeAdditionalPeerGroupIds: [], include: { _, _, _, _, _ in true })
                    _ = context.engine.messages.markAllChatsAsReadInteractively(items: [(.root, predicate), (.archive, predicate)]).start()
                })
            }, itemImage: MenuAnimation.menu_folder_read.value))
        }
        
        if self.tabController.current == navigation, !items.isEmpty, let event = Control.currentInteractionEvent {
            let menu = ContextMenu(betterInside: true)
            for item in items {
                menu.addItem(item)
            }
            AppMenu.show(menu: menu, event: event, for: control)
        }
    }
    
    private func showAIAssistantTabMenu(_ control: Control) {
        let chats = AIAssistantChats.shared(context: context)
        guard chats.totalUnread > 0, let event = Control.currentInteractionEvent else {
            return
        }
        let menu = ContextMenu(betterInside: true)
        menu.addItem(ContextMenuItem(strings().chatListPopoverReadAll, handler: {
            chats.markAllRead()
        }, itemImage: MenuAnimation.menu_folder_read.value))
        AppMenu.show(menu: menu, event: event, for: control)
    }

    func showFastChatSettings() {
        self.showFastChatSettings(tabController.control(for: self.chatIndex))
    }
    
    private func showFastChatSettings(_ control: Control) {
        
        let context = self.context
        let unreadCountsKey = PostboxViewKey.unreadCounts(items: [.total(nil)])
        let hiddenPeerIds = HiddenChatsContext.context(for: context.account).current.hiddenPeerIds
        let hiddenUnread = excludedUnreadCounts(account: context.account, peerIds: hiddenPeerIds) |> take(1) |> map { counts in
            return counts.reduce(Int32(0), { $0 + $1.count })
        }
        
        _ = (combineLatest(context.account.postbox.combinedView(keys: [unreadCountsKey]) |> take(1), hiddenUnread) |> deliverOnMainQueue).start(next: { [weak self, weak control] view, hiddenUnread in
            let totalUnreadState: ChatListTotalUnreadState
            if let value = view.views[unreadCountsKey] as? UnreadMessageCountsView, let (_, total) = value.total() {
                totalUnreadState = total
            } else {
                totalUnreadState = ChatListTotalUnreadState(absoluteCounters: [:], filteredCounters: [:])
            }
            let total = max(0, totalUnreadState.absoluteCounters.reduce(0, { current, value in
                return current + value.value.messageCount
            }) - hiddenUnread)
            if let control = control {
                self?._showFastChatSettings(control, unreadCount: total)
            }
        })
    }
    private let filterMenuDisposable = MetaDisposable()
    private let settingsDisposable = MetaDisposable()
    private let prefDisposable = MetaDisposable()
    private let newsTabDisposable = MetaDisposable()
    private weak var quickController: ViewController?
    private func showFastSettings(_ control:Control) {
        
        
        let passcodeData = context.sharedContext.accountManager.transaction { transaction -> PostboxAccessChallengeData in
            return transaction.getAccessChallengeData()
        } |> deliverOnMainQueue

        let applicationSettings = appNotificationSettings(accountManager: context.sharedContext.accountManager) |> take(1)  |> deliverOnMainQueue


        settingsDisposable.set(combineLatest(passcodeData, applicationSettings, context.sharedContext.activeAccountsWithInfo |> take(1) |> map {$0.accounts} |> deliverOnMainQueue).start(next: { [weak self] passcode, notifications, accounts in
            self?._showFast(control: control, accounts: accounts, passcodeData: passcode, notifications: notifications)
        }))
        
       
    }
    
    private func _showFast( control: Control, accounts: [AccountWithInfo], passcodeData: PostboxAccessChallengeData, notifications: InAppNotificationSettings) {
        

        var items:[ContextMenuItem] = []
        let context = self.context
        
        func makeItem(_ account: AccountWithInfo) -> ContextMenuItem {
            let item = ContextAccountMenuItem(account: account, context: context, handler: {
                context.sharedContext.switchToAccount(id: account.account.id, action: nil)
            })
            return item
        }
        
        if !context.isSupport {
            if HiddenChatsContext.context(for: context.account).isPrivate, let current = accounts.first(where: { $0.account.id == context.account.id }) {
                items.append(ContextAccountMenuItem(account: current, context: context, handler: {
                    HiddenChatsCoordinator.shared.leaveAll(animated: true)
                }))
            }
            for account in accounts {
                if account.account.id != context.account.id {
                    items.append(makeItem(account))
                }
            }
            if !items.isEmpty {
                items.append(ContextSeparatorItem())
            }
        }
        
        switch passcodeData {
        case .none:
            items.append(ContextMenuItem(strings().fastSettingsSetPasscode, handler: { [weak self] in
                guard let `self` = self else {return}
                self.tabController.select(index: self.settingsIndex)
                self.context.bindings.rootNavigation().push(PasscodeSettingsViewController(self.context))
            }, itemImage: MenuAnimation.menu_lock.value))
        default:
            items.append(ContextMenuItem(strings().fastSettingsLockTelegram, handler: {
                context.window.sendKeyEvent(KeyboardKey.L, modifierFlags: [.command])
            }, itemImage: MenuAnimation.menu_lock.value))
        }
        items.append(ContextMenuItem(theme.colors.isDark ? strings().fastSettingsDisableDarkMode : strings().fastSettingsEnableDarkMode, handler: {
            toggleDarkMode(context: context)
        }, itemImage: theme.colors.isDark ? MenuAnimation.menu_sun.value : MenuAnimation.menu_moon.value))
       
        
        let time = Int32(Date().timeIntervalSince1970)
        let unmuted = notifications.muteUntil < time
        items.append(ContextMenuItem(unmuted ? strings().fastSettingsMute2Hours : strings().fastSettingsUnmute, handler: { [weak self] in
            if let context = self?.context {
                let time = Int32(Date().timeIntervalSince1970 + 2 * 60 * 60)
                _ = updateInAppNotificationSettingsInteractively(accountManager: context.sharedContext.accountManager, {$0.withUpdatedMuteUntil(unmuted ? time : 0)}).start()
            }
            
        }, itemImage: notifications.muteUntil < time ? MenuAnimation.menu_mute.value : MenuAnimation.menu_unmuted.value))
        
        if let event = Control.currentInteractionEvent {
            let menu = ContextMenu(betterInside: true)
            for item in items {
                menu.addItem(item)
            }
            AppMenu.show(menu: menu, event: event, for: control)
        }
        
//        let controller = SPopoverViewController(items: items, visibility: 10, headerItems: headerItems)
//        showPopover(for: control, with: controller, edge: .maxX, inset: NSMakePoint(control.frame.width - 12, 0))
//        self.quickController = controller
    }
    private var previousTheme:TelegramPresentationTheme?
    private var previousIconColor:NSColor?
    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        tabController.updateLocalizationAndTheme(theme: theme)

        navigation.hasBarRightBorder = true
        navigation.hasBarLeftBorder = true


        let theme = (theme as! TelegramPresentationTheme)
        //#if !APP_STORE
        updateController.updateLocalizationAndTheme(theme: theme)
        //#endif

        updateTabsIfNeeded()
        self.tabController.view.needsLayout = true
    }
    
    private func updateTabsIfNeeded() {
        if !tabController.isEmpty && (previousTheme?.colors != theme.colors ||  previousIconColor != theme.colors.accentIcon) {
            let icons = theme.icons
            for (tab, image, selectedImage) in [
                (MainTab.contacts, icons.tab_contacts, icons.tab_contacts_active),
                (.calls, icons.tab_calls, icons.tab_calls_active),
                (.chats, icons.tab_chats, icons.tab_chats_active),
                (.news, newsTabIcon(theme.colors.grayIcon), newsTabIcon(theme.colors.accentIcon)),
                (.settings, icons.tab_settings, icons.tab_settings_active)
            ] {
                if let index = tabController.index(of: controller(for: tab)) {
                    if tab == .contacts && showsAIAssistantTab {
                        tabController.replace(tab: makeAIAssistantTab(), at: index)
                    } else {
                        tabController.replace(tab: tabController.tab(at: index).withUpdatedImages(image, selectedImage), at: index)
                    }
                }
            }
        }
        self.previousTheme = theme
        self.previousIconColor = theme.colors.accentIcon
        updateTabAccessibility()
    }

    private func updateTabAccessibility() {
        for index in 0 ..< tabController.count {
            let tab = tabController.tab(at: index)
            let title: String
            if tab.controller === contacts {
                title = strings().contactsContacsSeparator
            } else if showsAIAssistantTab && tab.controller === aiAssistantTab {
                title = strings().mainViewControllerAIAssistant
            } else if tab.controller === phoneCalls {
                title = strings().telegramLayoutRecentCallsViewController
            } else if tab.controller === news {
                title = strings().mainViewControllerNews
            } else if tab.controller === settings {
                title = strings().telegramLayoutAccountController
            } else if tab.controller === news {
                title = strings().mainViewControllerNews
            } else {
                title = strings().peerMediaSavedMessages
            }
            tab.accessibilityTitle = title
            let control = tabController.control(for: index)
            control.setAccessibilityLabel(title)
            control.toolTip = title
        }
    }
    
    private weak var previousTabController: ViewController?
    private weak var settingsReturnController: ViewController?
    private weak var settingsReturnSidebar: ViewController?
    private weak var settingsEntryController: ViewController?

    override func navigationWillChangeController() {
        super.navigationWillChangeController()
        guard tabController.current === settings, settingsReturnController != nil else { return }
        let navigation = context.bindings.rootNavigation()
        guard navigation.controller === settingsReturnController else {
            var entryIsInStack = false
            navigation.enumerateControllers { controller, _ in
                entryIsInStack = controller === self.settingsEntryController
                return entryIsInStack
            }
            if !entryIsInStack {
                settingsReturnController = nil
                settingsReturnSidebar = nil
                settingsEntryController = nil
            }
            return
        }
        let index = (0 ..< tabController.count).first(where: { tabController.tab(at: $0).controller === settingsReturnSidebar }) ?? chatIndex
        settingsEntryController = nil
        settingsReturnController = nil
        settingsReturnSidebar = nil
        previousTabController = tabController.tab(at: index).controller
        tabController.select(index: index)
    }
    
    func checkSettings(_ index:Int) {
        let isSettings = tabController.tab(at: index).controller is AccountViewController
        
        let navigation = context.bindings.rootNavigation()
        
        if let controller = navigation.controller as? InputDataController, controller.identifier == "wallet-create" {
            self.previousTabController = tabController.tab(at: index).controller
            quickController?.popover?.hide()
        } else {
            if previousTabController === settings || isSettings {
                if isSettings && context.layout != .single {
                    settingsReturnController = nil
                    navigation.enumerateControllers { controller, _ in
                        guard !controller.removeAfterDisapper, controller.stake.keepLeft == 0 else { return false }
                        self.settingsReturnController = controller
                        return true
                    }
                    settingsReturnSidebar = previousTabController ?? self.navigation
                    let controller = GeneralSettingsViewController(context)
                    settingsEntryController = controller
                    navigation.push(controller, false)
                } else {
                    settingsReturnController = nil
                    settingsReturnSidebar = nil
                    settingsEntryController = nil
                    navigation.enumerateControllers( { controller, index in
                        if (controller is ChatController) || (controller is PeerInfoController) || (controller is ChannelAdminsViewController) || (controller is ChannelAdminsViewController) || (controller is EmptyChatViewController) {
                            self.backFromSettings(index)
                            return true
                        }
                        return false
                    })
                }
            }
            let entered = tabController.tab(at: index).controller
            updateAIAssistantChat(entering: showsAIAssistantTab && entered === aiAssistantTab, leaving: showsAIAssistantTab && previousTabController === aiAssistantTab && entered !== aiAssistantTab)
            self.previousTabController = entered
            quickController?.popover?.hide()
        }
    }

    private enum AIAssistantReturn {
        case chat(ChatLocation)
        case empty
    }

    private var aiAssistantReturn: AIAssistantReturn?

    private func updateAIAssistantChat(entering: Bool, leaving: Bool) {
        let navigation = context.bindings.rootNavigation()
        let isAssistantChat = ((navigation.controller as? ChatController)?.mode.customChatContents as? AIAssistantChatContents) != nil
        if entering {
            guard context.layout != .single else {
                return
            }
            if !isAssistantChat {
                if let chat = navigation.controller as? ChatController, case .history = chat.mode {
                    aiAssistantReturn = .chat(chat.chatLocation)
                } else if navigation.controller is EmptyChatViewController {
                    aiAssistantReturn = .empty
                } else {
                    aiAssistantReturn = nil
                }
            }
            let chats = AIAssistantChats.shared(context: context)
            if let picked = chats.tabPick, chats.store.conversation(picked) != nil {
                chats.open(picked)
            } else {
                chats.tabPick = nil
                chats.newChat()
            }
        } else if leaving, !isAssistantChat {
            AIAssistantChats.shared(context: context).tabPick = nil
            aiAssistantReturn = nil
        } else if leaving, let target = aiAssistantReturn {
            aiAssistantReturn = nil
            guard isAssistantChat else {
                return
            }
            switch target {
            case let .chat(location):
                navigateToChat(navigation: navigation, context: context, chatLocation: location, animated: false)
            case .empty:
                navigation.close()
            }
        }
    }

    private func backFromSettings(_ index:Int) {
        context.bindings.rootNavigation().to(index: index)
    }
    
    override func focusSearch(animated: Bool, text: String? = nil) {
        if context.layout == .minimisize {
            return
        }
        let animated = animated && (context.layout != .single || context.bindings.rootNavigation().stackCount == 1)
        if context.layout == .single {
            context.bindings.rootNavigation().close()
        }
        if let current = tabController.current {
            if current is AccountViewController {
                tabController.select(index: chatIndex)
            }
            tabController.current?.focusSearch(animated: animated, text: text)
        }
    }
    
    override func getCenterBarViewOnce() -> TitledBarView {
        return TitledBarView(controller: self)
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        navigation.viewDidAppear(animated)
    }
    
    func globalSearch(_ query: String, peerId: PeerId?, cached: CachedSearchMessages?) {
        
        var query = query
        
        let result = extractHashtagAndUsername(from: query)
        
        let peerSignal: Signal<EnginePeer?, NoError>
        
        if let username = result?.username {
            peerSignal = context.engine.peers.resolvePeerByName(name: username, referrer: nil) |> mapToSignal { value in
                switch value {
                case let .result(peer):
                    return .single(peer)
                case .progress:
                    return .never()
                }
            } |> deliverOnMainQueue
            query = result?.hashtag ?? query
        } else if let peerId {
            peerSignal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue
        } else {
            peerSignal = .single(nil)
        }
        
        let rootController = navigation.empty

        let searchHost: PeersListController?
        if let controller = navigation.controller as? ChatListController, controller.mode == .folder(.archive) {
            searchHost = controller
        } else {
            searchHost = (navigation.controller as? CommunityListController)
                ?? (rootController as? ChatListController)
                ?? ((rootController as? TabBarController)?.current as? ChatListController)
        }

        guard let searchHost else {
            return
        }

        _ = peerSignal.startStandalone(next: { [weak searchHost] peer in
            searchHost?.globalSearch(
                query,
                peer: peer,
                cached: cached,
                isSuperTag: result != nil
            )
        })
    }
    
    func makeDownloadSearch() {
        if self.tabController.current == navigation {
            let controller = navigation.controller
            if let controller = controller as? ChatListController {
                controller.makeDownloadSearch()
            } else if let controller = controller as? TabBarController {
                (controller.current as? ChatListController)?.makeDownloadSearch()
            }
        }
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigation.viewWillAppear(animated)
        self.tabController.current?.viewWillAppear(animated)
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        navigation.viewWillDisappear(animated)
        self.tabController.current?.viewWillDisappear(animated)
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        navigation.viewDidDisappear(animated)
        self.tabController.current?.viewDidDisappear(animated)
    }
    
    override func didRemovedFromStack() {
        super.didRemovedFromStack()
    }
    
    var chatIndex: Int {
        return tabController.index(of: navigation) ?? 0
    }

    var settingsIndex: Int {
        return tabController.index(of: settings) ?? 0
    }

    func openChat(_ index: Int, force: Bool = false) {
        if self.tabController.current == navigation {
            let controller = navigation.controller
            if let controller = controller as? ChatListController {
                controller.openChat(index, force: force)
            } else if let controller = controller as? TabBarController {
                (controller.current as? ChatListController)?.openChat(index, force: force)
            }
        }
    }

    func showPreferences() {
        if context.layout == .minimisize {
            context.bindings.needFullsize()
        }
        guard context.layout != .minimisize else { return }
        if context.layout == .single {
            navigationController?.close()
        }
        tabController.select(index: settingsIndex)
    }

    func showCalls() {
        if let index = tabController.index(of: phoneCalls) {
            context.bindings.switchSplitLayout(.dual)
            if self.context.layout != .minimisize {
                if self.context.layout == .single {
                    self.navigationController?.close()
                }
                self.tabController.select(index: index)
            }
        }
    }
    
    var effectiveNavigation: NavigationViewController {
        return self.navigation
    }
    
    func showChatList() {
       self.tabController.select(index: self.chatIndex)
    }
    
    override var responderPriority: HandlerPriority {
        return context.layout == .single ? .medium : .low
    }
    
    func isCanMinimisize() -> Bool{
        let current = self.tabController.current
        return current == navigation || current == news
    }
    
    override func updateFrame(_ frame: NSRect, transition: ContainedViewLayoutTransition) {
        super.updateFrame(frame, transition: transition)
        self.tabController.updateFrame(frame.size.bounds, transition: transition)
    }
    
    override init(_ context: AccountContext) {

        self.chatList = ChatListController(context, mode: .plain)
        self.contacts = NavigationViewController(ContactsController(context), context.window)
        self.settings = AccountViewController(context)
        self.phoneCalls = RecentCallsViewController(context)
        self.news = NewsController(context)
        self.navigation = NavigationViewController(self.chatList, context.window)

            updateController = UpdateTabController(context.sharedContext)
        super.init(context)
        
        self.insets.right = 0
    }

    deinit {
        layoutDisposable.dispose()
        prefDisposable.dispose()
        newsTabDisposable.dispose()
        settingsDisposable.dispose()
        filterMenuDisposable.dispose()
        connectingStatusDisposable.dispose()
    }
}
