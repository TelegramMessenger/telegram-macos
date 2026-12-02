import Foundation
import Localization

enum L {
    enum chat {
        static var listGIF: String { Localization.translate(key: "Chat.List.GIF", hash: 0x9dc0a6b38d860c86) }
        static var sensitiveContent: String { Localization.translate(key: "Chat.SensitiveContent", hash: 0xc57f895fe65595d8) }
    }

    enum mediaCell {
        static var unsupported: String { Localization.translate(key: "MediaCell.Unsupported", hash: 0x4e557f7d3a92fa26) }
    }

    enum voiceOver {
        static var commonCancelDownload: String { Localization.translate(key: "VoiceOver.Common.CancelDownload", hash: 0xd72b7328e2066b58) }
        static var commonDownload: String { Localization.translate(key: "VoiceOver.Common.Download", hash: 0x5f68edcf508bd044) }
        static var commonPhoto: String { Localization.translate(key: "VoiceOver.Common.Photo", hash: 0x492ecd736894577f) }
        static var commonVideo: String { Localization.translate(key: "VoiceOver.Common.Video", hash: 0x8cfd3c0833120ebe) }
    }
}
