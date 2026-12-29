import Postbox
import SwiftSignalKit
import TelegramCore

public extension TelegramEngine {
    /// The engine shows the new wallpaper before the server answers. A refusal puts the old one back.
    func changeChatWallpaper(peerId: PeerId, wallpaper: TelegramWallpaper?, forBoth: Bool, from message: (id: MessageId, settings: WallpaperSettings)? = nil) -> Signal<Never, SetChatWallpaperError> {
        data.get(TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId)) |> take(1) |> castError(SetChatWallpaperError.self) |> mapToSignal { [self] data in
            let old = (data as? CachedUserData)?.wallpaper ?? (data as? CachedChannelData)?.wallpaper
            let request = message.map { themes.setExistingChatWallpaper(messageId: $0.id, settings: $0.settings, forBoth: forBoth) |> ignoreValues |> mapError { _ in SetChatWallpaperError.generic } }
            return (request ?? themes.setChatWallpaper(peerId: peerId, wallpaper: wallpaper, forBoth: forBoth)) |> `catch` { error in
                account.postbox.transaction { transaction in
                    transaction.updatePeerCachedData(peerIds: [peerId]) { _, current in
                        if let user = current as? CachedUserData { return user.withUpdatedWallpaper(old) }
                        return (current as? CachedChannelData)?.withUpdatedWallpaper(old) ?? current
                    }
                }
                |> castError(SetChatWallpaperError.self) |> mapToSignal { _ in .fail(error) }
            }
        }
    }
}
