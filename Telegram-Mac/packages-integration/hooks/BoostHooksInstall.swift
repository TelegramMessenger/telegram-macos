import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import LocalAnimations
import BoostUI
import TelegramMediaUtils
import TelegramTheme

extension PremiumConfiguration: BoostPremiumConfiguration {

}

extension BoostSubject {
    func requiredLevel(context: AccountContext, group: Bool, configuration: PremiumConfiguration) -> Int32 {
        return requiredBoostSubjectLevel(subject: self, group: group, context: context, configuration: configuration)
    }
}

func installBoostUIHooks() {
    BoostHooks.install(BoostHooks(generalPrepaidGiveawayIcon: { bgColor, count in
        return generalPrepaidGiveawayIcon(bgColor, count: count)
    }, iconBoostLighting: {
        return NSImage(resource: .iconBoostLighting)
    }, iconGiveawayPremium: {
        return NSImage(resource: .iconGiveawayPremium)
    }, iconGiveawayStars: {
        return NSImage(resource: .iconGiveawayStars)
    }, iconGiveawayRandom: {
        return NSImage(resource: .iconGiveawayRandom)
    }, iconGiveawayRandomResult: {
        return NSImage(resource: .iconGiveawayRandomResult)
    }))
}
