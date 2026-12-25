import AppWiring
import ChatListUI
import FeatureScreensUI
import TelegramCoreBackend

func installSelectPeersUIHooks() {
    var hooks = peerPickerHooks()
    hooks.stringForRight = { stringForRight(right: $0, isGroup: $1, defaultBannedRights: $2) }
    hooks.createGroupDirectly = { createGroupDirectly(with: $0 as! AccountContext, selectedPeers: $1, requires: $2, onCreate: $3) }
    PeerPickerHooks.install(hooks)
}
