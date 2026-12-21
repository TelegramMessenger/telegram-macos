import Foundation
import Localization

enum L {
    enum chat {
        static var adWhatThis: String { Localization.translate(key: "Chat.Ad.WhatThis", hash: 0x3b819da3cce414de) }
        static var mediaDragAgainToExport: String { Localization.translate(key: "Chat.Media.DragAgainToExport", hash: 0x4dd0e0585c4b02bd) }
        static var sensitiveContent: String { Localization.translate(key: "Chat.SensitiveContent", hash: 0xc57f895fe65595d8) }
        static var videoProccessingTooltip: String { Localization.translate(key: "Chat.VideoProccessing.Tooltip", hash: 0x692b69d6f67f4fe6) }
        static func webpageMediaCount1(_ p1: Int, _ p2: Int) -> String { Localization.translate(key: "Chat.Webpage.MediaCount1", hash: 0x9376edfb9abe5dc5, [p1, p2]) }
    }

    enum voiceOver {
        static var commonSelect: String { Localization.translate(key: "VoiceOver.Common.Select", hash: 0xcbf0d0cb93fe14de) }
        static var messageContextOpenMessageMenu: String { Localization.translate(key: "VoiceOver.MessageContextOpenMessageMenu", hash: 0xc62bd8c0e57dba35) }
    }
}
