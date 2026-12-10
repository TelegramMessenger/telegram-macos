import Foundation
import Localization

enum L {
    enum appearance {
        static var customBackgroundImageError: String { Localization.translate(key: "Appearance.CustomBackground.ImageError", hash: 0x8e8c2faef02151f3) }
    }

    enum appearanceSettings {
        static var chatPreviewUserName1: String { Localization.translate(key: "AppearanceSettings.ChatPreview.UserName1", hash: 0x0d4c67feaaaf3688) }
        static var chatPreviewUserName2: String { Localization.translate(key: "AppearanceSettings.ChatPreview.UserName2", hash: 0x1e7416f5e94959fc) }
    }

    enum boost {
        static func badgeLevel(_ p1: Int) -> String { Localization.translate(key: "Boost.Badge.Level", hash: 0x687525b6bba71a83, [p1]) }
    }

    enum channel {
        static func wallpaperApplyBoth(_ p1: String) -> String { Localization.translate(key: "Channel.Wallpaper.ApplyBoth", hash: 0xc3c2e6fa9a17cf42, [p1]) }
    }

    enum channelWallpaper {
        static var chooseFromFile: String { Localization.translate(key: "ChannelWallpaper.ChooseFromFile", hash: 0xf52ddc868273685b) }
        static var noWallpaper: String { Localization.translate(key: "ChannelWallpaper.NoWallpaper", hash: 0x8a3a42abc12c6a19) }
        static var removeWallpaper: String { Localization.translate(key: "ChannelWallpaper.RemoveWallpaper", hash: 0xe6e67c8b2fc8a168) }
        static var title: String { Localization.translate(key: "ChannelWallpaper.Title", hash: 0x2655c7c1eb5e240e) }
    }

    enum chat {
        static var wpBackgroundTitle: String { Localization.translate(key: "Chat.WP.BackgroundTitle", hash: 0x79cd2c97b0d88a2e) }
        static var wpColor: String { Localization.translate(key: "Chat.WP.Color", hash: 0x2ae4b5fa8d573a13) }
        static var wpColorFirstMessage: String { Localization.translate(key: "Chat.WP.Color.FirstMessage", hash: 0xf233d97360816d04) }
        static var wpColorSecondMessage: String { Localization.translate(key: "Chat.WP.Color.SecondMessage", hash: 0x6b9bb69eee56fe4c) }
        static var wpFirstMessage: String { Localization.translate(key: "Chat.WP.FirstMessage", hash: 0x3ead70749f0207eb) }
        static var wpIntensity: String { Localization.translate(key: "Chat.WP.Intensity", hash: 0x8dc2aa329f8250ae) }
        static var wpPattern: String { Localization.translate(key: "Chat.WP.Pattern", hash: 0x047627509d53ff39) }
        static var wpPatternNone: String { Localization.translate(key: "Chat.WP.Pattern.None", hash: 0xa60d3c0c0ff0ca7d) }
        static var wpSecondMessage: String { Localization.translate(key: "Chat.WP.SecondMessage", hash: 0x1ee58e216c14d752) }
        static var wpSelectFromFile: String { Localization.translate(key: "Chat.WP.SelectFromFile", hash: 0x0d3fd3e744024606) }
    }

    enum chatWallpaper {
        static var empty: String { Localization.translate(key: "ChatWallpaper.Empty", hash: 0x2ca743ef6c50efcc) }
    }

    enum message {
        static var contextDelete: String { Localization.translate(key: "Message.Context.Delete", hash: 0x98a7312a9c7af11b) }
    }

    enum modal {
        static var apply: String { Localization.translate(key: "Modal.Apply", hash: 0x4199643410e9b0cb) }
    }

    enum voiceOver {
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonPlay: String { Localization.translate(key: "VoiceOver.Common.Play", hash: 0x18fafe915ff1e13a) }
        static var commonRotate: String { Localization.translate(key: "VoiceOver.Common.Rotate", hash: 0x61ed6393be78f496) }
        static var commonSelected: String { Localization.translate(key: "VoiceOver.Common.Selected", hash: 0x593525eccec2ef52) }
        static var commonShare: String { Localization.translate(key: "VoiceOver.Common.Share", hash: 0x3efb8f7b007b259b) }
        static var commonWallpaper: String { Localization.translate(key: "VoiceOver.Common.Wallpaper", hash: 0xb94efac88f845b81) }
        static var wallpaperGradient: String { Localization.translate(key: "VoiceOver.Wallpaper.Gradient", hash: 0x15f10c91d380bb18) }
        static func wallpaperItem(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "VoiceOver.Wallpaper.Item", hash: 0x32b18f1bf2e1033e, [p1, p2]) }
        static var wallpaperPattern: String { Localization.translate(key: "VoiceOver.Wallpaper.Pattern", hash: 0x2af15c2959a78473) }
        static func wallpaperPatternItem(_ p1: Int) -> String { Localization.translate(key: "VoiceOver.Wallpaper.PatternItem", hash: 0x0902a9363fa6e95d, [p1]) }
        static var wallpaperPhoto: String { Localization.translate(key: "VoiceOver.Wallpaper.Photo", hash: 0x077aef7e32c1213c) }
    }

    enum wallpaper {
        static func backgroundNoApplyToPeer(_ p1: String) -> String { Localization.translate(key: "Wallpaper.Background.NoApplyToPeer", hash: 0x85c17d8d9070e690, [p1]) }
    }

    enum wallpaperPreview {
        static var apply: String { Localization.translate(key: "WallpaperPreview.Apply", hash: 0xd4be0e69f7d2a9a6) }
        static var blurred: String { Localization.translate(key: "WallpaperPreview.Blurred", hash: 0xc52d3f5ffa779c3d) }
    }
}
