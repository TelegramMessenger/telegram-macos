import Foundation
import Localization

enum L {
    enum audio {
        static var unknownArtist: String { Localization.translate(key: "Audio.UnknownArtist", hash: 0xae138b7c579198ca) }
        static var untitledSong: String { Localization.translate(key: "Audio.UntitledSong", hash: 0x03d2258778e496db) }
    }

    enum audioController {
        static var videoMessage: String { Localization.translate(key: "AudioController.videoMessage", hash: 0x511a47f20202baf7) }
        static var voiceMessage: String { Localization.translate(key: "AudioController.voiceMessage", hash: 0xa84636425ab9b311) }
    }

    enum lockdown {
        static var fileActionsPlayFile: String { Localization.translate(key: "Lockdown.FileActions.PlayFile", hash: 0x395e75b4a49a37cf) }
        static var fileActionsPlayRiskyFileInfo: String { Localization.translate(key: "Lockdown.FileActions.PlayRiskyFileInfo", hash: 0xbd7ef79c23972d84) }
        static var fileActionsPlayRiskyFileTitle: String { Localization.translate(key: "Lockdown.FileActions.PlayRiskyFileTitle", hash: 0x0e4a1f597ff7eedf) }
    }
}
