import LoomUI
import TelegramTheme
import ThemeTestSupport

extension TestImages {
    static func icon(_ value: TelegramThemeImage) -> LoomImage {
        #if canImport(AppKit)
        return LoomImage(theme(value))
        #else
        return TelegramVectorIcons.named(value.rawValue) ?? LoomImage(size: CGSize(width: 16, height: 16))
        #endif
    }
}
