import Postbox
import SwiftSignalKit
import TelegramCore

extension TelegramEngine {
    func profilePeerView(_ id: PeerId) -> Signal<PeerView, NoError> {
        account.postbox.peerView(id: id)
    }

    func profileMessages(_ ids: [MessageId]) -> Signal<[Message], NoError> {
        account.postbox.messagesAtIds(ids)
    }

    func profileLoadedPeer(_ id: PeerId) -> Signal<Peer, NoError> {
        account.postbox.loadedPeerWithId(id)
    }

    func profileNotificationSettings() -> Signal<GlobalNotificationSettings, NoError> {
        account.postbox.preferencesView(keys: [PreferencesKeys.globalNotifications]) |> map {
            $0.values[PreferencesKeys.globalNotifications]?.get(GlobalNotificationSettings.self) ?? .defaultSettings
        }
    }
}
