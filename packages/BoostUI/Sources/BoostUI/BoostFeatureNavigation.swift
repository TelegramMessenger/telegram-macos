import CoreGraphics
import FeatureNavigation
import InputDataUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

public extension BoostHooks {
    static func installFeatureInfoAction() {
        AppActions.register(.featureShowBoostInfo) { context, input in
            let (window, peer, boosts, myStatus, source, presentation) = input
            let boostSource: BoostChannelSource
            switch source {
            case .story: boostSource = .story
            case .reactions: boostSource = .reactions
            }
            if let controller = BoostChannelModalController(context: context, peer: peer, boosts: boosts, myStatus: myStatus, infoOnly: true, source: boostSource, presentation: presentation ?? theme) {
                showModal(with: controller, for: window)
            }
        }
    }

    static func showGiveaway(context: any AccountContextProtocol, peerId: PeerId, prepaid: PrepaidGiveaway?, isGroup: Bool) {
        if let giveaway = GiveawayModalController(context: context, peerId: peerId, prepaid: prepaid, isGroup: isGroup) {
            showModal(with: giveaway, for: context.window)
        }
    }

    static func showBoostChannel(context: any AccountContextProtocol, peer: Peer, status: ChannelBoostStatus, myStatus: MyBoostStatus?, onlyFeatures: Bool) {
        if let boost = BoostChannelModalController(context: context, peer: peer, boosts: status, myStatus: myStatus, onlyFeatures: onlyFeatures) {
            showModal(with: boost, for: context.window)
        }
    }

    static func lightningImage() -> CGImage? {
        return shared.iconBoostLighting().precomposed()
    }

    static func giveawayTypeImage(_ index: Int) -> CGImage? {
        return generateGiveawayTypeImage(TelegramThemeHooks.shared.image(.iconGiveawayRandom), colorIndex: index)
    }
}
