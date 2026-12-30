import SwiftSignalKit
import TelegramCore

extension TelegramEngine {
    func profileLoadedPeer(_ id: EnginePeer.Id) -> Signal<EngineRawPeer, NoError> {
        data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id)) |> mapToSignal { $0.map { .single($0._asPeer()) } ?? .never() }
    }

    func profileNotificationSettings() -> Signal<GlobalNotificationSettings, NoError> {
        data.subscribe(TelegramEngine.EngineData.Item.NotificationSettings.Global()) |> map {
            GlobalNotificationSettings(toBeSynchronized: nil, remote: $0._asGlobalNotificationSettings())
        }
    }
}
