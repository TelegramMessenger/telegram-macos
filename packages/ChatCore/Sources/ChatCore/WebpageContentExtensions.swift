import TelegramCore
import ColorPalette
import ThemeSettings
import TelegramTheme

public extension TelegramMediaWebpageLoadedContent {
    func withUpdatedFile(_ file: TelegramMediaFile) -> TelegramMediaWebpageLoadedContent {
        return TelegramMediaWebpageLoadedContent(url: self.url, displayUrl: self.displayUrl, hash: self.hash, type: self.type, websiteName: self.websiteName, title: self.title, text: self.text, embedUrl: self.embedUrl, embedType: self.embedType, embedSize: self.embedSize, duration: self.duration, author: self.author, isMediaLargeByDefault: self.isMediaLargeByDefault, imageIsVideoCover: false, image: self.image, file: file, story: self.story, attributes: self.attributes, instantPage: self.instantPage?._parse())
    }
    var withoutMedia: TelegramMediaWebpageLoadedContent {
        return TelegramMediaWebpageLoadedContent(url: self.url, displayUrl: self.displayUrl, hash: self.hash, type: "article", websiteName: self.websiteName, title: self.title, text: self.text, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: self.author, isMediaLargeByDefault: false, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: nil)
    }
    func withUpdatedImage(_ image: TelegramMediaImage) -> TelegramMediaWebpageLoadedContent {
        return TelegramMediaWebpageLoadedContent(url: self.url, displayUrl: self.displayUrl, hash: self.hash, type: self.type, websiteName: self.websiteName, title: self.title, text: self.text, embedUrl: self.embedUrl, embedType: self.embedType, embedSize: self.embedSize, duration: self.duration, author: self.author, isMediaLargeByDefault: self.isMediaLargeByDefault, imageIsVideoCover: false, image: image, file: self.file, story: self.story, attributes: self.attributes, instantPage: self.instantPage?._parse())
    }

    private var themeAttribute: TelegraMediaWebpageThemeAttribute? {
        for case let .theme(theme) in attributes {
            return theme
        }
        return nil
    }

    var isCrossplatformTheme: Bool {
        return attributes.contains { attribute in
            guard case let .theme(theme) = attribute, theme.settings != nil else { return false }
            return !theme.files.contains { $0.mimeType == "application/x-tgtheme-macos" && !$0.previewRepresentations.isEmpty }
        }
    }

    var crossplatformPalette: ColorPalette? {
        return themeAttribute?.settings?.palette
    }

    var crossplatformWallpaper: Wallpaper? {
        return themeAttribute?.settings?.background?.uiWallpaper()
    }

    var themeSettings: TelegramThemeSettings? {
        return themeAttribute?.settings
    }
}
