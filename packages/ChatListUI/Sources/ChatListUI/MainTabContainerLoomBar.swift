import Foundation
import TelegramContext
import InputDataUI
import LoomUI

final class MainTabContainerLoomBar {
    private struct Layout: Equatable {
        let hidden: Bool
        let empty: Bool
    }

    private weak var container: MainTabBarContainer?
    private(set) var chrome: MainTabBarChrome?
    var onInstall: (() -> Void)?
    private var size: NSSize = .zero
    private var laidOut: Layout?

    init(container: MainTabBarContainer) {
        self.container = container
    }

    func layout(size: NSSize) {
        self.size = size
        if let chrome {
            layoutChrome(chrome)
        }
    }

    func reload() {
        guard let container else {
            return
        }
        if let chrome {
            if laidOut != Layout(hidden: container.tabBarHidden, empty: container.tabCount == 0) {
                layoutChrome(chrome)
                return
            }
            chrome.model.schedulePush()
        }
    }

    func select(index: Int, count: Int, selectedIndex: Int, currentMatches: Bool) -> Bool {
        return chrome?.select(index: index, count: count, selectedIndex: selectedIndex, currentMatches: currentMatches) ?? false
    }

    func installChrome(context: any AccountContextProtocol, menus: MainTabBarMenus?) {
        guard chrome == nil, let container, let environment = (context as? LoomUIContextProviding)?.loomUI,
              let chrome = makeMainTabBarChrome(container: container, context: context, environment: environment, menus: menus) else {
            return
        }
        self.chrome = chrome
        onInstall?()
        layoutChrome(chrome)
    }

    private func layoutChrome(_ chrome: MainTabBarChrome) {
        guard let container else {
            return
        }
        laidOut = Layout(hidden: container.tabBarHidden, empty: container.tabCount == 0)
        chrome.update(size: size)
        chrome.screen.loomView?.updateNow()
    }
}
