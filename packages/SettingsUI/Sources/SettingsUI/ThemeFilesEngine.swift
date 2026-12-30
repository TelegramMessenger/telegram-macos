import SwiftSignalKit
import TelegramCore
import TelegramMedia
import ThemeSettings

extension TelegramEngine {
    func watchDockIcon(_ icon: TelegramApplicationIcons.Icon, id: String, in dock: LoomDockIcons) {
        dock.watch(icon, id: id, engine: self)
    }

    func cacheThemeWallpaper(_ wallpaper: Wallpaper) -> Signal<Wallpaper, NoError> {
        moveWallpaperToCache(engine: self, wallpaper: wallpaper)
    }
}
