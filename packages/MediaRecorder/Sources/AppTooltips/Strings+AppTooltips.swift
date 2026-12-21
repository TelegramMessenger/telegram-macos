import Foundation
import Localization

enum L {
    enum app {
        static var tooltipPauseRecording: String { Localization.translate(key: "App.Tooltip.PauseRecording", hash: 0xcb30e33d6a4b8646) }
        static var tooltipVideoRecord: String { Localization.translate(key: "App.Tooltip.VideoRecord", hash: 0xbca1908f4ae9e0ab) }
        static var tooltipVoiceRecord: String { Localization.translate(key: "App.Tooltip.VoiceRecord", hash: 0xb4182ace6f05f16f) }
    }
}
