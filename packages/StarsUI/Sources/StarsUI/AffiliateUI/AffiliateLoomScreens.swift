import FeatureNavigation
import InputDataUI
import TelegramContext
import TelegramUtils

public enum AffiliateLoomScreens {
    public static func register() {
        FeaturePeerAvatars.peerDisplayTitleProvider = { $0.displayTitle }
        LoomScreenRegistry.registerScreen("affiliate.start", bundle: .module, requiresAccount: true) { _, _ in
            LoomScreenConfiguration(media: AffiliateCoin.media)
        }
        LoomScreenRegistry.registerScreen("affiliate.programs", bundle: .module, requiresAccount: true) { _, arguments in
            LoomScreenConfiguration(media: AffiliateCoin.media, meta: arguments.state["onlyDemo"]?.isTruthy == true ? ["analytics": .string("affiliate.programs.existing")] : [:])
        }
        LoomScreenRegistry.register("affiliate.program", bundle: .module)
        LoomScreenRegistry.register("affiliate.link", bundle: .module)
    }
}
