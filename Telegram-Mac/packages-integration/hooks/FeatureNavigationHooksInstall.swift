import InputView
import TelegramCore
import LoomAppKit
import TelegramTheme
import FeatureNavigation
import PremiumUI
import FeatureScreensUI
import PreviewSenderUI
import ChatUI
import LoomUI

func installFeatureNavigationHooks() {
    var hooks = FeatureNavigationHooks()
    hooks.hasFeatureModal = { kind, modal in
        switch kind {
        case .premiumBoarding:
            return findPremiumBoarding(in: modal?.window, isAboveTo: modal) != nil
        case .previewSender:
            return AttachmentComposer.hasPreviewSenderModal(above: modal)
        }
    }
    hooks.isEmptyChatController = isEmptyChatPane
    hooks.emptyChatTakesTyping = { PluginMount.emptyPane($0)?.page?.takeTyping() ?? false }
    hooks.requestUserLocation = LocationNavigation.requestLocation
    FeatureNavigationHooks.install(hooks)
}
