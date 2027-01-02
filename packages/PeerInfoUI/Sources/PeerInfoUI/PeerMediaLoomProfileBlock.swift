import Foundation
import InputDataUI
import TelegramContext

final class PeerMediaLoomProfileBlock<Context: AccountContextProtocol>: PeerMediaProfileBlock {
    private let screen: LoomScreenController
    let library: PeerMediaPages<Context>
    private(set) var isLoaded = false
    var profileBlockFrame: NSRect = .zero
    var paneOwner: ObjectIdentifier?

    init(screen: LoomScreenController, library: PeerMediaPages<Context>) {
        self.screen = screen
        self.library = library
    }

    deinit {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [screen, library] in
                withExtendedLifetime((screen, library)) {}
            }
        }
    }

    weak var navigationController: LoomNavigationHost? {
        didSet {
            guard navigationController !== oldValue else { return }
            screen.navigationController = navigationController
            library.updateNavigation(navigationController)
        }
    }

    func loadProfile() {
        if library.usesMediaDirectory { library.start() } else { _ = profileBlockScreen }
    }

    var profileBlockScreen: LoomScreenController {
        guard !isLoaded else { return screen }
        isLoaded = true
        screen.barHeight = 0
        screen.loadViewIfNeeded(NSRect(origin: .zero, size: profileBlockFrame.size))
        screen.view.frame = profileBlockFrame
        library.attachProfileScreen(screen)
        return screen
    }

    func setAccessibilityHost(_ host: AnyObject?) {
        screen.platformView?.setAccessibilityElement(host != nil)
        screen.platformView?.setAccessibilityRole(host == nil ? nil : .group)
    }

    var isProfileBlockVisible: Bool { library.isProfileBlockVisible }
    func setProfileBlockVisible(_ visible: Bool) { library.setProfileBlockVisible(visible) }
    var profileSubtitle: ProfileMediaSubtitle { library.profileSubtitle }
    var headerOverflow: CGFloat? {
        get { library.headerOverflow }
        set { library.headerOverflow = newValue }
    }
    var mainTable: LoomScreenController? { library.mainTable }
    var currentMainPage: ((LoomScreenController?, Bool, Bool) -> Void)? {
        get { library.currentMainPage }
        set { library.currentMainPage = newValue }
    }
    var unableToHide: Bool { library.unableToHide }
}
