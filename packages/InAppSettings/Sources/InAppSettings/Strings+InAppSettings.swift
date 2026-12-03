import Foundation
import Localization

enum L {
    enum app {
        static var tooltipPauseRecording: String { Localization.translate(key: "App.Tooltip.PauseRecording", hash: 0xcb30e33d6a4b8646) }
        static var tooltipVideoRecord: String { Localization.translate(key: "App.Tooltip.VideoRecord", hash: 0xbca1908f4ae9e0ab) }
        static var tooltipVoiceRecord: String { Localization.translate(key: "App.Tooltip.VoiceRecord", hash: 0xb4182ace6f05f16f) }
    }

    enum previewSender {
        static var archiveTooltip: String { Localization.translate(key: "PreviewSender.ArchiveTooltip", hash: 0x83de281032f284a5) }
        static var collageTooltip: String { Localization.translate(key: "PreviewSender.CollageTooltip", hash: 0x09a8b7528dae11ad) }
        static var fileTooltip: String { Localization.translate(key: "PreviewSender.FileTooltip", hash: 0x5dcb685971b81598) }
        static var mediaTooltip: String { Localization.translate(key: "PreviewSender.MediaTooltip", hash: 0x4ec0e7cab2bad3dd) }
    }
}
