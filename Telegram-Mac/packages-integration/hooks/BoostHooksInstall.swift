import FeatureScreensUI
import TelegramCoreBackend

func installBoostUIHooks() {
    var hooks = BoostHooks()
    hooks.selectGiveawayRecipients = { window, context, peerId, title, selected, chooseRandomly in
        let top = chooseRandomly.map { r in PeerPickerTopAction(title: r.title, color: r.color, icon: r.icon) { r.action(); LoomPeerPicker.close(in: window) } }
        return LoomPeerPicker.present(window: window, context: context, title: title, source: .channelMembers(peerId: peerId, manager: context.peerChannelMemberCategoriesContextsManager, settings: [.remote, .excludeBots], topAction: top), limit: 10, selectedPeerIds: selected)
    }
    hooks.selectGiveawayChannel = { window, context, isGroup, excludePeerIds, title in
        LoomPeerPicker.present(window: window, context: context, title: title, source: .chats(settings: isGroup ? [.channels, .groups] : [.channels], excludePeerIds: excludePeerIds), limit: 1)
    }
    BoostHooks.install(hooks)
}
