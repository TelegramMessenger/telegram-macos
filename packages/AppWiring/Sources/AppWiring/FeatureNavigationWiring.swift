import FeatureNavigation
import InputDataUI
import LoomUI
import PremiumUI
import PreviewSenderUI

public func isEmptyChatScreen(_ controller: LoomScreenHost) -> Bool {
    (controller as? LoomScreenController)?.screenId == "widget.emptychat"
}

public func featureNavigationHooks() -> FeatureNavigationHooks {
    var hooks = FeatureNavigationHooks()
    hooks.hasFeatureModal = { kind, modal in
        switch kind {
        case .premiumBoarding:
            return findPremiumBoarding(in: modal?.window, isAboveTo: modal) != nil
        case .previewSender:
            return AttachmentComposer.hasPreviewSenderModal(above: modal)
        }
    }
    hooks.isEmptyChatController = isEmptyChatScreen
    return hooks
}
