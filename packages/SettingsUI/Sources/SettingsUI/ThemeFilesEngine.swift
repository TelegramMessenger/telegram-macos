import SwiftSignalKit
import TelegramCore
import TelegramMedia
import ThemeSettings

extension TelegramEngine {
    func watchDockIcon(_ icon: TelegramApplicationIcons.Icon, id: String, in dock: LoomDockIcons) {
        dock.watch(icon, id: id, mediaBox: account.postbox.mediaBox)
    }

    func cacheThemeWallpaper(_ wallpaper: Wallpaper) -> Signal<Wallpaper, NoError> {
        moveWallpaperToCache(postbox: account.postbox, wallpaper: wallpaper)
    }
}
