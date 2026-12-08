import Localization

typealias TelegramWallpaper = Wallpaper

enum WallpaperPickerImages {
    static let prefix = "wallpaperPicker:"
}

func largestImageRepresentation(_ images: [ImageRepresentation]) -> ImageRepresentation? {
    images.last
}

func localizedString(_ key: String) -> String {
    _NSLocalizedString(key)
}
