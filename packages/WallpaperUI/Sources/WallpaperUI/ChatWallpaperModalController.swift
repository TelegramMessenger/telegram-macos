import InputDataUI
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit
import ThemeSettings

public func ChatWallpaperModalController(_ context: any AccountContextProtocol, selected: Wallpaper = theme.wallpaper.wallpaper, source: WallpaperSource = .none, onComplete: ((TelegramWallpaper?) -> Void)? = nil) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let library = WallpaperPickerLoomLibrary(context: context, selected: selected, source: source, onComplete: onComplete)
    return LoomScreens.make(.bundled(id: "wallpaper.picker", bundle: .module), environment: environment, account: context, libraries: library.libraries, images: library.images, meta: ["analytics": library.analytics]) as? ModalViewController
}
