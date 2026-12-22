import Cocoa
import FeatureScreensUI
import TelegramCoreBackend
import LoomUI
import TelegramTheme

func installBoostUIHooks() {
    var hooks = BoostHooks()
    hooks.selectGiveawayRecipients = { window, context, peerId, title, selected, chooseRandomly in
        let top = chooseRandomly.map { choose in PeerPickerTopAction(title: L.giveaway.starChooseRandomly, color: theme.colors.accent, icon: (TelegramVectorIcons.named("Icon_Giveaway_RandomResult") ?? LoomImage(size: .zero)).precomposed(theme.colors.accent)) { choose(); LoomPeerPicker.close(in: window) } }
        return LoomPeerPicker.present(window: window, context: context, title: title, source: .channelMembers(peerId: peerId, manager: context.peerChannelMemberCategoriesContextsManager, settings: [.remote, .excludeBots], topAction: top), limit: 10, selectedPeerIds: selected)
    }
    hooks.selectGiveawayChannel = { window, context, isGroup, excludePeerIds, title in
        LoomPeerPicker.present(window: window, context: context, title: title, source: .chats(settings: isGroup ? [.channels, .groups] : [.channels], excludePeerIds: excludePeerIds), limit: 1)
    }
    BoostHooks.install(hooks)
}
