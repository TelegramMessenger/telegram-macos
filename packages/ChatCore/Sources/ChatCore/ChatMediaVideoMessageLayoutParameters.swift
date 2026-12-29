import InAppSettings
import TelegramCore
import TelegramTheme
import TelegramMedia

public class ChatMediaVideoMessageLayoutParameters : ChatMediaLayoutParameters {
    public let isWebpage: Bool
    public let showPlayer:(APController) -> Void
    public let duration: Double
    
    public var transcribe:()->Void = {}
    public var transcribeData: ChatMediaVoiceLayoutParameters.TranscribeData?
    
    public init(showPlayer:@escaping(APController) -> Void, duration: Double, isWebpage: Bool, presentation: ChatMediaPresentation, media: TelegramMediaFile, automaticDownload: Bool, autoplayMedia: AutoplayMediaPreferences, isRevealed: Bool?) {
        self.showPlayer = showPlayer
        self.duration = duration
        self.isWebpage = isWebpage
        super.init(presentation: presentation, media: media, automaticDownload: automaticDownload, autoplayMedia: autoplayMedia, isRevealed: isRevealed)
    }
}
