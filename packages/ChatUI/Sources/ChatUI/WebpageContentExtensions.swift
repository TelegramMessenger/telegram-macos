import Foundation
import Cocoa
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
    
    var isCrossplatformTheme: Bool {
        for attr in attributes {
            switch attr {
            case let .theme(theme):
                var hasFile: Bool = false
                for file in theme.files {
                    if file.mimeType == "application/x-tgtheme-macos", !file.previewRepresentations.isEmpty {
                        hasFile = true
                    }
                }
                if let _ = theme.settings, !hasFile {
                    return true
                }
            default:
                break
            }
        }
        return false
    }
    
    var crossplatformPalette: ColorPalette? {
        for attr in attributes {
            switch attr {
            case let .theme(theme):
                return theme.settings?.palette
            default:
                break
            }
        }
        return nil
    }
    var crossplatformWallpaper: Wallpaper? {
        for attr in attributes {
            switch attr {
            case let .theme(theme):
                return theme.settings?.background?.uiWallpaper()
            default:
                break
            }
        }
        return nil
    }
    
    var themeSettings: TelegramThemeSettings? {
        for attr in attributes {
            switch attr {
            case let .theme(theme):
                return theme.settings
            default:
                break
            }
        }
        return nil
    }
}
