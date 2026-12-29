import SwiftSignalKit
import TelegramCore

extension TelegramEngine {
    func profileMessages(_ ids: [EngineMessage.Id]) -> Signal<[EngineRawMessage], NoError> {
        account.postbox.messagesAtIds(ids)
    }

    func profileLoadedPeer(_ id: EnginePeer.Id) -> Signal<EngineRawPeer, NoError> {
        data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id)) |> mapToSignal { $0.map { .single($0._asPeer()) } ?? .never() }
    }

    func profileNotificationSettings() -> Signal<GlobalNotificationSettings, NoError> {
        account.postbox.preferencesView(keys: [PreferencesKeys.globalNotifications]) |> map {
            $0.values[PreferencesKeys.globalNotifications]?.get(GlobalNotificationSettings.self) ?? .defaultSettings
        }
    }
}
