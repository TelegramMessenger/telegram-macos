import ChatListUI
import ChatModeTypes
import FeatureNavigation
import FeatureScreensUI
import SwiftSignalKit
import TelegramContext
import TelegramEngineBackend
import TelegramScreenBackend

public extension PeerPickerVisibility {
    init(_ chats: FeatureHiddenChatsVisibility) {
        self.init(isPrivate: chats.isPrivate, hiddenPeerIds: chats.hiddenPeerIds, allowsActivity: chats.allowsActivity(from:), showsAsStranger: chats.showsAsStranger(_:query:))
    }
}

public func peerPickerHooks() -> PeerPickerHooks {
    var hooks = PeerPickerHooks()
    hooks.visibility = { FeatureHiddenChatsHooks.context(for: $0).visibility |> map(PeerPickerVisibility.init) }
    hooks.currentVisibility = { PeerPickerVisibility(FeatureHiddenChatsHooks.context(for: $0).current) }
    hooks.openChat = { $0.openChat(.peer($1)) }
    hooks.stringForRight = { stringForRight(right: $0, isGroup: $1, defaultBannedRights: $2) }
    hooks.createGroupDirectly = { createGroupDirectly(with: $0, selectedPeers: $1, requires: $2, onCreate: $3) }
    return hooks
}
