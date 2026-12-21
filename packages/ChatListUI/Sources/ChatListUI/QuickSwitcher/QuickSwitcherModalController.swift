import Cocoa
import LoomAppKit
import TelegramContext
import AppAnalytics
import InputDataUI

public enum QuickSwitcherSource {
    case quick
    case accounts
}

public func QuickSwitcherModalController(_ context: any AccountContextProtocol, source: QuickSwitcherSource = .quick) -> LoomScreenModal? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let analytics: AnalyticsScreen = source == .quick ? .macosQuickSwitcher : .macosAccountSwitcher
    return LoomScreens.make(
        .bundled(id: "quick.switcher", bundle: .module),
        environment: environment.derived {
            var context = environment.refreshTheme()
            context.theme.nativeFonts["quickSwitcherDescription"] = NSFont.normal(.text)
            context.theme.nativeFonts["quickSwitcherDescription.medium"] = NSFont.medium(.text)
            return context
        },
        account: context,
        state: ["mode": .string(source == .quick ? "quick" : "accounts")],
        meta: ["analytics": .string(analytics.rawValue)]
    ) as? LoomScreenModal
}
