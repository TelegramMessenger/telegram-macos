import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import LocalAnimations
import BoostUI
import SelectPeersUI
import TelegramMediaUtils
import TelegramTheme
import FeatureBadgeArtwork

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
    }, selectGiveawayRecipients: { window, context, peerId, title, selected, chooseRandomly in
        let behavior = SelectChannelMembersBehavior(peerId: peerId, peerChannelMemberContextsManager: context.peerChannelMemberCategoriesContextsManager, limit: 10, settings: [.remote, .excludeBots])
        if let chooseRandomly = chooseRandomly {
            behavior.additionTopItem = .init(title: chooseRandomly.title, color: chooseRandomly.color, icon: chooseRandomly.icon, callback: {
                chooseRandomly.action()
                closeSelectModalPeers(in: window)
            })
        }
        return selectModalPeers(window: window, context: context, title: title, behavior: behavior, selectedPeerIds: selected)
    }, selectGiveawayChannel: { window, context, isGroup, excludePeerIds, title in
        let settings: SelectPeerSettings = isGroup ? [.channels, .groups] : [.channels]
        let behavior = SelectChatsBehavior(settings: settings, excludePeerIds: excludePeerIds, limit: 1)
        return selectModalPeers(window: window, context: context, title: title, behavior: behavior)
    }))
}
