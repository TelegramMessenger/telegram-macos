import Foundation
import TelegramContext
import InputDataUI
import LoomApp

final class MainTabContainerLoomBar {
    private struct Layout: Equatable {
        let hidden: Bool
        let empty: Bool
    }

    private weak var container: MainTabContainerHost?
    private(set) var chrome: MainTabBarChrome?
    var onInstall: (() -> Void)?
    private var size: NSSize = .zero
    private var laidOut: Layout?

    init(container: MainTabContainerHost) {
        self.container = container
    }

    func layout(size: NSSize) {
        self.size = size
        guard let chrome, let container else { return }
        laidOut = Layout(hidden: container.tabBarHidden, empty: container.isEmpty)
        chrome.update(size: size)
        chrome.screen.platformView?.updateNow()
    }

    func reload() {
        guard let container, let chrome else { return }
        if laidOut == Layout(hidden: container.tabBarHidden, empty: container.isEmpty) {
            chrome.model.schedulePush()
        } else {
            layout(size: size)
        }
    }

    func installChrome(context: any AccountContextProtocol, menus: MainTabBarMenus?) {
        guard chrome == nil, let container, let environment = (context as? LoomUIContextProviding)?.loomUI,
              let chrome = makeMainTabBarChrome(container: container, context: context, environment: environment, menus: menus) else {
            return
        }
        self.chrome = chrome
        onInstall?()
        layout(size: size)
    }
}
