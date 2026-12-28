import ChatListUI
import FeatureScreensUI
import TelegramScreenBackend

func connectPeerPicker() {
    PeerPickerHooks.openChat = { $0.openChat(.peer($1)) }
    PeerPickerHooks.stringForRight = { stringForRight(right: $0, isGroup: $1, defaultBannedRights: $2) }
    PeerPickerHooks.createGroupDirectly = { createGroupDirectly(with: $0, selectedPeers: $1, requires: $2, onCreate: $3) }
}
