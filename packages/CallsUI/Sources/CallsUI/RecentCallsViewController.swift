import Cocoa
import AppAnalytics
import TGUIKit
import InputDataUI
import LoomUI
import TelegramContext

public func RecentCallsViewController(context: any AccountContextProtocol) -> ViewController? {
    guard let provider = context as? LoomUIContextProviding,
          let screen = try? RecentCallsScreen(.bundled(id: "calls.recent", bundle: .module), environment: provider.loomUI) else { return nil }
    let (libraries, images) = RecentCallsLoomLibrary.make(context: context)
    screen.account = context
    screen.media = provider.loomMedia
    screen.libraries = libraries
    screen.images = images
    screen.analyticsScreen = .callHistory
    screen.bar = .init(height: 0)
    return screen
}

private final class RecentCallsScreen: LoomScreenController {
    override var containerCornerRadius: CGFloat { 0 }

    override func scrollup(force: Bool = false) {
        guard let loomView, let scroll = loomView.firstScroll() else { return }
        loomView.scroll(scroll, toOffset: 0, animated: true)
    }
}
