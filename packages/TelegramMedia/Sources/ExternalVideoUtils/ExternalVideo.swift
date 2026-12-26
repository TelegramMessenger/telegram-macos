import LoomCore
import TelegramCore
import TelegramTheme

private let twitterIcon = themeImage(.icons8CircledPlay48).precomposed()
private let youtubeIcon = themeImage(.iconYouTubePlay).precomposed()
private let vimeoIcon = themeImage(.iconVimeoPlay).precomposed()

public enum ExternalVideo {
    public static func isPlayable(_ content: TelegramMediaWebpageLoadedContent) -> Bool {
        (content.websiteName == "YouTube" || content.websiteName == "Vimeo") && content.image != nil
    }

    public static func playIcon(_ content: TelegramMediaWebpageLoadedContent) -> LoomPixelImage? {
        if content.embedUrl?.contains("twitter.com/i/videos") == true, content.image != nil { return twitterIcon }
        switch content.websiteName {
        case "Vimeo": return vimeoIcon
        case "YouTube": return youtubeIcon
        default: return nil
        }
    }
}
