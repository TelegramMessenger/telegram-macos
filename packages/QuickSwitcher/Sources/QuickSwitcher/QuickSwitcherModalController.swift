import Cocoa
import TGUIKit
import TelegramContext
import AppAnalytics
import InputDataUI
import LoomCore
import LoomUI

public enum QuickSwitcherSource {
    case quick
    case accounts
}

public func QuickSwitcherModalController(_ context: any AccountContextProtocol, source: QuickSwitcherSource = .quick) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let session = QuickSwitcherLoomLibrary.make(context: context, source: source)
    return makeQuickSwitcherScreen(context: context, environment: environment, source: source, libraries: session.libraries, images: session.images)
}

func makeQuickSwitcherScreen(context: any AccountContextProtocol, environment: LoomUIEnvironment, source: QuickSwitcherSource, libraries: LoomLibraries, images: LoomImageSource) -> ModalViewController? {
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
        libraries: libraries,
        images: images,
        meta: ["analytics": .string(analytics.rawValue)]
    ) as? ModalViewController
}
