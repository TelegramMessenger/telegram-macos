import Cocoa
import InputDataUI
import LoomCore
import TelegramContext
import TelegramCore
import TGUIKit
import ThemeSettings

public func WallpaperPreviewController(_ context: any AccountContextProtocol, wallpaper: Wallpaper, source: WallpaperSource, onComplete: ((TelegramWallpaper?) -> Void)? = nil) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let screen = WallpaperPreviewLoomLibrary.make(context: context, wallpaper: wallpaper, source: source, onComplete: onComplete)
    return LoomScreens.make(
        .bundled(id: "wallpaper.preview", bundle: .module),
        environment: environment,
        account: context,
        libraries: screen.libraries,
        media: screen.media,
        mediaMeasure: screen.mediaMeasure,
        images: screen.images,
        meta: screen.meta
    ) as? ModalViewController
}
