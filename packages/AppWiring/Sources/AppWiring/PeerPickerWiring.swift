import ChatListUI
import ChatModeTypes
import FeatureScreensUI
import TelegramContext
import TelegramEngineBackend
import TelegramScreenBackend

public func peerPickerHooks() -> PeerPickerHooks {
    var hooks = PeerPickerHooks()
    hooks.openChat = { $0.openChat(.peer($1)) }
    hooks.stringForRight = { stringForRight(right: $0, isGroup: $1, defaultBannedRights: $2) }
    hooks.createGroupDirectly = { createGroupDirectly(with: $0, selectedPeers: $1, requires: $2, onCreate: $3) }
    return hooks
}
