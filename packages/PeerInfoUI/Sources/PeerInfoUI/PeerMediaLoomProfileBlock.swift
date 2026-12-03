import Cocoa
import AppAnalytics
import ChatHistoryModel
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramLinks
import TGUIKit

func makePeerMediaProfileBlock<Context: AccountContextProtocol>(context: Context, peerId: PeerId, threadInfo: ThreadInfo?, isBot: Bool, mode: PeerMediaCollectionMode?, starGiftsProfile: ProfileGiftsContext?, analyticsContext: AnalyticsContext?) -> PeerMediaLoomProfileBlock<Context>? {
    guard let page = makePeerMediaLoomPage(context: context, peerId: peerId, threadInfo: threadInfo, isBot: isBot, mode: mode, analyticsContext: analyticsContext, isProfileIntended: true, starGiftsProfile: starGiftsProfile) else {
        return nil
    }
    return PeerMediaLoomProfileBlock(screen: page.screen, library: page.library)
}

final class PeerMediaLoomProfileBlock<Context: AccountContextProtocol>: ViewController, PeerMediaProfileBlock {
    private let screen: LoomScreenController
    private let library: PeerMediaLoomLibrary<Context>

    init(screen: LoomScreenController, library: PeerMediaLoomLibrary<Context>) {
        self.screen = screen
        self.library = library
        super.init()
    }

    override func defaultInitializer() -> NSView {
        PeerMediaLoomProfileView(frame: _frameRect)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        screen.bar = bar
        screen.loadViewIfNeeded(view.bounds)
        let profileView = view as! PeerMediaLoomProfileView
        profileView.attachScreenView(screen.view)
        library.attachProfileView(profileView, screen: screen)
    }

    override func updateNavigation(_ navigation: NavigationViewController?) {
        super.updateNavigation(navigation)
        screen.navigationController = navigation
        library.updateNavigation(navigation)
    }

    override var ready: Promise<Bool> { library.profileReady }
    var profileBlockView: View { view as! PeerMediaLoomProfileView }
    func setAccessibilityHost(_ host: AnyObject?) {
        (view as? PeerMediaLoomProfileView)?.accessibilityHost = host
    }

    var isProfileBlockVisible: Bool { library.isProfileBlockVisible }
    func setProfileBlockVisible(_ visible: Bool) { library.setProfileBlockVisible(visible) }
    func setProfileActive(_ active: Bool) { library.setProfileActive(active) }
    func setProfileAppearance(_ appearance: PeerInfoCardAppearance?) { library.setProfileAppearance(appearance) }
    var stackedBarButtons: [ImageButton] { (screen.rightBarView as? StackedBarView)?.buttons ?? [] }
    var profileCenterBarView: BarView? { screen.centerBarView }
    var embeddedSubtitleChanged: (() -> Void)? {
        get { library.embeddedSubtitleChanged }
        set { library.embeddedSubtitleChanged = newValue }
    }
    var profileSubtitle: ProfileMediaSubtitle { library.profileSubtitle }
    var tabsValue: Signal<PeerMediaTabsData, NoError> { library.tabsValue }
    func setMode(_ mode: PeerMediaCollectionMode) { library.setMode(mode) }
    func selectStoryAlbum(_ album: Int32) { library.selectStoryAlbum(album) }
    func selectGiftsAlbum(_ album: Int32) { library.selectGiftsAlbum(album) }
    func escapeSelection() -> KeyHandlerResult { library.escapeSelection() }
    func inheritAnalyticsContext(_ inherited: AnalyticsContext) { library.inheritAnalyticsContext(inherited) }
    var headerOverflow: CGFloat? {
        get { library.headerOverflow }
        set { library.headerOverflow = newValue }
    }
    var mainTable: PageScrollable? { library.mainTable }
    var currentMainPage: ((PageScrollable?, Bool, Bool) -> Void)? {
        get { library.currentMainPage }
        set { library.currentMainPage = newValue }
    }
    var unableToHide: Bool { library.unableToHide }
}

final class PeerMediaLoomProfileView: View {
    weak var accessibilityHost: AnyObject?
    var didMoveToWindow: (() -> Void)?
    var paneWindowObserver: (owner: ObjectIdentifier, update: (Bool) -> Void)?

    func attachScreenView(_ screenView: NSView) {
        autoresizesSubviews = true
        screenView.frame = bounds
        screenView.autoresizingMask = [.width, .height]
        addSubview(screenView)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        didMoveToWindow?()
        paneWindowObserver?.update(window != nil)
    }

    override func isAccessibilityElement() -> Bool {
        TGUIKitAccessibility.isEnabled && accessibilityHost != nil
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        accessibilityHost != nil ? .group : super.accessibilityRole()
    }

    override func accessibilityParent() -> Any? {
        accessibilityHost ?? super.accessibilityParent()
    }
}
