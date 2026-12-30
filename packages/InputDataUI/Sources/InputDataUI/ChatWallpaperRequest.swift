import SwiftSignalKit
import TelegramCore

public extension TelegramEngine {
    /// The engine shows the new wallpaper before the server answers. A refusal puts the old one back.
    func changeChatWallpaper(peerId: EnginePeer.Id, wallpaper: TelegramWallpaper?, forBoth: Bool, from message: (id: EngineMessage.Id, settings: WallpaperSettings)? = nil) -> Signal<Never, SetChatWallpaperError> {
        data.get(TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId)) |> take(1) |> castError(SetChatWallpaperError.self) |> mapToSignal { [self] data in
            let old = (data as? CachedUserData)?.wallpaper ?? (data as? CachedChannelData)?.wallpaper
            let request = message.map { themes.setExistingChatWallpaper(messageId: $0.id, settings: $0.settings, forBoth: forBoth) |> ignoreValues |> mapError { _ in SetChatWallpaperError.generic } }
            return (request ?? themes.setChatWallpaper(peerId: peerId, wallpaper: wallpaper, forBoth: forBoth)) |> `catch` { error in
                themes.setChatWallpaperLocally(peerId: peerId, wallpaper: old) |> castError(SetChatWallpaperError.self) |> then(.fail(error))
            }
        }
    }
}
