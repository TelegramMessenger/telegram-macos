import TelegramCore
import InAppSettings
import Postbox
import TelegramMedia
import TelegramTheme
import TelegramUtils

public final class ChatAnimatedStickerMediaLayoutParameters : ChatMediaLayoutParameters {
    public let playPolicy: LottiePlayPolicy?
    public init(playPolicy: LottiePlayPolicy?, media: TelegramMediaFile, colors: [LottieColor] = []) {
        self.playPolicy = playPolicy
        super.init(presentation: .empty, media: media, automaticDownload: true, autoplayMedia: AutoplayMediaPreferences.defaultSettings, colors: colors)
    }
}
