import ImageDecodeXPC
import Cocoa
import AppAnalytics
import TGUIKit
import LockdownMode
import TelegramCore
import Localization
import Postbox
import SwiftSignalKit
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramUtils
import TelegramMediaUtils
import ShortPeerRow
import InputDataUI
import LoomCore
import AlertsUI
import LocalAnimations
import ProxyUtils
import CurrencyFormat
import HiddenChats
import LoomUI




open class AccountViewController<Context: AccountContextProtocol> : TelegramGenericViewController<View, Context> {

    private let data: SettingsRootData<Context>
    private var loomRoot: SettingsRootLoom<Context>?
    private var hasAppeared = false

    var navigation: NavigationViewController? {
        return context.bindings.rootNavigation()
    }

    open override func updateContainerContentInsets(_ insets: NSEdgeInsets, transition: ContainedViewLayoutTransition) {
        super.updateContainerContentInsets(insets, transition: transition)
        if isLoaded() {
            loomRoot?.updateContainerContentInsets(insets, transition: transition)
        }
    }

    open override func escapeKeyAction() -> KeyHandlerResult {
        guard context.layout != .minimisize else {
            return .invoked
        }
        return loomRoot?.handleEscape() ?? .rejected
    }

    public func updateMessagesPrivacy(noPaidMessages: SelectivePrivacySettings, globalSettings: GlobalPrivacySettings) {
        data.updateMessagesPrivacy(noPaidMessages: noPaidMessages, globalSettings: globalSettings)
    }

    public func updatePrivacy(_ updated: SelectivePrivacySettings, kind: SelectivePrivacySettingsKind) {
        data.updatePrivacy(updated, kind: kind)
    }

    public var privacySettings: Signal<AccountPrivacySettings?, NoError> {
        return data.privacySettings
    }

    open override func viewDidLoad() {
        super.viewDidLoad()
        updateContainerContentInsets(containerContentInsets, transition: .immediate)
        data.start()

        let root = SettingsRootLoom(context: context, data: data, host: SettingsRootHost(inheritedAnalyticsContext: { [weak self] in
            self?.analyticsContext
        }, ready: { [weak self] in
            self?.readyOnce()
        }))
        loomRoot = root
        root.start()
        if let screen = root.makeScreen() {
            screen.navigationController = self.navigationController
            screen._frameRect = genericView.bounds
            root.updateContainerContentInsets(containerContentInsets, transition: .immediate)
            let rootView = screen.view
            rootView.frame = genericView.bounds
            rootView.autoresizingMask = [.width, .height]
            genericView.autoresizesSubviews = true
            genericView.addSubview(rootView)
        }
    }

    open override func focusSearch(animated: Bool, text: String? = nil) {
        guard isLoaded() else {
            focusOnSearch = true
            return
        }
        _ = loomRoot?.focusSearch(animated: animated, text: text)
    }

    open override func navigationWillChangeController() {
        if let navigation = navigation as? MajorNavigationController {
            loomRoot?.select(openedController: navigation.controller)
        }
    }
    
    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        (navigation as? MajorNavigationController)?.add(listener: WeakReference(value: self))

        updateLocalizationAndTheme(theme: theme)
        loomRoot?.viewDidAppear()

        if focusOnSearch {
            focusOnSearch = false
            focusSearch(animated: false)
        }

        context.window.set(handler: { [weak self] _ in
            if let strongSelf = self {
                return strongSelf.escapeKeyAction()
            }
            return .invokeNext
        }, with: self, for: .Escape, priority:.low)

        context.starsContext.load(force: true)
        context.tonContext.load(force: true)
    }

    open override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        settingsLoomScreen("settings.general").cancelBundledDocumentPrewarm(ignoring: "settings.root")
        window?.removeAllHandlers(for: self)
        loomRoot?.viewWillDisappear()
    }

    open override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        AppActions.perform(.settingsPrefetchQrStudio, context)
        settingsLoomScreen("settings.general").prewarmBundledDocument(ignoring: "settings.root")
        guard hasAppeared else {
            hasAppeared = true
            return
        }
        data.refresh()
    }

    open override func getLeftBarViewOnce() -> BarView {
        return BarView(10, controller: self)
    }

    public var focusOnSearch: Bool = false

    open override var wantsContainerGlass: Bool {
        return false
    }

    open override var containerCornerRadius: CGFloat {
        return 0
    }

    open override var defaultBarTitle: String {
        return localizedString("Telegram.AccountViewController")
    }

    public init(_ context: Context, focusOnSearch: Bool = false) {
        self.focusOnSearch = focusOnSearch
        self.data = SettingsRootData(context: context)
        super.init(context)
        bar = .init(height: 0)
        self.insets = NSEdgeInsets()
    }

    open override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        navigationController?.updateLocalizationAndTheme(theme: theme)
    }

    open override func firstResponder() -> NSResponder? {
        return nil
    }

    open override var restoresFocusAfterNavigation: Bool { false }

    open override func scrollup(force: Bool = false) {
        if let loomRoot, loomRoot.isSearching {
            loomRoot.cancelSearch()
            return
        }

        if let currentEvent = NSApp.currentEvent, currentEvent.clickCount == 5, !context.isSupport {
            LoomScreens.open("settings.developer", context: context, presentation: .push)
        }

        loomRoot?.scrollToTop(animated: true)
    }
}
