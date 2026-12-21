import ChatListUI
import FeatureNavigation
import FeatureScreensUI
import InputDataUI
import SwiftSignalKit
import TelegramContext
import TelegramCoreBackend

func installSelectPeersUIHooks() {
    FeatureLoomScreens.peerPickerConfigure = LoomPeerPicker.configure
    var hooks = PeerPickerHooks()
    let mapVis: (FeatureHiddenChatsVisibility) -> PeerPickerVisibility = { PeerPickerVisibility(isPrivate: $0.isPrivate, hiddenPeerIds: $0.hiddenPeerIds, allowsActivity: $0.allowsActivity(from:), showsAsStranger: $0.showsAsStranger(_:query:)) }
    hooks.visibility = { FeatureHiddenChatsHooks.context(for: $0).visibility |> map(mapVis) }; hooks.currentVisibility = { mapVis(FeatureHiddenChatsHooks.context(for: $0).current) }
    hooks.stringForRight = { stringForRight(right: $0, isGroup: $1, defaultBannedRights: $2) }
    hooks.createGroupDirectly = { createGroupDirectly(with: $0 as! AccountContext, selectedPeers: $1, requires: $2, onCreate: $3) }; hooks.openChat = { navigateToChat(navigation: $0.bindings.rootNavigation(), context: $0 as! AccountContext, chatLocation: .peer($1)) }
    PeerPickerHooks.install(hooks)
}
